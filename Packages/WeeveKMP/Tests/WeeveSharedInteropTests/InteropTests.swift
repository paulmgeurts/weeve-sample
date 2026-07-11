import Foundation
import Testing
import WeeveShared

@Suite("Kotlin to Swift concurrency interop")
struct InteropTests {
    @Test("Swift task cancellation reaches the Kotlin coroutine")
    func cancellationIsBidirectional() async throws {
        let operation = Task {
            try await runInteropProbeUntilCancelled()
        }

        try await awaitInteropProbeStarted()
        operation.cancel()

        await #expect(throws: CancellationError.self) {
            try await operation.value
        }
        try await awaitInteropProbeCancelled()
    }

    @Test("Kotlin DTOs are consumed inside the owning Swift actor")
    func dtoRoundTripIsStrictConcurrencySafe() async throws {
        let echo = InteropEchoActor()

        #expect(try await echo.value(for: "portable") == "portable")
    }
}

private actor InteropEchoActor {
    func value(for value: String) async throws -> String {
        let request = InteropRequestDTO(value: value)
        let outcome = try await echoInteropRequest(request: request)
        return outcome.value
    }
}
