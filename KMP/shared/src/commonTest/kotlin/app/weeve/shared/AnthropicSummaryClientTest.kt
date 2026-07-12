package app.weeve.shared

import app.weeve.shared.domain.summary.MillisecondsClock
import app.weeve.shared.domain.summary.SummaryFailure
import app.weeve.shared.domain.summary.toDTO
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import io.ktor.client.engine.mock.toByteArray
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpStatusCode
import io.ktor.http.headersOf
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class AnthropicSummaryClientTest {
    @Test
    fun sendsExpectedRequestAndBuildsTimestampedMutation() = runTest {
        var capturedAPIKey: String? = null
        var capturedVersion: String? = null
        var capturedContentType: String? = null
        var capturedBody = ""
        val engine = MockEngine { request ->
            capturedAPIKey = request.headers["x-api-key"]
            capturedVersion = request.headers["anthropic-version"]
            capturedContentType = request.body.contentType?.toString()
            capturedBody = request.body.toByteArray().decodeToString()
            respond(
                content = successResponse(),
                status = HttpStatusCode.OK,
                headers = headersOf(HttpHeaders.ContentType, "application/json"),
            )
        }
        val client = client(engine, now = 2_000L)

        val mutation = client.summarize(request(previousModifiedAt = 5_000L))
        val body = Json.parseToJsonElement(capturedBody).jsonObject

        assertEquals("test-key", capturedAPIKey)
        assertEquals("test-version", capturedVersion)
        assertTrue(capturedContentType.orEmpty().startsWith("application/json"))
        assertEquals("test-model", body.getValue("model").jsonPrimitive.content)
        assertEquals(321, body.getValue("max_tokens").jsonPrimitive.content.toInt())
        val prompt = body.getValue("messages").jsonArray.single().jsonObject
            .getValue("content").jsonPrimitive.content
        assertTrue(prompt.contains("Mac"))
        assertTrue(prompt.contains("2 minutes 5 seconds"))
        assertTrue(prompt.contains("Private transcript"))
        assertFalse(prompt.contains("{{"))

        assertEquals("A concise overview.", mutation.summary.overview)
        assertEquals(listOf("Ship it"), mutation.summary.actionItems)
        assertEquals(2_000L, mutation.summary.generatedAtEpochMilliseconds)
        assertEquals(5_001L, mutation.modifiedAtEpochMilliseconds)
        client.close()
    }

    @Test
    fun parsesFencedModelJSON() = runTest {
        val modelText = """
            ```json
            {"overview":"Fenced","action_items":[]}
            ```
        """.trimIndent()
        val client = client(MockEngine {
            respond(
                content = messagesResponse(modelText),
                headers = headersOf(HttpHeaders.ContentType, "application/json"),
            )
        })

        val mutation = client.summarize(request())

        assertEquals("Fenced", mutation.summary.overview)
        client.close()
    }

    @Test
    fun httpFailureDoesNotExposeProviderBody() = runTest {
        val client = client(MockEngine {
            respond(
                content = "secret provider body",
                status = HttpStatusCode.TooManyRequests,
            )
        })

        val failure = assertFailsWith<SummaryFailure.Http> { client.summarize(request()) }
        val dto = failure.toDTO()

        assertEquals(429, failure.statusCode)
        assertTrue(dto.retryable)
        assertFalse(dto.message.contains("secret provider body"))
        client.close()
    }

    @Test
    fun malformedWireAndModelResponsesAreTypedFailures() = runTest {
        val malformedWire = client(MockEngine {
            respond("not-json", headers = headersOf(HttpHeaders.ContentType, "application/json"))
        })
        assertFailsWith<SummaryFailure.MalformedResponse> { malformedWire.summarize(request()) }
        malformedWire.close()

        val malformedModel = client(MockEngine {
            respond(
                messagesResponse("not summary json"),
                headers = headersOf(HttpHeaders.ContentType, "application/json"),
            )
        })
        assertFailsWith<SummaryFailure.MalformedResponse> { malformedModel.summarize(request()) }
        malformedModel.close()
    }

    @Test
    fun transportFailureIsPrivacySafe() = runTest {
        val client = client(MockEngine { error("test-key Private transcript provider-secret") })

        val failure = assertFailsWith<SummaryFailure.Transport> { client.summarize(request()) }
        val text = failure.toDTO().message

        assertFalse(text.contains("test-key"))
        assertFalse(text.contains("Private transcript"))
        assertFalse(text.contains("provider-secret"))
        client.close()
    }

    @Test
    fun plaintextEndpointIsRejectedBeforeAnyRequest() = runTest {
        var requests = 0
        val engine = MockEngine {
            requests += 1
            respond("unexpected")
        }

        assertFailsWith<SummaryFailure.InvalidRequest> {
            AnthropicSummaryClient(
                configuration = SummaryConfigurationDTO(
                    apiKey = "test-key",
                    model = "test-model",
                    endpoint = "http://example.test/v1/messages",
                ),
                engine = engine,
            )
        }
        assertEquals(0, requests)
    }

    @Test
    fun cancellingCallerCancelsKtorRequest() = runTest {
        val started = CompletableDeferred<Unit>()
        val cancelled = CompletableDeferred<Unit>()
        val client = client(MockEngine {
            started.complete(Unit)
            try {
                awaitCancellation()
            } finally {
                cancelled.complete(Unit)
            }
        })
        val operation = async { client.summarize(request()) }
        started.await()

        operation.cancelAndJoin()
        cancelled.await()

        assertFailsWith<CancellationException> { operation.await() }
        client.close()
    }

    private fun client(
        engine: MockEngine,
        now: Long = 2_000L,
    ): AnthropicSummaryClient = AnthropicSummaryClient(
        configuration = SummaryConfigurationDTO(
            apiKey = "test-key",
            model = "test-model",
            endpoint = "https://example.test/v1/messages",
            apiVersion = "test-version",
            maxTokens = 321,
        ),
        engine = engine,
        clock = MillisecondsClock { now },
    )

    private fun request(previousModifiedAt: Long = 1_000L): SummaryRequestDTO =
        SummaryRequestDTO(
            source = "Mac",
            durationSeconds = 125.0,
            transcript = "Private transcript",
            previousModifiedAtEpochMilliseconds = previousModifiedAt,
        )

    private fun successResponse(): String = messagesResponse(
        """{"overview":"A concise overview.","action_items":["Ship it"]}""",
    )

    private fun messagesResponse(text: String): String =
        Json.encodeToString(
            MessagesResponse.serializer(),
            MessagesResponse(listOf(ContentBlock(type = "text", text = text))),
        )
}
