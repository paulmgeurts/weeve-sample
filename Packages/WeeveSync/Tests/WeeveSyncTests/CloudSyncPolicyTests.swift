import CloudKit
import Foundation
import Testing
@testable import WeeveSync

struct CloudSyncPolicyTests {
    @Test(arguments: [
        (false, false, false),
        (true, false, true),
        (false, true, true),
        (true, true, true)
    ])
    func unboundWorkspaceConsentIsFailClosed(
        hasLocalTranscripts: Bool,
        hasLegacyMetadata: Bool,
        expected: Bool
    ) {
        #expect(CloudAccountConsentPolicy.requiresConsent(
            hasLocalTranscripts: hasLocalTranscripts,
            hasLegacySyncMetadata: hasLegacyMetadata
        ) == expected)
    }

    @Test
    func lifecycleAllowsOnlyOneStartUntilStopped() {
        var lifecycle = CloudSyncLifecycle()

        let firstStart = lifecycle.beginStart()
        let overlappingStart = lifecycle.beginStart()
        #expect(firstStart)
        #expect(!overlappingStart)
        #expect(lifecycle.state == .starting)

        lifecycle.markRunning()
        let runningStart = lifecycle.beginStart()
        #expect(!runningStart)

        lifecycle.stop()
        let restarted = lifecycle.beginStart()
        #expect(restarted)
    }

    @Test
    func stoppedGenerationCannotBecomeTheRunningSession() throws {
        var session = CloudSyncSession()
        let firstID = UUID()
        let secondID = UUID()

        let firstCandidate = session.begin(generation: firstID)
        let first = try #require(firstCandidate)
        session.stop()
        let secondCandidate = session.begin(generation: secondID)
        let second = try #require(secondCandidate)

        #expect(!session.isCurrent(first))
        let staleBecameRunning = session.markRunning(first)
        #expect(!staleBecameRunning)
        #expect(session.isCurrent(second))
        let currentBecameRunning = session.markRunning(second)
        #expect(currentBecameRunning)
        #expect(session.lifecycle.state == .running)
    }

    private func bindingStore() throws -> CloudAccountBindingStore {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CloudAccountBindingStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return CloudAccountBindingStore(fileURL: directory.appendingPathComponent("account-binding.json"))
    }

    @Test
    func firstAccountBindsThenSameAccountIsAllowed() throws {
        let store = try bindingStore()

        #expect(try store.decision(for: "account-a") == .bindCurrentAccount)
        try store.bind(to: "account-a")
        #expect(try store.decision(for: "account-a") == .allow)
    }

    @Test
    func differentAccountIsBlocked() throws {
        let store = try bindingStore()
        try store.bind(to: "account-a")

        #expect(try store.decision(for: "account-b") == .block)
    }

    @Test
    func explicitRebindReplacesTheBoundAccount() throws {
        let store = try bindingStore()
        try store.bind(to: "account-a")

        try store.bind(to: "account-b")

        #expect(try store.decision(for: "account-b") == .allow)
        #expect(try store.decision(for: "account-a") == .block)
    }

    @Test
    func bindingDoesNotPersistTheRawAccountIdentifier() throws {
        let store = try bindingStore()
        try store.bind(to: "private-account-identifier")

        let persisted = try String(contentsOf: store.fileURL, encoding: .utf8)
        #expect(!persisted.contains("private-account-identifier"))
        #expect(persisted.contains("accountDigest"))
    }

    @Test
    func malformedBindingFailsClosed() throws {
        let store = try bindingStore()
        try Data("not-json".utf8).write(to: store.fileURL)

        #expect(throws: (any Error).self) {
            try store.decision(for: "account-a")
        }
    }

    @Test(arguments: [
        (nil, Date(timeIntervalSince1970: 20), TranscriptConflictResolution.acceptRemote),
        (Date(timeIntervalSince1970: 10), Date(timeIntervalSince1970: 20), .acceptRemote),
        (Date(timeIntervalSince1970: 20), Date(timeIntervalSince1970: 20), .acceptRemote),
        (Date(timeIntervalSince1970: 30), Date(timeIntervalSince1970: 20), .keepLocal)
    ])
    func conflictResolutionUsesModifiedAt(
        local: Date?,
        remote: Date,
        expected: TranscriptConflictResolution
    ) {
        #expect(TranscriptConflictResolution.decide(
            localModifiedAt: local,
            remoteModifiedAt: remote
        ) == expected)
    }

    @Test(arguments: [
        (CKError.Code.serverRecordChanged, CloudSaveFailureRecovery.resolveServerConflict),
        (.zoneNotFound, .recreateZoneAndRetry),
        (.unknownItem, .retryAsInsert),
        (.networkFailure, .deferToEngine),
        (.permissionFailure, .block)
    ])
    func saveFailureRecoveryIsDeterministic(
        code: CKError.Code,
        expected: CloudSaveFailureRecovery
    ) {
        #expect(CloudSaveFailureRecovery.decide(code) == expected)
    }

    @Test(arguments: [
        (CKError.Code.unknownItem, CloudDeleteFailureRecovery.acceptAlreadyDeleted),
        (.zoneNotFound, .acceptAndRecreateZone),
        (.requestRateLimited, .deferToEngine),
        (.permissionFailure, .block)
    ])
    func deleteFailureRecoveryIsDeterministic(
        code: CKError.Code,
        expected: CloudDeleteFailureRecovery
    ) {
        #expect(CloudDeleteFailureRecovery.decide(code) == expected)
    }
}
