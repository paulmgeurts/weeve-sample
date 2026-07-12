package app.weeve.shared

import app.weeve.shared.domain.summary.MillisecondsClock
import app.weeve.shared.domain.summary.SummaryClient
import app.weeve.shared.domain.summary.SummaryClientFactory
import app.weeve.shared.domain.summary.SummaryClientRegistry
import app.weeve.shared.domain.summary.SummaryFailure
import app.weeve.shared.domain.summary.SummaryMutationPolicy
import io.ktor.client.engine.mock.MockEngine
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue

class SummaryClientRegistryTest {
    @Test
    fun handleReusesClientAndDifferentHandlesStayIndependent() = runTest {
        val factory = FakeFactory()
        val registry = SummaryClientRegistry(factory)

        registry.summarize("one", configuration("key"), request())
        registry.summarize("one", configuration("key"), request())
        registry.summarize("two", configuration("key"), request())

        assertEquals(2, factory.clients.size)
        assertEquals(2, factory.clients[0].summaries)
        assertEquals(1, factory.clients[1].summaries)
    }

    @Test
    fun conflictingConfigurationIsRejectedWithoutReplacingClient() = runTest {
        val factory = FakeFactory()
        val registry = SummaryClientRegistry(factory)
        registry.summarize("one", configuration("first"), request())

        assertFailsWith<SummaryFailure.ConfigurationConflict> {
            registry.summarize("one", configuration("second"), request())
        }

        assertEquals(1, factory.clients.size)
    }

    @Test
    fun closeIsIdempotentAndNextUseCreatesFreshClient() = runTest {
        val factory = FakeFactory()
        val registry = SummaryClientRegistry(factory)
        registry.summarize("one", configuration("key"), request())

        registry.close("one")
        registry.close("one")
        registry.summarize("one", configuration("key"), request())

        assertEquals(2, factory.clients.size)
        assertEquals(1, factory.clients[0].closes)
        assertEquals(0, factory.clients[1].closes)
    }

    @Test
    fun closeCancelsAndJoinsActiveRequestBeforeReturning() = runTest {
        val started = CompletableDeferred<Unit>()
        val cancelled = CompletableDeferred<Unit>()
        val engine = MockEngine {
            started.complete(Unit)
            try {
                awaitCancellation()
            } finally {
                cancelled.complete(Unit)
            }
        }
        val registry = SummaryClientRegistry(
            SummaryClientFactory { configuration ->
                AnthropicSummaryClient(configuration, engine = engine)
            },
        )
        val operation = async {
            registry.summarize("active", configuration("key"), request())
        }
        started.await()

        registry.close("active")

        assertTrue(cancelled.isCompleted)
        assertFailsWith<CancellationException> { operation.await() }
        registry.close("active")
    }

    private class FakeFactory : SummaryClientFactory {
        val clients = mutableListOf<FakeClient>()

        override fun create(configuration: SummaryConfigurationDTO): SummaryClient =
            FakeClient().also(clients::add)
    }

    private class FakeClient : SummaryClient {
        var summaries = 0
        var closes = 0

        override suspend fun summarize(request: SummaryRequestDTO): SummaryMutationDTO {
            summaries += 1
            return SummaryMutationPolicy(MillisecondsClock { 2_000L }).create(
                overview = "Overview",
                actionItems = emptyList(),
                previousModifiedAtEpochMilliseconds = request.previousModifiedAtEpochMilliseconds,
            )
        }

        override suspend fun close() {
            closes += 1
        }
    }

    private fun configuration(apiKey: String): SummaryConfigurationDTO = SummaryConfigurationDTO(
        apiKey = apiKey,
        model = "model",
        endpoint = "https://example.test/v1/messages",
    )

    private fun request(): SummaryRequestDTO = SummaryRequestDTO(
        source = "Mac",
        durationSeconds = 1.0,
        transcript = "Transcript",
        previousModifiedAtEpochMilliseconds = 1_000L,
    )
}
