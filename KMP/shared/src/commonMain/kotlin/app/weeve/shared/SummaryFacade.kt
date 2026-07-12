package app.weeve.shared

import app.weeve.shared.domain.summary.SummaryClientFactory
import app.weeve.shared.domain.summary.SummaryClientRegistry
import app.weeve.shared.domain.summary.SummaryFailure
import app.weeve.shared.domain.summary.toDTO
import app.weeve.shared.domain.summary.unexpectedErrorDTO
import kotlinx.coroutines.CancellationException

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
