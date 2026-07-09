@preconcurrency import AVFoundation
import Foundation
@preconcurrency import Speech
import WeeveCore

/// On-device live transcription via `SFSpeechRecognizer` + `AVAudioEngine`.
///
/// Legacy fallback for OS versions before 26 — newer systems use
/// `SpeechAnalyzerLiveTranscriber`. Reports the whole session as a single
/// utterance (one final segment), and its on-device engine only runs while
/// Siri or Dictation is enabled in system settings.
public actor SpeechLiveTranscriber: LiveTranscriber {
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var continuation: AsyncThrowingStream<TranscriptionUpdate, any Error>.Continuation?

    public init() {}

    public var isAvailable: Bool {
        SFSpeechRecognizer()?.isAvailable ?? false
    }

    public func startTranscribing() async throws -> AsyncThrowingStream<TranscriptionUpdate, any Error> {
        try await requestPermissions()
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            throw TranscriptionError.recognizerUnavailable
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        self.request = request

        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        #endif

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        audioEngine.prepare()
        try audioEngine.start()

        let (stream, continuation) = AsyncThrowingStream<TranscriptionUpdate, any Error>.makeStream()
        self.continuation = continuation
        let startDate = Date.now

        recognitionTask = recognizer.recognitionTask(with: request) { result, error in
            if let result {
                continuation.yield(TranscriptionUpdate(
                    text: result.bestTranscription.formattedString,
                    isFinal: result.isFinal,
                    start: 0,
                    duration: Date.now.timeIntervalSince(startDate)
                ))
                if result.isFinal {
                    continuation.finish()
                }
            }
            if let error {
                Log.capture.error("Recognition failed: \(error)")
                continuation.finish(throwing: Self.mapRecognitionError(error))
            }
        }

        Log.capture.info("Speech transcription started")
        return stream
    }

    public func stopTranscribing() {
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        recognitionTask?.finish()
        // The recognizer normally finishes the stream with a final result;
        // this is a safety net (finishing twice is a no-op).
        continuation?.finish()
        continuation = nil
        request = nil
        recognitionTask = nil
        Log.capture.info("Speech transcription stopped")
    }

    /// The legacy on-device engine (kLSRErrorDomain) refuses to run while
    /// both Siri and Dictation are off — surface that as a typed error so
    /// the UI can point users at the right setting instead of blaming
    /// app permissions.
    private static func mapRecognitionError(_ error: any Error) -> any Error {
        let nsError = error as NSError
        if nsError.domain == "kLSRErrorDomain" {
            return TranscriptionError.siriAndDictationDisabled
        }
        return error
    }

    private func requestPermissions() async throws {
        let speechStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard speechStatus == .authorized else {
            throw TranscriptionError.speechPermissionDenied
        }

        #if os(iOS)
        let microphoneGranted = await AVAudioApplication.requestRecordPermission()
        #else
        let microphoneGranted = await AVCaptureDevice.requestAccess(for: .audio)
        #endif
        guard microphoneGranted else {
            throw TranscriptionError.microphonePermissionDenied
        }
    }
}
