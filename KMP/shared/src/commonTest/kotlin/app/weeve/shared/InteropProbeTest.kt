package app.weeve.shared

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertFailsWith

class InteropProbeTest {
    @Test
    fun cancellationIsObservableWithoutTimingAssumptions() = runTest {
        val operation = async { runInteropProbeUntilCancelled() }

        awaitInteropProbeStarted()
        operation.cancelAndJoin()
        awaitInteropProbeCancelled()

        assertFailsWith<CancellationException> { operation.await() }
    }

    @Test
    fun dtoRoundTripPreservesValue() = runTest {
        val outcome = echoInteropRequest(InteropRequestDTO(value = "portable"))

        kotlin.test.assertEquals("portable", outcome.value)
    }
}
