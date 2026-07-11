@testable import CaptureFeature
import Foundation
import Testing
import WeeveAI
import WeeveCore

@MainActor
struct CaptureViewModelTests {
    private func makeViewModel(
        script: [MockLiveTranscriber.ScriptedUtterance],
        store: InMemoryTranscriptStore = InMemoryTranscriptStore()
    ) -> CaptureViewModel {
        let transcriber = MockLiveTranscriber(
            script: script,
            updateInterval: .zero,
            finishesAfterScript: true
        )
        return CaptureViewModel(transcriber: transcriber, store: store)
    }

    @Test func recordingProducesSegmentsFromTranscriber() async throws {
        let viewModel = makeViewModel(script: [
            .init("First sentence.", duration: 2),
            .init("Second sentence.", duration: 3)
        ])

        viewModel.startRecording()
        await viewModel.transcriptionTask?.value

        #expect(viewModel.liveSegments.map(\.text) == ["First sentence.", "Second sentence."])
    }

    @Test func stopSavesTranscriptToStore() async throws {
        let store = InMemoryTranscriptStore()
        let viewModel = makeViewModel(script: [.init("Persist me.", duration: 2)], store: store)

        viewModel.startRecording()
        await viewModel.transcriptionTask?.value
        await viewModel.stopRecording()

        let saved = try await store.allTranscripts()
        #expect(saved.count == 1)
        #expect(saved[0].segments.map(\.text) == ["Persist me."])
        #expect(saved[0].source == .current)
        #expect(saved[0].status == .ready)
        #expect(viewModel.lastSavedTranscript == saved[0])
        #expect(viewModel.state == .idle)
    }

    @Test func stopWithoutRecordingIsANoOp() async throws {
        let store = InMemoryTranscriptStore()
        let viewModel = makeViewModel(script: [], store: store)

        await viewModel.stopRecording()

        #expect(try await store.allTranscripts().isEmpty)
        #expect(viewModel.state == .idle)
    }

    @Test func failedTranscriptionSurfacesSpecificMessage() async throws {
        let viewModel = CaptureViewModel(
            transcriber: FailingLiveTranscriber(error: TranscriptionError.siriAndDictationDisabled),
            store: InMemoryTranscriptStore()
        )

        viewModel.startRecording()
        await viewModel.transcriptionTask?.value

        #expect(viewModel.errorMessage?.contains("Siri or Dictation") == true)
        #expect(viewModel.state == .idle)
    }

    @Test func repeatedStartWhileStartingCreatesOneSession() async throws {
        let transcriber = StartGateLiveTranscriber()
        let viewModel = CaptureViewModel(
            transcriber: transcriber,
            store: InMemoryTranscriptStore()
        )

        viewModel.startRecording()
        viewModel.startRecording()
        await transcriber.releaseStart()
        await viewModel.transcriptionTask?.value

        #expect(await transcriber.startCount == 1)
    }

    @Test func stoppingDuringStartupCancelsWithoutSavingOrError() async throws {
        let transcriber = StartGateLiveTranscriber()
        let store = InMemoryTranscriptStore()
        let viewModel = CaptureViewModel(transcriber: transcriber, store: store)

        viewModel.startRecording()
        await transcriber.waitUntilStarted()
        await viewModel.toggleRecording()

        #expect(await transcriber.startCount == 1)
        #expect(await transcriber.stopCount == 1)
        #expect(viewModel.state == .idle)
        #expect(viewModel.errorMessage == nil)
        #expect(try await store.allTranscripts().isEmpty)
    }

    @Test func ordinaryStartupFailureCannotStealCancellationState() async throws {
        let transcriber = StartGateLiveTranscriber(failsOnStop: true, holdsStop: true)
        let store = InMemoryTranscriptStore()
        let viewModel = CaptureViewModel(transcriber: transcriber, store: store)

        viewModel.startRecording()
        await transcriber.waitUntilStarted()
        let cancellation = Task { await viewModel.toggleRecording() }
        await transcriber.waitUntilStopIsHeld()

        #expect(viewModel.state == .saving)
        #expect(viewModel.errorMessage == nil)
        viewModel.startRecording()
        #expect(await transcriber.startCount == 1)

        await transcriber.releaseStop()
        await cancellation.value

        #expect(viewModel.state == .idle)
        #expect(viewModel.errorMessage == nil)
        #expect(try await store.allTranscripts().isEmpty)
    }

    @Test func userMessagesDistinguishFailureCauses() {
        #expect(CaptureViewModel.userMessage(for: TranscriptionError.microphonePermissionDenied)
            .contains("Microphone"))
        #expect(CaptureViewModel.userMessage(for: TranscriptionError.modelUnavailable)
            .contains("speech model"))
        #expect(CaptureViewModel.userMessage(for: TranscriptionError.localeNotSupported)
            .contains("language"))
        #expect(CaptureViewModel.userMessage(for: TranscriptionError.alreadyTranscribing)
            .contains("already"))
        struct Unrelated: Error {}
        #expect(CaptureViewModel.userMessage(for: Unrelated())
            == "Transcription failed. Check microphone and speech permissions.")
    }
}

private actor StartGateLiveTranscriber: LiveTranscriber {
    private enum StartupFailure: Error { case failedDuringCancellation }

    private(set) var startCount = 0
    private(set) var stopCount = 0
    private let failsOnStop: Bool
    private let holdsStop: Bool
    private var startContinuation: CheckedContinuation<Void, any Error>?
    private var startedContinuation: CheckedContinuation<Void, Never>?
    private var stopContinuation: CheckedContinuation<Void, Never>?
    private var stopHeldContinuation: CheckedContinuation<Void, Never>?
    private var released = false
    private var started = false
    private var stopIsHeld = false

    init(failsOnStop: Bool = false, holdsStop: Bool = false) {
        self.failsOnStop = failsOnStop
        self.holdsStop = holdsStop
    }

    var isAvailable: Bool { true }

    func startTranscribing() async throws -> AsyncThrowingStream<TranscriptionUpdate, any Error> {
        startCount += 1
        started = true
        startedContinuation?.resume()
        startedContinuation = nil
        if !released {
            try await withCheckedThrowingContinuation { continuation in
                startContinuation = continuation
            }
        }
        return AsyncThrowingStream { $0.finish() }
    }

    func stopTranscribing() async {
        stopCount += 1
        if failsOnStop {
            released = true
            startContinuation?.resume(throwing: StartupFailure.failedDuringCancellation)
            startContinuation = nil
        } else {
            releaseStart()
        }
        if holdsStop {
            stopIsHeld = true
            stopHeldContinuation?.resume()
            stopHeldContinuation = nil
            await withCheckedContinuation { continuation in
                stopContinuation = continuation
            }
        }
    }

    func waitUntilStarted() async {
        guard !started else { return }
        await withCheckedContinuation { continuation in
            startedContinuation = continuation
        }
    }

    func releaseStart() {
        released = true
        startContinuation?.resume()
        startContinuation = nil
    }

    func waitUntilStopIsHeld() async {
        guard !stopIsHeld else { return }
        await withCheckedContinuation { continuation in
            stopHeldContinuation = continuation
        }
    }

    func releaseStop() {
        stopContinuation?.resume()
        stopContinuation = nil
    }
}

private struct FailingLiveTranscriber: LiveTranscriber {
    let error: any Error

    var isAvailable: Bool { false }

    func startTranscribing() throws -> AsyncThrowingStream<TranscriptionUpdate, any Error> {
        throw error
    }

    func stopTranscribing() {}
}
