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

    @Test func userMessagesDistinguishFailureCauses() {
        #expect(CaptureViewModel.userMessage(for: TranscriptionError.microphonePermissionDenied)
            .contains("Microphone"))
        #expect(CaptureViewModel.userMessage(for: TranscriptionError.modelUnavailable)
            .contains("speech model"))
        #expect(CaptureViewModel.userMessage(for: TranscriptionError.localeNotSupported)
            .contains("language"))
        struct Unrelated: Error {}
        #expect(CaptureViewModel.userMessage(for: Unrelated())
            == "Transcription failed. Check microphone and speech permissions.")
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
