import CloudKit
import CryptoKit
import Foundation

struct CloudSyncLifecycle: Equatable {
    enum State: Equatable {
        case stopped
        case starting
        case running
        case blocked
    }

    private(set) var state = State.stopped

    mutating func beginStart() -> Bool {
        guard state == .stopped else { return false }
        state = .starting
        return true
    }

    mutating func markRunning() {
        state = .running
    }

    mutating func stop() {
        state = .stopped
    }

    mutating func block() {
        state = .blocked
    }
}

struct CloudSyncSession: Equatable {
    private(set) var lifecycle = CloudSyncLifecycle()
    private(set) var generation: UUID?

    mutating func begin(generation: UUID = UUID()) -> UUID? {
        guard lifecycle.beginStart() else { return nil }
        self.generation = generation
        return generation
    }

    func isCurrent(_ generation: UUID) -> Bool {
        self.generation == generation
    }

    mutating func markRunning(_ generation: UUID) -> Bool {
        guard isCurrent(generation) else { return false }
        lifecycle.markRunning()
        return true
    }

    mutating func stop() {
        generation = nil
        lifecycle.stop()
    }

    mutating func block() {
        generation = nil
        lifecycle.block()
    }
}

enum CloudAccountBindingDecision: Equatable {
    case bindCurrentAccount
    case allow
    case block
}

enum CloudAccountConsentPolicy {
    static func requiresConsent(
        hasLocalTranscripts: Bool,
        hasLegacySyncMetadata: Bool
    ) -> Bool {
        hasLocalTranscripts || hasLegacySyncMetadata
    }
}

struct CloudAccountBindingStore: Sendable {
    private struct Binding: Codable {
        let version: Int
        let accountDigest: String
    }

    let fileURL: URL

    func decision(for accountRecordName: String) throws -> CloudAccountBindingDecision {
        guard let boundAccount = try load() else { return .bindCurrentAccount }
        return boundAccount == Self.digest(accountRecordName) ? .allow : .block
    }

    func bind(to accountRecordName: String) throws {
        let data = try JSONEncoder().encode(Binding(
            version: 1,
            accountDigest: Self.digest(accountRecordName)
        ))
        try data.write(to: fileURL, options: .atomic)
    }

    private func load() throws -> String? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        let data = try Data(contentsOf: fileURL)
        let binding = try JSONDecoder().decode(Binding.self, from: data)
        guard binding.version == 1 else { throw CocoaError(.coderInvalidValue) }
        return binding.accountDigest
    }

    private static func digest(_ accountRecordName: String) -> String {
        SHA256.hash(data: Data(accountRecordName.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

enum TranscriptConflictResolution: Equatable {
    case keepLocal
    case acceptRemote

    static func decide(localModifiedAt: Date?, remoteModifiedAt: Date) -> Self {
        guard let localModifiedAt else { return .acceptRemote }
        return localModifiedAt > remoteModifiedAt ? .keepLocal : .acceptRemote
    }
}

enum CloudSaveFailureRecovery: Equatable {
    case resolveServerConflict
    case recreateZoneAndRetry
    case retryAsInsert
    case deferToEngine
    case block

    static func decide(_ code: CKError.Code) -> Self {
        switch code {
        case .serverRecordChanged: .resolveServerConflict
        case .zoneNotFound: .recreateZoneAndRetry
        case .unknownItem: .retryAsInsert
        case let code where code.isEngineTransient: .deferToEngine
        default: .block
        }
    }
}

enum CloudDeleteFailureRecovery: Equatable {
    case acceptAlreadyDeleted
    case acceptAndRecreateZone
    case deferToEngine
    case block

    static func decide(_ code: CKError.Code) -> Self {
        switch code {
        case .unknownItem: .acceptAlreadyDeleted
        case .zoneNotFound: .acceptAndRecreateZone
        case let code where code.isEngineTransient: .deferToEngine
        default: .block
        }
    }
}

extension CKError.Code {
    fileprivate var isEngineTransient: Bool {
        switch self {
        case .notAuthenticated, .accountTemporarilyUnavailable, .networkFailure,
             .networkUnavailable, .requestRateLimited, .serviceUnavailable,
             .zoneBusy, .operationCancelled:
            true
        default:
            false
        }
    }
}
