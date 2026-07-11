package app.weeve.shared

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

internal class SummaryClientRegistry(
    private val factory: SummaryClientFactory,
) {
    private val mutex = Mutex()
    private val entries = mutableMapOf<String, Entry>()

    suspend fun summarize(
        handle: String,
        configuration: SummaryConfigurationDTO,
        request: SummaryRequestDTO,
    ): SummaryMutationDTO {
        if (handle.isBlank()) throw SummaryFailure.InvalidRequest()
        val client = mutex.withLock {
            val existing = entries[handle]
            if (existing != null) {
                if (!existing.matches(configuration)) throw SummaryFailure.ConfigurationConflict()
                existing.client
            } else {
                factory.create(configuration).also { created ->
                    entries[handle] = Entry(configuration, created)
                }
            }
        }
        return client.summarize(request)
    }

    suspend fun close(handle: String) {
        withContext(NonCancellable) {
            val client = mutex.withLock { entries.remove(handle)?.client }
            client?.close()
        }
    }

    private class Entry(
        configuration: SummaryConfigurationDTO,
        val client: SummaryClient,
    ) {
        private val apiKey = configuration.apiKey
        private val model = configuration.model
        private val endpoint = configuration.endpoint
        private val apiVersion = configuration.apiVersion
        private val maxTokens = configuration.maxTokens

        fun matches(other: SummaryConfigurationDTO): Boolean =
            apiKey == other.apiKey &&
                model == other.model &&
                endpoint == other.endpoint &&
                apiVersion == other.apiVersion &&
                maxTokens == other.maxTokens
    }
}

private val summaryClientRegistry = SummaryClientRegistry(
    factory = SummaryClientFactory { configuration -> AnthropicSummaryClient(configuration) },
)

@Throws(CancellationException::class)
public suspend fun summarizeTranscript(
    handle: String,
    configuration: SummaryConfigurationDTO,
    request: SummaryRequestDTO,
): SummaryOutcomeDTO = try {
    SummaryOutcomeDTO.success(
        summaryClientRegistry.summarize(handle, configuration, request),
    )
} catch (error: CancellationException) {
    throw error
} catch (error: SummaryFailure) {
    SummaryOutcomeDTO.failure(error.toDTO())
} catch (_: Throwable) {
    SummaryOutcomeDTO.failure(unexpectedErrorDTO())
}

/** Idempotently removes a client. Closing cancels requests using that client. */
@Throws(CancellationException::class)
public suspend fun closeSummaryClient(handle: String): Unit =
    try {
        summaryClientRegistry.close(handle)
    } catch (error: CancellationException) {
        throw error
    } catch (_: Throwable) {
        // Cleanup must not let an undeclared Kotlin exception cross the
        // Objective-C framework boundary.
    }
