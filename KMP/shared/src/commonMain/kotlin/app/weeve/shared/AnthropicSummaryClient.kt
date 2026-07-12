package app.weeve.shared

import app.weeve.shared.domain.summary.MillisecondsClock
import app.weeve.shared.domain.summary.SummaryClient
import app.weeve.shared.domain.summary.SummaryFailure
import app.weeve.shared.domain.summary.SummaryMutationPolicy
import app.weeve.shared.domain.summary.SystemMillisecondsClock
import io.ktor.client.HttpClient
import io.ktor.client.call.body
import io.ktor.client.engine.HttpClientEngine
import io.ktor.client.plugins.HttpTimeout
import io.ktor.client.plugins.contentnegotiation.ContentNegotiation
import io.ktor.client.request.header
import io.ktor.client.request.post
import io.ktor.client.request.setBody
import io.ktor.http.ContentType
import io.ktor.http.Url
import io.ktor.http.contentType
import io.ktor.serialization.kotlinx.json.json
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancelAndJoin
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

internal class AnthropicSummaryClient(
    private val configuration: SummaryConfigurationDTO,
    engine: HttpClientEngine? = null,
    private val clock: MillisecondsClock = SystemMillisecondsClock,
    private val promptTemplate: String = GENERATED_SUMMARY_PROMPT,
) : SummaryClient {
    private val json = Json { ignoreUnknownKeys = true }
    private val httpClient: HttpClient

    init {
        validateConfiguration(configuration)
        httpClient = if (engine == null) {
            HttpClient { configure() }
        } else {
            HttpClient(engine) { configure() }
        }
    }

    override suspend fun summarize(request: SummaryRequestDTO): SummaryMutationDTO {
        validateRequest(request)
        val prompt = PromptTemplate(promptTemplate).render(
            mapOf(
                "source" to request.source,
                "duration" to formatDuration(request.durationSeconds),
                "transcript" to request.transcript,
            ),
        )

        val response = try {
            httpClient.post(configuration.endpoint) {
                header("x-api-key", configuration.apiKey)
                header("anthropic-version", configuration.apiVersion)
                contentType(ContentType.Application.Json)
                setBody(
                    MessagesRequest(
                        model = configuration.model,
                        maxTokens = configuration.maxTokens,
                        messages = listOf(Message(role = "user", content = prompt)),
                    ),
                )
            }
        } catch (error: CancellationException) {
            throw error
        } catch (_: Throwable) {
            throw SummaryFailure.Transport()
        }

        if (response.status.value !in 200..299) {
            throw SummaryFailure.Http(response.status.value)
        }

        val wireResponse = try {
            response.body<MessagesResponse>()
        } catch (error: CancellationException) {
            throw error
        } catch (_: Throwable) {
            throw SummaryFailure.MalformedResponse()
        }
        val payload = parseSummaryPayload(wireResponse.text)
        return SummaryMutationPolicy(clock).create(
            overview = payload.overview,
            actionItems = payload.actionItems,
            previousModifiedAtEpochMilliseconds = request.previousModifiedAtEpochMilliseconds,
        )
    }

    override suspend fun close() {
        val clientJob = httpClient.coroutineContext[Job]
        clientJob?.cancel()
        httpClient.close()
        clientJob?.cancelAndJoin()
    }

    private fun io.ktor.client.HttpClientConfig<*>.configure() {
        expectSuccess = false
        install(ContentNegotiation) { json(json) }
        install(HttpTimeout) {
            connectTimeoutMillis = CONNECT_TIMEOUT_MILLISECONDS
            requestTimeoutMillis = REQUEST_TIMEOUT_MILLISECONDS
            socketTimeoutMillis = REQUEST_TIMEOUT_MILLISECONDS
        }
    }

    private companion object {
        const val CONNECT_TIMEOUT_MILLISECONDS = 15_000L
        const val REQUEST_TIMEOUT_MILLISECONDS = 60_000L
    }
}

private fun validateConfiguration(configuration: SummaryConfigurationDTO) {
    if (
        configuration.apiKey.isBlank() ||
        configuration.model.isBlank() ||
        configuration.apiVersion.isBlank() ||
        configuration.maxTokens <= 0
    ) {
        throw SummaryFailure.InvalidRequest()
    }
    try {
        val url = Url(configuration.endpoint)
        if (url.protocol.name != "https") throw SummaryFailure.InvalidRequest()
    } catch (error: SummaryFailure) {
        throw error
    } catch (_: Throwable) {
        throw SummaryFailure.InvalidRequest()
    }
}

private fun validateRequest(request: SummaryRequestDTO) {
    if (request.source.isBlank() || request.transcript.isBlank()) {
        throw SummaryFailure.InvalidRequest()
    }
    if (!request.durationSeconds.isFinite() || request.durationSeconds < 0.0) {
        throw SummaryFailure.InvalidRequest()
    }
    if (request.previousModifiedAtEpochMilliseconds == Long.MAX_VALUE) {
        throw SummaryFailure.InvalidRequest()
    }
}

internal fun parseSummaryPayload(text: String): SummaryPayload {
    var cleaned = text.trim()
    if (cleaned.startsWith("```")) {
        cleaned = cleaned
            .replace(Regex("^```[a-z]*\\n?"), "")
            .replace(Regex("\\n?```$"), "")
    }
    return try {
        Json.decodeFromString<SummaryPayload>(cleaned)
    } catch (_: Throwable) {
        throw SummaryFailure.MalformedResponse()
    }
}

@Serializable
internal data class Message(val role: String, val content: String)

@Serializable
internal data class MessagesRequest(
    val model: String,
    @SerialName("max_tokens") val maxTokens: Int,
    val messages: List<Message>,
)

@Serializable
internal data class ContentBlock(val type: String, val text: String? = null)

@Serializable
internal data class MessagesResponse(val content: List<ContentBlock>) {
    val text: String get() = content.mapNotNull { it.text }.joinToString("")
}

@Serializable
internal data class SummaryPayload(
    val overview: String,
    @SerialName("action_items") val actionItems: List<String>,
)
