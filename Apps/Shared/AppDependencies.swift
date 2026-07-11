import CloudKit
import Foundation
import Observation
import WeeveAI
import WeeveCore
import WeeveKMPBridge
import WeeveSync

/// Composition root: the only place where concrete implementations are
/// chosen. Everything below the app target depends on protocols.
@MainActor
@Observable
final class AppDependencies {
    /// Must match the container in Weeve.entitlements (project.yml) and the
    /// one the macOS app uses — shared container is what makes sync work.
    static let cloudKitContainerIdentifier = "iCloud.app.weeve.companion"

    let store: any TranscriptStore
    let transcriber: any LiveTranscriber
    let summarizer: any Summarizer
    /// Live sync activity for the UI; the sync engine drives it.
    let syncStatus = SyncStatus()

    private var sync: CloudKitTranscriptSync?

    init() {
        do {
            store = try FileTranscriptStore.makeDefault()
        } catch {
            Log.store.error("Falling back to in-memory store: \(error)")
            store = InMemoryTranscriptStore()
        }

        #if targetEnvironment(simulator)
        // The simulator has no speech input; the mock scripts a transcription.
        transcriber = MockLiveTranscriber()
        #else
        if #available(iOS 26.0, macOS 26.0, *) {
            // Preferred: works without Siri/Dictation enabled and yields
            // sentence-level segments (see SpeechAnalyzerLiveTranscriber).
            transcriber = SpeechAnalyzerLiveTranscriber()
        } else {
            transcriber = SpeechLiveTranscriber()
        }
        #endif

        // Development key via scheme environment variable; production should
        // load from Keychain (see docs/ARCHITECTURE.md).
        if let apiKey = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"], !apiKey.isEmpty {
            if ProcessInfo.processInfo.environment["WEEVE_USE_LEGACY_SUMMARIZER"] == "1" {
                summarizer = AnthropicSummarizer(apiKey: apiKey)
            } else {
                summarizer = KMPAnthropicSummarizer(apiKey: apiKey)
            }
        } else {
            summarizer = MockSummarizer()
        }

        // Start sync independent of scene lifecycle: an app launched in the
        // background (device locked, push wake) must still sync.
        Task { await startSyncIfAvailable() }
    }

    /// Sync is additive: the app is fully functional offline; CloudKit layers
    /// on top when an iCloud account is present.
    func startSyncIfAvailable() async {
        guard sync == nil else { return }
        do {
            let container = CKContainer(identifier: Self.cloudKitContainerIdentifier)
            guard try await container.accountStatus() == .available else {
                Log.sync.info("No iCloud account; running local-only")
                return
            }
            let stateDirectory = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            ).appendingPathComponent("Weeve/SyncState", isDirectory: true)

            let sync = CloudKitTranscriptSync(
                store: store,
                containerIdentifier: Self.cloudKitContainerIdentifier,
                stateDirectory: stateDirectory,
                status: syncStatus
            )
            try await sync.start()
            self.sync = sync
        } catch {
            Log.sync.error("CloudKit sync unavailable: \(error)")
        }
    }

    /// Manual fetch+send, wired to pull-to-refresh and foreground catch-up.
    /// Pushes are best-effort, so users need a deterministic way to pull
    /// the latest changes.
    func syncNow() async {
        // Self-healing: if sync could not start earlier (e.g. no iCloud
        // account at launch), retry before syncing.
        if sync == nil {
            await startSyncIfAvailable()
        }
        do {
            try await sync?.syncNow()
        } catch {
            Log.sync.error("Manual sync failed: \(error)")
        }
    }

    /// Send-only flush for the short background window before suspension.
    func flushPendingChanges() async {
        do {
            try await sync?.flushPendingChanges()
        } catch {
            Log.sync.error("Background flush failed: \(error)")
        }
    }
}
