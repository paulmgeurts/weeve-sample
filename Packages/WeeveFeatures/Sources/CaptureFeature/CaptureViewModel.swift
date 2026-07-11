import Foundation
import Observation
import WeeveAI
import WeeveCore
import WeeveKMPBridge

public enum CaptureState: Equatable {
    case idle
    case starting
    case recording(startedAt: Date)
    case saving
}

@MainActor
@Observable
public final class CaptureViewModel {
    public private(set) var state: CaptureState = .idle
    public private(set) var errorMessage: String?
    /// Saved after the last stop, so the UI can offer "view transcript".
    public private(set) var lastSavedTranscript: Transcript?

    public var liveSegments: [TranscriptSegment] { assembler.segments }
    public var volatileText: String { assembler.volatileText }

    private var assembler = KMPTranscriptAssembler()
    private let transcriber: any LiveTranscriber
    private let store: any TranscriptStore
    /// Internal for deterministic test synchronization.
    var transcriptionTask: Task<Void, Never>?

    public init(transcriber: any LiveTranscriber, store: any TranscriptStore) {
        self.transcriber = transcriber
        self.store = store
    }

    public var isRecording: Bool {
        if case .recording = state { return true }
        return false
    }

    public var isStarting: Bool { state == .starting }

    public func toggleRecording() async {
        switch state {
        case .idle:
            startRecording()
        case .starting:
            await cancelStartingRecording()
        case .recording:
            await stopRecording()
        case .saving:
            break
        }
    }

    public func startRecording() {
        guard state == .idle else { return }
        errorMessage = nil
        lastSavedTranscript = nil
        assembler = KMPTranscriptAssembler()
        state = .starting

        transcriptionTask = Task {
            do {
                let updates = try await transcriber.startTranscribing()
                try Task.checkCancellation()
                guard state == .starting else { throw CancellationError() }
                state = .recording(startedAt: .now)
                for try await update in updates {
                    assembler.apply(update)
                }
            } catch is CancellationError {
                if state == .starting {
                    state = .idle
                }
            } catch {
                guard state != .saving else { return }
                Log.capture.error("Transcription failed: \(error)")
                errorMessage = Self.userMessage(for: error)
                state = .idle
            }
        }
    }

    public func stopRecording() async {
        guard case .recording(let startedAt) = state else { return }
        state = .saving

        await transcriber.stopTranscribing()
        await transcriptionTask?.value
        transcriptionTask = nil

        let elapsed = Date.now.timeIntervalSince(startedAt)
        assembler.finalize(elapsed: elapsed)

        let transcript = Transcript(
            title: "Recording \(startedAt.formatted(date: .abbreviated, time: .shortened))",
            createdAt: startedAt,
            duration: max(assembler.duration, elapsed),
            source: .current,
            segments: assembler.segments
        )

        do {
            try await store.save(transcript)
            lastSavedTranscript = transcript
        } catch {
            Log.capture.error("Failed to save transcript: \(error)")
            errorMessage = "Could not save the recording."
        }
        state = .idle
    }

    private func cancelStartingRecording() async {
        guard state == .starting else { return }
        state = .saving

        let task = transcriptionTask
        task?.cancel()
        await transcriber.stopTranscribing()
        await task?.value
        transcriptionTask = nil
        state = .idle
    }

    /// Internal for tests.
    static func userMessage(for error: any Error) -> String {
        switch error as? TranscriptionError {
        case .alreadyTranscribing:
            "A recording is already starting or in progress."
        case .microphonePermissionDenied:
            "Microphone access is denied. Allow it in Settings to record."
        case .speechPermissionDenied:
            "Speech recognition access is denied. Allow it in Settings to record."
        case .siriAndDictationDisabled:
            "On-device transcription needs Siri or Dictation enabled in System Settings > Keyboard."
        case .modelUnavailable:
            "The speech model isn't installed yet. Connect to the internet and try again."
        case .localeNotSupported:
            "On-device transcription doesn't support your language yet."
        case .recognizerUnavailable, nil:
            "Transcription failed. Check microphone and speech permissions."
        }
    }
}
