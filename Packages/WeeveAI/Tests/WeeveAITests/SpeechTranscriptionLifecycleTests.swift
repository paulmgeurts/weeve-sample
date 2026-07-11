import Foundation
import Testing
@testable import WeeveAI

struct SpeechTranscriptionLifecycleTests {
    @Test
    func duplicateStartIsRejected() throws {
        var lifecycle = SpeechTranscriptionLifecycle()
        let firstCandidate = lifecycle.begin()
        let first = try #require(firstCandidate)

        let duplicate = lifecycle.begin()

        #expect(duplicate == nil)
        #expect(lifecycle.isStarting(first))
    }

    @Test
    func stoppingStartupDoesNotFinalize() throws {
        var lifecycle = SpeechTranscriptionLifecycle()
        let sessionCandidate = lifecycle.begin()
        _ = try #require(sessionCandidate)

        let stopCandidate = lifecycle.beginStopping()
        let stop = try #require(stopCandidate)

        #expect(!stop.shouldFinalize)
        lifecycle.finish(stop.sessionID)
        #expect(lifecycle.state == .idle)
    }

    @Test
    func stoppingRunningSessionFinalizes() throws {
        var lifecycle = SpeechTranscriptionLifecycle()
        let sessionCandidate = lifecycle.begin()
        let sessionID = try #require(sessionCandidate)
        let markedRunning = lifecycle.markRunning(sessionID)
        #expect(markedRunning)

        let stopCandidate = lifecycle.beginStopping()
        let stop = try #require(stopCandidate)

        #expect(stop.shouldFinalize)
    }

    @Test
    func staleSessionCannotAffectReplacement() throws {
        var lifecycle = SpeechTranscriptionLifecycle()
        let oldSessionCandidate = lifecycle.begin()
        let oldSession = try #require(oldSessionCandidate)
        let oldStopCandidate = lifecycle.beginStopping()
        let oldStop = try #require(oldStopCandidate)
        lifecycle.finish(oldStop.sessionID)
        let newSessionCandidate = lifecycle.begin()
        let newSession = try #require(newSessionCandidate)

        lifecycle.finish(oldSession)

        #expect(lifecycle.isStarting(newSession))
    }

    @Test
    func repeatedStopSignalsAreIgnored() throws {
        var lifecycle = SpeechTranscriptionLifecycle()
        let sessionCandidate = lifecycle.begin()
        let sessionID = try #require(sessionCandidate)

        let firstStop = lifecycle.beginStopping(sessionID: sessionID)
        let repeatedStop = lifecycle.beginStopping(sessionID: sessionID)

        #expect(firstStop)
        #expect(!repeatedStop)
        #expect(lifecycle.stoppingSessionID == sessionID)
    }

    @Test
    func cleanupIsSingleOwnerUntilTheOldSessionFinishes() {
        var ownership = SpeechCleanupOwnership()
        let oldSession = UUID()
        let replacement = UUID()

        let firstClaim = ownership.claim(sessionID: oldSession)
        let duplicateClaim = ownership.claim(sessionID: oldSession)
        let earlyReplacementClaim = ownership.claim(sessionID: replacement)

        #expect(firstClaim)
        #expect(!duplicateClaim)
        #expect(!earlyReplacementClaim)

        ownership.finish(sessionID: oldSession)

        let replacementClaim = ownership.claim(sessionID: replacement)
        #expect(replacementClaim)
    }

    @Test
    func cancellingAStartupWaiterCancelsItsOwnedTask() async {
        let gate = CancellableStartupGate()
        let startupTask = Task<Void, any Error> {
            try await withTaskCancellationHandler {
                try await gate.wait()
            } onCancel: {
                Task { await gate.cancel() }
            }
        }
        let waiter = Task {
            try await valuePropagatingCancellation(from: startupTask)
        }

        await gate.waitUntilStarted()
        waiter.cancel()

        await #expect(throws: CancellationError.self) {
            try await waiter.value
        }
        #expect(await gate.wasCancelled)
    }

    @Test(arguments: [
        (true, true),
        (false, false)
    ])
    func onlyOwnedReservationsAreReleased(didReserve: Bool, expected: Bool) {
        #expect(SpeechAssetReservationOwnership(
            localeWasNewlyReserved: didReserve
        ).shouldRelease == expected)
    }
}

private actor CancellableStartupGate {
    private var waitContinuation: CheckedContinuation<Void, any Error>?
    private var startedContinuation: CheckedContinuation<Void, Never>?
    private var started = false
    private(set) var wasCancelled = false

    func wait() async throws {
        started = true
        startedContinuation?.resume()
        startedContinuation = nil
        if wasCancelled { throw CancellationError() }

        try await withCheckedThrowingContinuation { continuation in
            waitContinuation = continuation
        }
    }

    func waitUntilStarted() async {
        guard !started else { return }
        await withCheckedContinuation { continuation in
            startedContinuation = continuation
        }
    }

    func cancel() {
        wasCancelled = true
        waitContinuation?.resume(throwing: CancellationError())
        waitContinuation = nil
    }
}
