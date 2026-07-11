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

    @Test("Production facade DTOs cross a Swift actor boundary")
    func summaryFacadeIsStrictConcurrencySafe() async throws {
        let facade = InvalidSummaryFacadeActor()

        #expect(try await facade.errorCode() == "invalid_request")
        try await facade.close()
    }
}

private actor InteropEchoActor {
    func value(for value: String) async throws -> String {
        let request = InteropRequestDTO(value: value)
        let outcome = try await echoInteropRequest(request: request)
        return outcome.value
    }
}

private actor InvalidSummaryFacadeActor {
    private let handle = ""

    func errorCode() async throws -> String? {
        let configuration = SummaryConfigurationDTO(
            apiKey: "test-key",
            model: "test-model",
            endpoint: "https://example.test/v1/messages",
            apiVersion: "2023-06-01",
            maxTokens: 1_024)
        let request = SummaryRequestDTO(
            source: "Mac",
            durationSeconds: 1,
            transcript: "Transcript",
            previousModifiedAtEpochMilliseconds: 1_000)
        let outcome = try await summarizeTranscript(
            handle: handle,
            configuration: configuration,
            request: request)
        return outcome.error?.code
    }

    func close() async throws {
        try await closeSummaryClient(handle: handle)
    }
}
