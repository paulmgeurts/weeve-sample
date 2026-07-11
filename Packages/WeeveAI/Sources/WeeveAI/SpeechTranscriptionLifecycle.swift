import Foundation

func valuePropagatingCancellation<Success: Sendable>(
    from task: Task<Success, any Error>
) async throws -> Success {
    try await withTaskCancellationHandler {
        try await task.value
    } onCancel: {
        task.cancel()
    }
}

struct SpeechTranscriptionLifecycle: Equatable {
    enum State: Equatable {
        case idle
        case starting(UUID)
        case running(UUID)
        case stopping(UUID)
    }

    private(set) var state = State.idle

    mutating func begin(sessionID: UUID = UUID()) -> UUID? {
        guard state == .idle else { return nil }
        state = .starting(sessionID)
        return sessionID
    }

    func isStarting(_ sessionID: UUID) -> Bool {
        state == .starting(sessionID)
    }

    var stoppingSessionID: UUID? {
        guard case .stopping(let sessionID) = state else { return nil }
        return sessionID
    }

    func isCurrent(_ sessionID: UUID) -> Bool {
        switch state {
        case .starting(let currentID), .running(let currentID), .stopping(let currentID):
            currentID == sessionID
        case .idle:
            false
        }
    }

    mutating func markRunning(_ sessionID: UUID) -> Bool {
        guard isStarting(sessionID) else { return false }
        state = .running(sessionID)
        return true
    }

    mutating func beginStopping() -> (sessionID: UUID, shouldFinalize: Bool)? {
        switch state {
        case .starting(let sessionID):
            state = .stopping(sessionID)
            return (sessionID, false)
        case .running(let sessionID):
            state = .stopping(sessionID)
            return (sessionID, true)
        case .idle, .stopping:
            return nil
        }
    }

    mutating func beginStopping(sessionID: UUID) -> Bool {
        switch state {
        case .starting(let currentID) where currentID == sessionID,
             .running(let currentID) where currentID == sessionID:
            state = .stopping(sessionID)
            return true
        case .idle, .starting, .running, .stopping:
            return false
        }
    }

    mutating func finish(_ sessionID: UUID) {
        guard isCurrent(sessionID) else { return }
        state = .idle
    }
}

struct SpeechAssetReservationOwnership: Equatable {
    let localeWasNewlyReserved: Bool

    var shouldRelease: Bool { localeWasNewlyReserved }
}

struct SpeechCleanupOwnership: Equatable {
    private(set) var sessionID: UUID?

    mutating func claim(sessionID: UUID) -> Bool {
        guard self.sessionID == nil else { return false }
        self.sessionID = sessionID
        return true
    }

    mutating func finish(sessionID: UUID) {
        guard self.sessionID == sessionID else { return }
        self.sessionID = nil
    }
}
