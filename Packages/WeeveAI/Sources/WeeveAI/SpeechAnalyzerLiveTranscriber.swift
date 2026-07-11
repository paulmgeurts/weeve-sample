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
    private typealias UpdateStream = AsyncThrowingStream<TranscriptionUpdate, any Error>

    private let audioEngine = AVAudioEngine()
    private var lifecycle = SpeechTranscriptionLifecycle()
    private var cleanupOwnership = SpeechCleanupOwnership()
    private var cleanupWaiters: [UUID: [CheckedContinuation<Void, Never>]] = [:]
    private var startup: (sessionID: UUID, task: Task<UpdateStream, any Error>)?
    private var analyzer: SpeechAnalyzer?
    private var inputBuilder: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var continuation: AsyncThrowingStream<TranscriptionUpdate, any Error>.Continuation?
    private var reservedLocale: Locale?
    private var ownsLocaleReservation = false
    private var tapInstalled = false
    private var audioSessionActive = false

    public init() {}

    public var isAvailable: Bool {
        SpeechTranscriber.isAvailable
    }

    public func startTranscribing() async throws -> AsyncThrowingStream<TranscriptionUpdate, any Error> {
        guard let sessionID = lifecycle.begin() else {
            throw TranscriptionError.alreadyTranscribing
        }

        let task = Task { try await self.startSession(sessionID: sessionID) }
        startup = (sessionID, task)

        do {
            let updates = try await valuePropagatingCancellation(from: task)
            if startup?.sessionID == sessionID {
                startup = nil
            }
            return updates
        } catch {
            if startup?.sessionID == sessionID {
                startup = nil
            }
            throw error
        }
    }

    private func startSession(sessionID: UUID) async throws -> UpdateStream {
        do {
            try await requestMicrophonePermission()
            try ensureStartupIsCurrent(sessionID)

            guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) else {
                throw TranscriptionError.localeNotSupported
            }
            try ensureStartupIsCurrent(sessionID)
            try await reserveAssets(for: locale, sessionID: sessionID)

            let transcriber = SpeechTranscriber(
                locale: locale,
                transcriptionOptions: [],
                reportingOptions: [.volatileResults],
                attributeOptions: []
            )
            try await installModelIfNeeded(for: transcriber, locale: locale)
            try ensureStartupIsCurrent(sessionID)

            guard let analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
                throw TranscriptionError.recognizerUnavailable
            }
            try ensureStartupIsCurrent(sessionID)

            let (updates, continuation) = AsyncThrowingStream<TranscriptionUpdate, any Error>.makeStream()
            self.continuation = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.streamTerminated(sessionID: sessionID) }
            }

            resultsTask = Task { [weak self] in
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
                    await self?.resultPumpCompleted(sessionID: sessionID)
                } catch is CancellationError {
                    continuation.finish()
                    await self?.resultPumpCompleted(sessionID: sessionID)
                } catch {
                    Log.capture.error("SpeechAnalyzer results failed: \(error)")
                    continuation.finish(throwing: error)
                    await self?.resultPumpFailed(sessionID: sessionID)
                }
            }

            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            audioSessionActive = true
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
            // convert the hardware format to the analyzer's expected format.
            inputNode.installTap(onBus: 0, bufferSize: 4096, format: micFormat) { buffer, _ in
                guard let converted = Self.convert(buffer, with: converter, to: analyzerFormat) else { return }
                inputBuilder.yield(AnalyzerInput(buffer: converted))
            }
            tapInstalled = true
            audioEngine.prepare()
            try audioEngine.start()

            let analyzer = SpeechAnalyzer(modules: [transcriber])
            self.analyzer = analyzer
            try await analyzer.start(inputSequence: inputSequence)
            try ensureStartupIsCurrent(sessionID)
            guard lifecycle.markRunning(sessionID) else { throw CancellationError() }

            Log.capture.info("SpeechAnalyzer transcription started (locale \(locale.identifier, privacy: .public))")
            return updates
        } catch {
            _ = lifecycle.beginStopping(sessionID: sessionID)
            if claimCleanup(sessionID: sessionID) {
                await cleanup(sessionID: sessionID, finalize: false, waitForResultsTask: true)
            } else {
                await waitForCleanup(sessionID: sessionID)
            }
            throw error
        }
    }

    public func stopTranscribing() async {
        if let sessionID = lifecycle.stoppingSessionID {
            await waitForCleanup(sessionID: sessionID)
            return
        }

        guard let stop = lifecycle.beginStopping() else { return }

        if !stop.shouldFinalize {
            let startupTask = startup?.sessionID == stop.sessionID ? startup?.task : nil
            startupTask?.cancel()
            _ = await startupTask?.result
            if startup?.sessionID == stop.sessionID {
                startup = nil
            }
            return
        }

        if claimCleanup(sessionID: stop.sessionID) {
            await cleanup(
                sessionID: stop.sessionID,
                finalize: stop.shouldFinalize,
                waitForResultsTask: true
            )
        } else {
            await waitForCleanup(sessionID: stop.sessionID)
        }
    }

    private func ensureStartupIsCurrent(_ sessionID: UUID) throws {
        try Task.checkCancellation()
        guard lifecycle.isStarting(sessionID) else { throw CancellationError() }
    }

    private func reserveAssets(for locale: Locale, sessionID: UUID) async throws {
        let didReserve: Bool
        do {
            didReserve = try await AssetInventory.reserve(locale: locale)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            Log.capture.error("Speech asset reservation failed: \(error)")
            throw TranscriptionError.modelUnavailable
        }

        let ownership = SpeechAssetReservationOwnership(localeWasNewlyReserved: didReserve)
        guard lifecycle.isStarting(sessionID), !Task.isCancelled else {
            if ownership.shouldRelease {
                _ = await AssetInventory.release(reservedLocale: locale)
            }
            throw CancellationError()
        }

        reservedLocale = locale
        ownsLocaleReservation = ownership.shouldRelease
    }

    private func streamTerminated(sessionID: UUID) async {
        guard lifecycle.beginStopping(sessionID: sessionID) else { return }
        guard claimCleanup(sessionID: sessionID) else { return }
        await cleanup(sessionID: sessionID, finalize: false, waitForResultsTask: true)
    }

    private func resultPumpCompleted(sessionID: UUID) async {
        guard lifecycle.beginStopping(sessionID: sessionID) else { return }
        guard claimCleanup(sessionID: sessionID) else { return }
        await cleanup(sessionID: sessionID, finalize: false, waitForResultsTask: false)
    }

    private func resultPumpFailed(sessionID: UUID) async {
        guard lifecycle.beginStopping(sessionID: sessionID) else { return }
        guard claimCleanup(sessionID: sessionID) else { return }
        await cleanup(sessionID: sessionID, finalize: false, waitForResultsTask: false)
    }

    private func claimCleanup(sessionID: UUID) -> Bool {
        guard lifecycle.isCurrent(sessionID) else { return false }
        return cleanupOwnership.claim(sessionID: sessionID)
    }

    private func waitForCleanup(sessionID: UUID) async {
        guard lifecycle.isCurrent(sessionID) else { return }
        await withCheckedContinuation { continuation in
            cleanupWaiters[sessionID, default: []].append(continuation)
        }
    }

    private func cleanup(
        sessionID: UUID,
        finalize: Bool,
        waitForResultsTask: Bool
    ) async {
        guard lifecycle.isCurrent(sessionID), cleanupOwnership.sessionID == sessionID else { return }

        // Claim every actor-owned resource before the first suspension. Late
        // callbacks can observe `.stopping`, but cannot acquire or clear any
        // resource owned by this teardown.
        let activeAnalyzer = analyzer
        analyzer = nil
        let activeResultsTask = resultsTask
        resultsTask = nil
        let activeContinuation = continuation
        continuation = nil
        let localeToRelease = ownsLocaleReservation ? reservedLocale : nil
        reservedLocale = nil
        ownsLocaleReservation = false
        #if os(iOS)
        let shouldDeactivateAudioSession = audioSessionActive
        audioSessionActive = false
        #endif

        audioEngine.stop()
        if tapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }

        inputBuilder?.finish()
        inputBuilder = nil

        var cancelResults = !finalize
        if let activeAnalyzer {
            if finalize {
                do {
                    try await activeAnalyzer.finalizeAndFinishThroughEndOfInput()
                } catch {
                    Log.capture.error("SpeechAnalyzer finalization failed: \(error)")
                    cancelResults = true
                    await activeAnalyzer.cancelAndFinishNow()
                }
            } else {
                await activeAnalyzer.cancelAndFinishNow()
            }
        }

        if cancelResults {
            activeResultsTask?.cancel()
        }
        if waitForResultsTask {
            await activeResultsTask?.value
        }

        activeContinuation?.finish()

        #if os(iOS)
        if shouldDeactivateAudioSession {
            do {
                try AVAudioSession.sharedInstance().setActive(
                    false,
                    options: .notifyOthersOnDeactivation
                )
            } catch {
                Log.capture.error("Audio session deactivation failed: \(error)")
            }
        }
        #endif

        if let localeToRelease {
            _ = await AssetInventory.release(reservedLocale: localeToRelease)
        }

        lifecycle.finish(sessionID)
        cleanupOwnership.finish(sessionID: sessionID)
        let waiters = cleanupWaiters.removeValue(forKey: sessionID) ?? []
        for waiter in waiters {
            waiter.resume()
        }
        Log.capture.info("SpeechAnalyzer transcription stopped")
    }

    /// The transcriber's language model is a system-shared asset that may
    /// not be installed yet; the first run downloads it.
    private func installModelIfNeeded(for transcriber: SpeechTranscriber, locale: Locale) async throws {
        let installed = await Set(SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) })
        try Task.checkCancellation()
        guard !installed.contains(locale.identifier(.bcp47)) else { return }
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                Log.capture.info("Downloading speech model for \(locale.identifier, privacy: .public)")
                try await request.downloadAndInstall()
                try Task.checkCancellation()
            }
        } catch is CancellationError {
            throw CancellationError()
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
        try Task.checkCancellation()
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
