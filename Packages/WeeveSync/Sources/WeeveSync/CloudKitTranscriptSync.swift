import CloudKit
import Foundation
import WeeveCore

/// Bidirectional CloudKit sync built on `CKSyncEngine`, wrapping any
/// `TranscriptStore`. The same actor runs unchanged in the iOS companion app
/// and the macOS app — both point at the same container and zone.
///
/// Design (see docs/SYNC-DESIGN.md):
/// - Private database, custom zone `WeeveTranscripts`.
/// - `CKSyncEngine` owns scheduling, retries, account changes, and push
///   subscriptions; we only implement the delegate.
/// - Conflicts resolve last-writer-wins via `Transcript.modifiedAt`.
/// - CloudKit system fields (change tags) are cached per record so updates
///   don't fight the server.
public actor CloudKitTranscriptSync {
    private let store: any TranscriptStore
    private let containerIdentifier: String
    private let stateDirectory: URL
    private let zoneID = CKRecordZone.ID(zoneName: "WeeveTranscripts", ownerName: CKCurrentUserDefaultName)
    private let instanceID = String(UUID().uuidString.prefix(8))

    private var engine: CKSyncEngine?
    private var session = CloudSyncSession()
    private var storeObservation: Task<Void, Never>?
    private var periodicFetch: Task<Void, Never>?
    private var activeDelegateEvents = 0
    private var delegateDrainWaiters: [CheckedContinuation<Void, Never>] = []
    private var engineCancellation: (id: UUID, task: Task<Void, Never>)?
    /// Optional UI-facing activity reporting, driven by engine events.
    private let status: SyncStatus?
    /// `modifiedAt` per transcript at the point we last synced it, used to
    /// diff store change notifications into pending uploads — and to avoid
    /// re-uploading changes that just arrived from the server.
    private var lastKnownModifications: [Transcript.ID: Date] = [:]
    /// Archived CloudKit system fields per record, so we send updates with
    /// the server's change tag instead of blind inserts.
    private var systemFieldsCache: [Transcript.ID: Data] = [:]

    public init(
        store: any TranscriptStore,
        containerIdentifier: String,
        stateDirectory: URL,
        status: SyncStatus? = nil
    ) {
        self.store = store
        self.containerIdentifier = containerIdentifier
        self.stateDirectory = stateDirectory
        self.status = status
    }

    // MARK: - Lifecycle

    public func start() async throws {
        guard let generation = session.begin() else { return }

        do {
            await waitForDelegateEventsToFinish()
            await finishPendingEngineCancellation()
            guard isCurrent(generation) else { return }
            try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
            let container = CKContainer(identifier: containerIdentifier)
            let accountRecordName = try await container.userRecordID().recordName
            guard isCurrent(generation) else { return }
            switch try accountBindingStore.decision(for: accountRecordName) {
            case .bindCurrentAccount:
                if try await unboundWorkspaceRequiresConsent() {
                    guard isCurrent(generation) else { return }
                    session.block()
                    await status?.block(.iCloudAccountChanged)
                    Log.sync.warning("[\(self.instanceID, privacy: .public)] Existing local workspace requires iCloud account confirmation")
                    return
                }
                guard isCurrent(generation) else { return }
                try accountBindingStore.bind(to: accountRecordName)
            case .allow:
                break
            case .block:
                session.block()
                await status?.block(.iCloudAccountChanged)
                Log.sync.error("[\(self.instanceID, privacy: .public)] Sync blocked after iCloud account change")
                return
            }

            guard isCurrent(generation) else { return }
            await status?.cloudAccountAvailable()
            await status?.unblock()
            loadSystemFieldsCache()

            let configuration = CKSyncEngine.Configuration(
                database: container.privateCloudDatabase,
                stateSerialization: loadStateSerialization(),
                delegate: self
            )
            let engine = CKSyncEngine(configuration)
            guard isCurrent(generation) else {
                await engine.cancelOperations()
                return
            }
            guard session.markRunning(generation) else {
                await engine.cancelOperations()
                return
            }
            self.engine = engine
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])

            observeStore(generation: generation)
            startPeriodicFetch(generation: generation)
            // First diff runs against an empty baseline, queueing every local
            // transcript. CloudKit resolves already-synced ones via change tags.
            await enqueueLocalChanges(expectedGeneration: generation)
            guard isCurrent(generation), engine === self.engine else { return }
            Log.sync.info("[\(self.instanceID, privacy: .public)] CloudKit sync started for \(self.containerIdentifier)")
        } catch {
            guard isCurrent(generation) else { return }
            session.stop()
            if (error as? CKError)?.code == .notAuthenticated {
                await status?.enterLocalOnlyMode()
            } else {
                await status?.block(.cloudKitUnavailable)
            }
            throw error
        }
    }

    public func stop() async {
        session.stop()
        storeObservation?.cancel()
        storeObservation = nil
        periodicFetch?.cancel()
        periodicFetch = nil
        let engine = self.engine
        self.engine = nil
        if let engine {
            let cancellationID = UUID()
            let task = Task { await engine.cancelOperations() }
            engineCancellation = (cancellationID, task)
            if activeDelegateEvents == 0 {
                await task.value
                if engineCancellation?.id == cancellationID {
                    engineCancellation = nil
                }
            }
        }
    }

    /// Explicitly moves the local workspace to the currently signed-in
    /// iCloud account. The caller must obtain user confirmation first.
    public func rebindToCurrentAccount() async throws {
        await stop()
        guard let generation = session.begin() else { return }
        do {
            await waitForDelegateEventsToFinish()
            await finishPendingEngineCancellation()
            guard isCurrent(generation) else { throw CancellationError() }
            try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
            let container = CKContainer(identifier: containerIdentifier)
            let accountRecordName = try await container.userRecordID().recordName
            guard isCurrent(generation) else { throw CancellationError() }
            try clearCloudSyncState()
            try accountBindingStore.bind(to: accountRecordName)
            session.stop()
            await status?.unblock()
            try await start()
        } catch {
            if isCurrent(generation) {
                session.stop()
            }
            throw error
        }
    }

    /// Bounds worst-case latency when no push arrives: an empty delta fetch
    /// is a tiny request, and push delivery (especially in the development
    /// APNs environment) is best-effort. Runs only while the app is alive;
    /// on iOS the task naturally pauses while suspended.
    private func startPeriodicFetch(generation: UUID) {
        periodicFetch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                await self?.fetchQuietly(expectedGeneration: generation)
            }
        }
    }

    private func fetchQuietly(expectedGeneration: UUID) async {
        guard isCurrent(expectedGeneration) else { return }
        try? await engine?.fetchChanges()
    }

    /// Ask the engine to fetch and send now instead of waiting for its
    /// scheduler — used for pull-to-refresh and foreground catch-up.
    public func syncNow() async throws {
        try await start()
        guard let engine else { return }
        Log.sync.info("Manual sync: fetching and sending now")
        try await engine.fetchChanges()
        try await engine.sendChanges()
        Log.sync.info("Manual sync finished")
    }

    /// Send-only flush, for the narrow background window before suspension.
    public func flushPendingChanges() async throws {
        try await engine?.sendChanges()
    }

    // MARK: - Local change tracking

    private func observeStore(generation: UUID) {
        let stream = store.changeStream()
        storeObservation = Task { [weak self] in
            for await _ in stream {
                await self?.enqueueLocalChanges(expectedGeneration: generation)
            }
        }
    }

    private func enqueueLocalChanges(
        expectedGeneration: UUID? = nil,
        sendEagerly: Bool = true
    ) async {
        guard let engine else { return }
        if let expectedGeneration, !isCurrent(expectedGeneration) { return }
        guard let current = try? await store.allTranscripts() else { return }
        guard engine === self.engine else { return }
        if let expectedGeneration, !isCurrent(expectedGeneration) { return }

        var pending: [CKSyncEngine.PendingRecordZoneChange] = []
        var seen = Set<Transcript.ID>()
        for transcript in current {
            seen.insert(transcript.id)
            if lastKnownModifications[transcript.id] != transcript.modifiedAt {
                pending.append(.saveRecord(recordID(for: transcript.id)))
                lastKnownModifications[transcript.id] = transcript.modifiedAt
            }
        }
        for id in lastKnownModifications.keys where !seen.contains(id) {
            pending.append(.deleteRecord(recordID(for: id)))
            lastKnownModifications[id] = nil
        }

        if !pending.isEmpty {
            engine.state.add(pendingRecordZoneChanges: pending)
            Log.sync.info("Queued \(pending.count) local change(s)\(sendEagerly ? "; sending eagerly" : "")")
            // Send eagerly instead of waiting for the automatic scheduler.
            // Especially on iOS, the deferred discretionary send is the main
            // source of cross-device latency (a recording made just before
            // backgrounding the app can otherwise wait minutes to upload).
            guard sendEagerly else { return }
            do {
                try await engine.sendChanges()
            } catch {
                let code = (error as? CKError)?.code.rawValue ?? -1
                Log.sync.warning("[\(self.instanceID, privacy: .public)] Eager send ended with CKError \(code); recovery evaluated by delegate or engine")
            }
        }
    }

    private func recordID(for id: Transcript.ID) -> CKRecord.ID {
        RecordMapping.recordID(for: id, zoneID: zoneID)
    }

    // MARK: - Applying remote changes

    @discardableResult
    private func applyRemoteRecord(_ record: CKRecord) async -> Bool {
        guard let remote = try? RecordMapping.transcript(from: record) else {
            Log.sync.error("Ignoring malformed record \(record.recordID.recordName)")
            return false
        }

        let local = try? await store.transcript(id: remote.id)
        if TranscriptConflictResolution.decide(
            localModifiedAt: local?.modifiedAt,
            remoteModifiedAt: remote.modifiedAt
        ) == .keepLocal {
            // Local wins: leave the store alone and re-queue an upload.
            cacheSystemFields(of: record, for: remote.id)
            engine?.state.add(pendingRecordZoneChanges: [.saveRecord(record.recordID)])
            return true
        }

        let previousModification = lastKnownModifications[remote.id]
        // Prevent the store broadcast from echoing this remote write. Roll
        // the marker back if durable persistence fails.
        lastKnownModifications[remote.id] = remote.modifiedAt
        do {
            try await store.save(remote)
            cacheSystemFields(of: record, for: remote.id)
            Log.sync.info("Applied remote transcript \(remote.id, privacy: .public) from \(remote.source.rawValue, privacy: .public)")
            return true
        } catch {
            lastKnownModifications[remote.id] = previousModification
            Log.sync.error("Failed to apply remote transcript \(remote.id): \(error)")
            await blockSync(.cloudKitUnavailable)
            return false
        }
    }

    private func applyRemoteDeletion(of recordID: CKRecord.ID) async {
        guard let id = UUID(uuidString: recordID.recordName) else { return }
        do {
            try await store.delete(id: id)
            lastKnownModifications[id] = nil
            systemFieldsCache[id] = nil
            persistSystemFieldsCache()
        } catch {
            Log.sync.error("[\(self.instanceID, privacy: .public)] Failed to apply remote deletion for \(recordID.recordName, privacy: .public)")
            await blockSync(.cloudKitUnavailable)
        }
    }

    // MARK: - System fields cache

    private func cacheSystemFields(of record: CKRecord, for id: Transcript.ID) {
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: archiver)
        archiver.finishEncoding()
        systemFieldsCache[id] = archiver.encodedData
        persistSystemFieldsCache()
    }

    private func baseRecord(for id: Transcript.ID) -> CKRecord {
        if let data = systemFieldsCache[id],
           let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data),
           let record = CKRecord(coder: unarchiver) {
            return record
        }
        return CKRecord(recordType: RecordMapping.recordType, recordID: recordID(for: id))
    }

    private var systemFieldsCacheURL: URL {
        stateDirectory.appendingPathComponent("system-fields.json")
    }

    private var accountBindingStore: CloudAccountBindingStore {
        CloudAccountBindingStore(fileURL: stateDirectory.appendingPathComponent("account-binding.json"))
    }

    private func loadSystemFieldsCache() {
        guard let data = try? Data(contentsOf: systemFieldsCacheURL),
              let cache = try? JSONDecoder().decode([UUID: Data].self, from: data) else { return }
        systemFieldsCache = cache
    }

    private func persistSystemFieldsCache() {
        guard let data = try? JSONEncoder().encode(systemFieldsCache) else { return }
        try? data.write(to: systemFieldsCacheURL, options: .atomic)
    }

    // MARK: - Engine state persistence

    private var stateSerializationURL: URL {
        stateDirectory.appendingPathComponent("sync-engine-state.json")
    }

    private func loadStateSerialization() -> CKSyncEngine.State.Serialization? {
        guard let data = try? Data(contentsOf: stateSerializationURL) else { return nil }
        return try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: data)
    }

    private func persistStateSerialization(_ serialization: CKSyncEngine.State.Serialization) {
        guard let data = try? JSONEncoder().encode(serialization) else { return }
        try? data.write(to: stateSerializationURL, options: .atomic)
    }

    private func clearCloudSyncState() throws {
        systemFieldsCache.removeAll()
        lastKnownModifications.removeAll()
        for url in [systemFieldsCacheURL, stateSerializationURL]
        where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    private func unboundWorkspaceRequiresConsent() async throws -> Bool {
        let transcripts = try await store.allTranscripts()
        let hasLegacyMetadata = FileManager.default.fileExists(atPath: systemFieldsCacheURL.path)
            || FileManager.default.fileExists(atPath: stateSerializationURL.path)
        return CloudAccountConsentPolicy.requiresConsent(
            hasLocalTranscripts: !transcripts.isEmpty,
            hasLegacySyncMetadata: hasLegacyMetadata
        )
    }

    private func isCurrent(_ generation: UUID) -> Bool {
        session.isCurrent(generation)
    }

    private func waitForDelegateEventsToFinish() async {
        guard activeDelegateEvents > 0 else { return }
        await withCheckedContinuation { continuation in
            delegateDrainWaiters.append(continuation)
        }
    }

    private func delegateEventFinished() {
        activeDelegateEvents = max(0, activeDelegateEvents - 1)
        guard activeDelegateEvents == 0 else { return }
        let waiters = delegateDrainWaiters
        delegateDrainWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    private func finishPendingEngineCancellation() async {
        guard let cancellation = engineCancellation else { return }
        await cancellation.task.value
        if engineCancellation?.id == cancellation.id {
            engineCancellation = nil
        }
    }
}

// MARK: - CKSyncEngineDelegate

extension CloudKitTranscriptSync: CKSyncEngineDelegate {
    public func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        guard syncEngine === engine else {
            Log.sync.info("[\(self.instanceID, privacy: .public)] Ignoring stale CloudKit engine event")
            return
        }
        activeDelegateEvents += 1
        defer { delegateEventFinished() }
        switch event {
        case .stateUpdate(let stateUpdate):
            persistStateSerialization(stateUpdate.stateSerialization)

        case .accountChange(let accountChange):
            await handleAccountChange(accountChange.changeType)

        case .fetchedRecordZoneChanges(let changes):
            for modification in changes.modifications {
                await applyRemoteRecord(modification.record)
            }
            for deletion in changes.deletions {
                await applyRemoteDeletion(of: deletion.recordID)
            }

        case .sentRecordZoneChanges(let sent):
            if !sent.failedRecordSaves.isEmpty || !sent.failedRecordDeletes.isEmpty {
                await status?.operationFailed()
            }
            for savedRecord in sent.savedRecords {
                if let id = UUID(uuidString: savedRecord.recordID.recordName) {
                    cacheSystemFields(of: savedRecord, for: id)
                }
            }
            for deletedRecordID in sent.deletedRecordIDs {
                clearCachedSystemFields(for: deletedRecordID)
            }
            for failedSave in sent.failedRecordSaves {
                await handleFailedSave(failedSave, syncEngine: syncEngine)
            }
            for (recordID, error) in sent.failedRecordDeletes {
                await handleFailedDelete(recordID, error: error, syncEngine: syncEngine)
            }

        case .sentDatabaseChanges(let sent):
            if !sent.failedZoneSaves.isEmpty || !sent.failedZoneDeletes.isEmpty {
                await status?.operationFailed()
            }
            for failedSave in sent.failedZoneSaves {
                await handleFailedZoneSave(failedSave)
            }

        case .didFetchRecordZoneChanges(let fetched) where fetched.error != nil:
            await status?.operationFailed()

        case .fetchedDatabaseChanges(let changes):
            for deletion in changes.deletions where deletion.zoneID == zoneID {
                Log.sync.warning("[\(self.instanceID, privacy: .public)] Transcript zone deleted remotely; recreating it")
                await recreateZoneAndRequeueLocalRecords(syncEngine: syncEngine)
            }

        case .willFetchChanges, .willSendChanges:
            await status?.operationStarted()

        case .didFetchChanges, .didSendChanges:
            await status?.operationFinished()

        default:
            break
        }
    }

    public func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext,
        syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard syncEngine === engine else { return nil }
        let scope = context.options.scope
        let pendingChanges = syncEngine.state.pendingRecordZoneChanges.filter { scope.contains($0) }

        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pendingChanges) { recordID in
            guard let id = UUID(uuidString: recordID.recordName),
                  let transcript = try? await self.store.transcript(id: id) else {
                // Transcript vanished locally between queueing and sending.
                syncEngine.state.remove(pendingRecordZoneChanges: [.saveRecord(recordID)])
                return nil
            }
            let record = await self.baseRecord(for: id)
            do {
                try RecordMapping.populate(record, with: transcript)
                return record
            } catch {
                Log.sync.error("Failed to encode transcript \(id) for upload: \(error)")
                await self.recordEncodingFailed(id)
                syncEngine.state.remove(pendingRecordZoneChanges: [.saveRecord(recordID)])
                return nil
            }
        }
    }

    private func handleFailedSave(
        _ failedSave: CKSyncEngine.Event.SentRecordZoneChanges.FailedRecordSave,
        syncEngine: CKSyncEngine
    ) async {
        let recordID = failedSave.record.recordID
        switch CloudSaveFailureRecovery.decide(failedSave.error.code) {
        case .resolveServerConflict:
            // Another device wrote first. Adopt the server's system fields,
            // then re-send; last-writer-wins is decided when the other side
            // fetches (applyRemoteRecord) or here on the next populate.
            guard let serverRecord = failedSave.error.serverRecord,
                  let id = UUID(uuidString: recordID.recordName) else {
                logRecovery(for: recordID, error: failedSave.error, action: "blocked: missing conflict record")
                await blockSync(.cloudKitUnavailable)
                return
            }
            guard await applyRemoteRecord(serverRecord) else { return }
            guard let remote = try? RecordMapping.transcript(from: serverRecord) else {
                logRecovery(for: recordID, error: failedSave.error, action: "blocked: malformed server record")
                await blockSync(.cloudKitUnavailable)
                return
            }
            if let local = try? await store.transcript(id: id),
               local.modifiedAt > remote.modifiedAt {
                syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])
            }
            logRecovery(for: recordID, error: failedSave.error, action: "resolved server conflict")

        case .recreateZoneAndRetry:
            await recreateZoneAndRequeueLocalRecords(syncEngine: syncEngine)
            logRecovery(for: recordID, error: failedSave.error, action: "recreating zone and retrying save")

        case .retryAsInsert:
            // Server never saw this record; drop stale system fields and retry as insert.
            if let id = UUID(uuidString: recordID.recordName) {
                systemFieldsCache[id] = nil
                persistSystemFieldsCache()
            }
            syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])
            logRecovery(for: recordID, error: failedSave.error, action: "retrying as insert")

        case .deferToEngine:
            logRecovery(for: recordID, error: failedSave.error, action: "deferred to CKSyncEngine")

        case .block:
            logRecovery(for: recordID, error: failedSave.error, action: "blocked as unrecoverable")
            await blockSync(.cloudKitUnavailable)
        }
    }

    private func handleFailedDelete(
        _ recordID: CKRecord.ID,
        error: CKError,
        syncEngine: CKSyncEngine
    ) async {
        switch CloudDeleteFailureRecovery.decide(error.code) {
        case .acceptAlreadyDeleted:
            syncEngine.state.remove(pendingRecordZoneChanges: [.deleteRecord(recordID)])
            clearCachedSystemFields(for: recordID)
            logRecovery(for: recordID, error: error, action: "accepted already-deleted record")

        case .acceptAndRecreateZone:
            syncEngine.state.remove(pendingRecordZoneChanges: [.deleteRecord(recordID)])
            clearCachedSystemFields(for: recordID)
            await recreateZoneAndRequeueLocalRecords(syncEngine: syncEngine)
            logRecovery(for: recordID, error: error, action: "accepted deletion and recreating zone")

        case .deferToEngine:
            logRecovery(for: recordID, error: error, action: "deferred to CKSyncEngine")

        case .block:
            logRecovery(for: recordID, error: error, action: "blocked as unrecoverable")
            await blockSync(.cloudKitUnavailable)
        }
    }

    private func handleFailedZoneSave(
        _ failedSave: CKSyncEngine.Event.SentDatabaseChanges.FailedZoneSave
    ) async {
        let error = failedSave.error
        if CloudSaveFailureRecovery.decide(error.code) == .deferToEngine {
            Log.sync.warning("[\(self.instanceID, privacy: .public)] Zone save CKError \(error.code.rawValue); deferred to CKSyncEngine")
            return
        }
        Log.sync.error("[\(self.instanceID, privacy: .public)] Zone save CKError \(error.code.rawValue); sync blocked")
        await blockSync(.cloudKitUnavailable)
    }

    private func handleAccountChange(
        _ changeType: CKSyncEngine.Event.AccountChange.ChangeType
    ) async {
        switch changeType {
        case .signOut:
            Log.sync.info("[\(self.instanceID, privacy: .public)] iCloud signed out; continuing local-only")
            await stop()
            await status?.enterLocalOnlyMode()

        case .signIn(let currentUser):
            await enforceAccountBinding(currentUser.recordName)

        case .switchAccounts(_, let currentUser):
            await enforceAccountBinding(currentUser.recordName)

        @unknown default:
            await blockSync(.cloudKitUnavailable)
            Log.sync.error("[\(self.instanceID, privacy: .public)] Unknown iCloud account transition; sync blocked")
        }
    }

    private func enforceAccountBinding(_ accountRecordName: String) async {
        do {
            switch try accountBindingStore.decision(for: accountRecordName) {
            case .bindCurrentAccount:
                await blockSync(.iCloudAccountChanged)
                Log.sync.error("[\(self.instanceID, privacy: .public)] Missing account binding during live account transition")
            case .allow:
                return
            case .block:
                await blockSync(.iCloudAccountChanged)
                Log.sync.error("[\(self.instanceID, privacy: .public)] Sync blocked after iCloud account change")
            }
        } catch {
            await blockSync(.cloudKitUnavailable)
            Log.sync.error("[\(self.instanceID, privacy: .public)] Account binding metadata could not be read")
        }
    }

    private func blockSync(_ reason: SyncBlockReason) async {
        await stop()
        if reason == .iCloudAccountChanged {
            session.block()
        }
        await status?.block(reason)
    }

    private func recreateZoneAndRequeueLocalRecords(syncEngine: CKSyncEngine) async {
        systemFieldsCache.removeAll()
        persistSystemFieldsCache()
        lastKnownModifications.removeAll()
        syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
        await enqueueLocalChanges(sendEagerly: false)
    }

    private func clearCachedSystemFields(for recordID: CKRecord.ID) {
        guard let id = UUID(uuidString: recordID.recordName) else { return }
        systemFieldsCache[id] = nil
        persistSystemFieldsCache()
    }

    private func recordEncodingFailed(_ id: Transcript.ID) async {
        lastKnownModifications[id] = nil
        await status?.block(.cloudKitUnavailable)
    }

    private func logRecovery(for recordID: CKRecord.ID, error: CKError, action: String) {
        Log.sync.warning("[\(self.instanceID, privacy: .public)] Record \(recordID.recordName, privacy: .public) CKError \(error.code.rawValue): \(action, privacy: .public)")
    }
}
