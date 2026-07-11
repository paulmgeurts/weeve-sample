@preconcurrency import AVFoundation
import Foundation
import Speech
import Synchronization
import WeeveCore

/// On-device live transcription via the OS 26 `SpeechAnalyzer` +
/// `SpeechTranscriber` pipeline.
///
/// Unlike the legacy `SFSpeechRecognizer` path (`SpeechLiveTranscriber`),
/// this engine works with Siri and Dictation disabled, needs no
/// speech-recognition authorization (only microphone), and reports each
/// utterance as its own final result — so transcripts get real
/// sentence-level segments with audio timestamps.
@available(iOS 26.0, macOS 26.0, *)
public actor SpeechAnalyzerLiveTranscriber: LiveTranscriber {
    private let audioEngine = AVAudioEngine()
    private var analyzer: SpeechAnalyzer?
    private var inputBuilder: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var continuation: AsyncThrowingStream<TranscriptionUpdate, any Error>.Continuation?

    public init() {}

    public var isAvailable: Bool {
        SpeechTranscriber.isAvailable
    }

    public func startTranscribing() async throws -> AsyncThrowingStream<TranscriptionUpdate, any Error> {
        try await requestMicrophonePermission()

        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) else {
            throw TranscriptionError.localeNotSupported
        }

        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults],
            attributeOptions: []
        )
        try await installModelIfNeeded(for: transcriber, locale: locale)

        guard let analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw TranscriptionError.recognizerUnavailable
        }

        let (updates, continuation) = AsyncThrowingStream<TranscriptionUpdate, any Error>.makeStream()
        self.continuation = continuation

        resultsTask = Task {
            do {
                for try await result in transcriber.results {
                    continuation.yield(TranscriptionUpdate(
                        text: String(result.text.characters),
                        isFinal: result.isFinal,
                        start: result.range.start.seconds.isFinite ? result.range.start.seconds : 0,
                        duration: result.range.duration.seconds.isFinite ? result.range.duration.seconds : 0
                    ))
                }
                continuation.finish()
            } catch {
                Log.capture.error("SpeechAnalyzer results failed: \(error)")
                continuation.finish(throwing: error)
            }
        }

        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        #endif

        let (inputSequence, inputBuilder) = AsyncStream<AnalyzerInput>.makeStream()
        self.inputBuilder = inputBuilder

        let inputNode = audioEngine.inputNode
        let micFormat = inputNode.outputFormat(forBus: 0)
        guard micFormat.sampleRate > 0,
              let converter = AVAudioConverter(from: micFormat, to: analyzerFormat) else {
            throw TranscriptionError.recognizerUnavailable
        }

        // The tap runs on a realtime audio thread: capture only locals and
        // convert the hardware format to the analyzer's expected format —
        // mismatched buffers are silently dropped by the analyzer.
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: micFormat) { buffer, _ in
            guard let converted = Self.convert(buffer, with: converter, to: analyzerFormat) else { return }
            inputBuilder.yield(AnalyzerInput(buffer: converted))
        }
        audioEngine.prepare()
        try audioEngine.start()

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        try await analyzer.start(inputSequence: inputSequence)
        self.analyzer = analyzer

        Log.capture.info("SpeechAnalyzer transcription started (locale \(locale.identifier, privacy: .public))")
        return updates
    }

    public func stopTranscribing() async {
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        inputBuilder?.finish()
        inputBuilder = nil

        // Flush remaining audio into a final result before tearing down;
        // the results loop then completes and finishes the update stream.
        do {
            try await analyzer?.finalizeAndFinishThroughEndOfInput()
        } catch {
            Log.capture.error("Finalizing transcription failed: \(error)")
        }
        await resultsTask?.value
        resultsTask = nil
        // Safety net; finishing twice is a no-op.
        continuation?.finish()
        continuation = nil
        analyzer = nil
        Log.capture.info("SpeechAnalyzer transcription stopped")
    }

    /// The transcriber's language model is a system-shared asset that may
    /// not be installed yet; the first run downloads it.
    private func installModelIfNeeded(for transcriber: SpeechTranscriber, locale: Locale) async throws {
        let installed = await Set(SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) })
        guard !installed.contains(locale.identifier(.bcp47)) else { return }
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                Log.capture.info("Downloading speech model for \(locale.identifier, privacy: .public)")
                try await request.downloadAndInstall()
            }
        } catch {
            Log.capture.error("Speech model install failed: \(error)")
            throw TranscriptionError.modelUnavailable
        }
    }

    private func requestMicrophonePermission() async throws {
        #if os(iOS)
        let granted = await AVAudioApplication.requestRecordPermission()
        #else
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        #endif
        guard granted else {
            throw TranscriptionError.microphonePermissionDenied
        }
    }

    private static func convert(
        _ buffer: AVAudioPCMBuffer,
        with converter: AVAudioConverter,
        to format: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }

        let consumed = Mutex(false)
        var conversionError: NSError?
        converter.convert(to: converted, error: &conversionError) { _, outStatus in
            let hasData = consumed.withLock { value in
                guard !value else { return false }
                value = true
                return true
            }
            if !hasData {
                outStatus.pointee = .noDataNow
                return nil
            }
            outStatus.pointee = .haveData
            return buffer
        }
        return conversionError == nil ? converted : nil
    }
}
