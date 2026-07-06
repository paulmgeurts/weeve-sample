import Foundation

/// Scripted transcriber for tests, previews, and the simulator (which has no
/// microphone speech input). Emits word-by-word partials followed by a final
/// update per utterance, mimicking the real recognizer's behavior.
public actor MockLiveTranscriber: LiveTranscriber {
    public struct ScriptedUtterance: Sendable {
        public var text: String
        public var duration: TimeInterval

        public init(_ text: String, duration: TimeInterval = 3) {
            self.text = text
            self.duration = duration
        }
    }

    public static let defaultScript: [ScriptedUtterance] = [
        ScriptedUtterance("This is a mock transcription running in the simulator.", duration: 3.5),
        ScriptedUtterance("On a real device the Speech framework transcribes your microphone instead.", duration: 4.5)
    ]

    private let script: [ScriptedUtterance]
    private let updateInterval: Duration
    /// When true the stream ends after the script instead of staying open —
    /// lets tests await completion deterministically.
    private let finishesAfterScript: Bool

    private var playback: Task<Void, Never>?
    private var continuation: AsyncThrowingStream<TranscriptionUpdate, any Error>.Continuation?

    public init(
        script: [ScriptedUtterance] = MockLiveTranscriber.defaultScript,
        updateInterval: Duration = .milliseconds(150),
        finishesAfterScript: Bool = false
    ) {
        self.script = script
        self.updateInterval = updateInterval
        self.finishesAfterScript = finishesAfterScript
    }

    public var isAvailable: Bool { true }

    public func startTranscribing() throws -> AsyncThrowingStream<TranscriptionUpdate, any Error> {
        let (stream, continuation) = AsyncThrowingStream<TranscriptionUpdate, any Error>.makeStream()
        self.continuation = continuation

        playback = Task { [script, updateInterval, finishesAfterScript] in
            var clock: TimeInterval = 0
            for utterance in script {
                var partial = ""
                for word in utterance.text.split(separator: " ") {
                    guard !Task.isCancelled else { return }
                    partial += partial.isEmpty ? String(word) : " \(word)"
                    continuation.yield(TranscriptionUpdate(
                        text: partial,
                        isFinal: false,
                        start: clock,
                        duration: utterance.duration
                    ))
                    try? await Task.sleep(for: updateInterval)
                }
                continuation.yield(TranscriptionUpdate(
                    text: utterance.text,
                    isFinal: true,
                    start: clock,
                    duration: utterance.duration
                ))
                clock += utterance.duration
            }
            if finishesAfterScript {
                continuation.finish()
            }
        }
        return stream
    }

    public func stopTranscribing() {
        playback?.cancel()
        playback = nil
        continuation?.finish()
        continuation = nil
    }
}
