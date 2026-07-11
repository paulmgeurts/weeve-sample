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

    /// Constructed once, before any async work, so every lifecycle entry
    /// point reaches the same actor even when MainActor calls interleave.
    private let sync: CloudKitTranscriptSync?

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
            summarizer = KMPAnthropicSummarizer(apiKey: apiKey)
        } else {
            summarizer = MockSummarizer()
        }

        sync = Self.makeSync(store: store, status: syncStatus)

        // Start sync independent of scene lifecycle: an app launched in the
        // background (device locked, push wake) must still sync.
        Task { await startSyncIfAvailable() }
    }

    /// Sync is additive: the app is fully functional offline; CloudKit layers
    /// on top when an iCloud account is present.
    func startSyncIfAvailable() async {
        do {
            try await sync?.start()
        } catch {
            Log.sync.error("CloudKit sync unavailable: \(error)")
        }
    }

    /// Manual fetch+send, wired to pull-to-refresh and foreground catch-up.
    /// Pushes are best-effort, so users need a deterministic way to pull
    /// the latest changes.
    func syncNow() async {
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

    func useCurrentICloudAccount() async {
        do {
            try await sync?.rebindToCurrentAccount()
        } catch {
            Log.sync.error("Could not rebind CloudKit sync: \(error)")
            syncStatus.block(.cloudKitUnavailable)
        }
    }

    private static func makeSync(
        store: any TranscriptStore,
        status: SyncStatus
    ) -> CloudKitTranscriptSync? {
        do {
            let stateDirectory = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            ).appendingPathComponent("Weeve/SyncState", isDirectory: true)
            return CloudKitTranscriptSync(
                store: store,
                containerIdentifier: cloudKitContainerIdentifier,
                stateDirectory: stateDirectory,
                status: status
            )
        } catch {
            Log.sync.error("CloudKit state directory unavailable: \(error)")
            status.block(.cloudKitUnavailable)
            return nil
        }
    }
}
