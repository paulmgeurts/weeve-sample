package app.weeve.shared

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.awaitCancellation

private val interopProbeStarted: CompletableDeferred<Unit> = CompletableDeferred()
private val interopProbeCancelled: CompletableDeferred<Unit> = CompletableDeferred()

public data class InteropRequestDTO(public val value: String)

public data class InteropOutcomeDTO(public val value: String)

/** Temporary end-to-end probe removed when the production facade lands. */
@Throws(CancellationException::class)
public suspend fun runInteropProbeUntilCancelled(): String {
    interopProbeStarted.complete(Unit)

    return try {
        awaitCancellation()
    } catch (error: CancellationException) {
        interopProbeCancelled.complete(Unit)
        throw error
    }
}

@Throws(CancellationException::class)
public suspend fun awaitInteropProbeStarted(): Unit = interopProbeStarted.await()

@Throws(CancellationException::class)
public suspend fun awaitInteropProbeCancelled(): Unit = interopProbeCancelled.await()

/** Verifies that final DTOs can cross a Swift actor boundary safely. */
@Throws(CancellationException::class)
public suspend fun echoInteropRequest(request: InteropRequestDTO): InteropOutcomeDTO =
    InteropOutcomeDTO(value = request.value)
