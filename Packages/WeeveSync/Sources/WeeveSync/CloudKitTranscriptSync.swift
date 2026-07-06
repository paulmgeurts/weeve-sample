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

    private var engine: CKSyncEngine?
    private var storeObservation: Task<Void, Never>?
    private var periodicFetch: Task<Void, Never>?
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
        guard engine == nil else { return }
        try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
        loadSystemFieldsCache()

        let container = CKContainer(identifier: containerIdentifier)
        let configuration = CKSyncEngine.Configuration(
            database: container.privateCloudDatabase,
            stateSerialization: loadStateSerialization(),
            delegate: self
        )
        let engine = CKSyncEngine(configuration)
        self.engine = engine
        engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])

        observeStore()
        startPeriodicFetch()
        // First diff runs against an empty baseline, queueing every local
        // transcript. CloudKit resolves already-synced ones via change tags.
        await enqueueLocalChanges()
        Log.sync.info("CloudKit sync started for container \(self.containerIdentifier)")
    }

    public func stop() {
        storeObservation?.cancel()
        storeObservation = nil
        periodicFetch?.cancel()
        periodicFetch = nil
        engine = nil
    }

    /// Bounds worst-case latency when no push arrives: an empty delta fetch
    /// is a tiny request, and push delivery (especially in the development
    /// APNs environment) is best-effort. Runs only while the app is alive;
    /// on iOS the task naturally pauses while suspended.
    private func startPeriodicFetch() {
        periodicFetch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                await self?.fetchQuietly()
            }
        }
    }

    private func fetchQuietly() async {
        try? await engine?.fetchChanges()
    }

    /// Ask the engine to fetch and send now instead of waiting for its
    /// scheduler — used for pull-to-refresh and foreground catch-up.
    public func syncNow() async throws {
        Log.sync.info("Manual sync: fetching and sending now")
        try await engine?.fetchChanges()
        try await engine?.sendChanges()
        Log.sync.info("Manual sync finished")
    }

    /// Send-only flush, for the narrow background window before suspension.
    public func flushPendingChanges() async throws {
        try await engine?.sendChanges()
    }

    // MARK: - Local change tracking

    private func observeStore() {
        let stream = store.changeStream()
        storeObservation = Task { [weak self] in
            for await _ in stream {
                await self?.enqueueLocalChanges()
            }
        }
    }

    private func enqueueLocalChanges() async {
        guard let engine else { return }
        guard let current = try? await store.allTranscripts() else { return }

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
            Log.sync.info("Queued \(pending.count) local change(s); sending eagerly")
            // Send eagerly instead of waiting for the automatic scheduler.
            // Especially on iOS, the deferred discretionary send is the main
            // source of cross-device latency (a recording made just before
            // backgrounding the app can otherwise wait minutes to upload).
            do {
                try await engine.sendChanges()
            } catch {
                Log.sync.error("Eager send failed; engine will retry on its own schedule: \(error)")
            }
        }
    }

    private func recordID(for id: Transcript.ID) -> CKRecord.ID {
        RecordMapping.recordID(for: id, zoneID: zoneID)
    }

    // MARK: - Applying remote changes

    private func applyRemoteRecord(_ record: CKRecord) async {
        guard let remote = try? RecordMapping.transcript(from: record) else {
            Log.sync.error("Ignoring malformed record \(record.recordID.recordName)")
            return
        }

        cacheSystemFields(of: record, for: remote.id)

        let local = try? await store.transcript(id: remote.id)
        if let local, local.modifiedAt > remote.modifiedAt {
            // Local wins: leave the store alone and re-queue an upload.
            engine?.state.add(pendingRecordZoneChanges: [.saveRecord(record.recordID)])
            return
        }

        // Pre-record the remote timestamp so the resulting store change
        // notification doesn't diff into a redundant upload.
        lastKnownModifications[remote.id] = remote.modifiedAt
        do {
            try await store.save(remote)
            Log.sync.info("Applied remote transcript \(remote.id, privacy: .public) from \(remote.source.rawValue, privacy: .public)")
        } catch {
            Log.sync.error("Failed to apply remote transcript \(remote.id): \(error)")
        }
    }

    private func applyRemoteDeletion(of recordID: CKRecord.ID) async {
        guard let id = UUID(uuidString: recordID.recordName) else { return }
        lastKnownModifications[id] = nil
        systemFieldsCache[id] = nil
        persistSystemFieldsCache()
        try? await store.delete(id: id)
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
}

// MARK: - CKSyncEngineDelegate

extension CloudKitTranscriptSync: CKSyncEngineDelegate {
    public func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        switch event {
        case .stateUpdate(let stateUpdate):
            persistStateSerialization(stateUpdate.stateSerialization)

        case .accountChange(let accountChange):
            Log.sync.info("iCloud account change: \(String(describing: accountChange.changeType))")

        case .fetchedRecordZoneChanges(let changes):
            for modification in changes.modifications {
                await applyRemoteRecord(modification.record)
            }
            for deletion in changes.deletions {
                await applyRemoteDeletion(of: deletion.recordID)
            }

        case .sentRecordZoneChanges(let sent):
            for savedRecord in sent.savedRecords {
                if let id = UUID(uuidString: savedRecord.recordID.recordName) {
                    cacheSystemFields(of: savedRecord, for: id)
                }
            }
            for failedSave in sent.failedRecordSaves {
                await handleFailedSave(failedSave, syncEngine: syncEngine)
            }

        case .fetchedDatabaseChanges(let changes):
            for deletion in changes.deletions where deletion.zoneID == zoneID {
                Log.sync.warning("Transcript zone was deleted remotely; local data kept, sync will recreate the zone")
                syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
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
        switch failedSave.error.code {
        case .serverRecordChanged:
            // Another device wrote first. Adopt the server's system fields,
            // then re-send; last-writer-wins is decided when the other side
            // fetches (applyRemoteRecord) or here on the next populate.
            guard let serverRecord = failedSave.error.serverRecord,
                  let id = UUID(uuidString: recordID.recordName) else { return }
            await applyRemoteRecord(serverRecord)
            if let local = try? await store.transcript(id: id),
               let remote = try? RecordMapping.transcript(from: serverRecord),
               local.modifiedAt > remote.modifiedAt {
                syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])
            }

        case .zoneNotFound:
            syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
            syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])

        case .unknownItem:
            // Server never saw this record; drop stale system fields and retry as insert.
            if let id = UUID(uuidString: recordID.recordName) {
                systemFieldsCache[id] = nil
                persistSystemFieldsCache()
            }
            syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])

        default:
            Log.sync.error("Unhandled record save failure for \(recordID.recordName): \(failedSave.error)")
        }
    }
}
