import Foundation

/// A partial or final speech recognition result for the current utterance.
public struct TranscriptionUpdate: Sendable, Equatable {
    /// Recognized text of the utterance so far (partial) or its final form.
    public var text: String
    public var isFinal: Bool
    /// Offset of the utterance from the start of the recording, in seconds.
    public var start: TimeInterval
    public var duration: TimeInterval

    public init(text: String, isFinal: Bool, start: TimeInterval, duration: TimeInterval) {
        self.text = text
        self.isFinal = isFinal
        self.start = start
        self.duration = duration
    }
}

/// Owns the microphone and speech recognition session. Features consume the
/// update stream and never touch AVFoundation/Speech directly.
public protocol LiveTranscriber: Sendable {
    var isAvailable: Bool { get async }

    /// Starts capturing and returns a stream of updates. The stream stays
    /// open until `stopTranscribing()` or an unrecoverable error.
    func startTranscribing() async throws -> AsyncThrowingStream<TranscriptionUpdate, any Error>
    func stopTranscribing() async
}

public enum TranscriptionError: Error, Equatable {
    case alreadyTranscribing
    case recognizerUnavailable
    case speechPermissionDenied
    case microphonePermissionDenied
    /// No on-device speech model exists for the user's language.
    case localeNotSupported
    /// The speech model assets are not installed and could not be
    /// downloaded (typically: first run without a network connection).
    case modelUnavailable
    /// The legacy `SFSpeechRecognizer` on-device engine refuses to run while
    /// both Siri and Dictation are disabled in system settings
    /// (kLSRErrorDomain). Only reachable on OS versions before 26.
    case siriAndDictationDisabled
}
