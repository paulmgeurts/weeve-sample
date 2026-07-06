import Foundation
import Observation
import WeeveCore

@MainActor
@Observable
public final class TranscriptListViewModel {
    public private(set) var transcripts: [Transcript] = []
    public private(set) var errorMessage: String?

    private let store: any TranscriptStore

    public init(store: any TranscriptStore) {
        self.store = store
    }

    /// Loads once and then reloads on every store change — local saves and
    /// CloudKit sync arrive through the same stream. Runs until the calling
    /// task is cancelled; call it from SwiftUI's `.task` so the observation
    /// lives exactly as long as the view.
    public func startObserving() async {
        await reload()
        for await _ in store.changeStream() {
            await reload()
        }
    }

    public func reload() async {
        do {
            transcripts = try await store.allTranscripts()
            errorMessage = nil
        } catch {
            Log.store.error("Failed to load transcripts: \(error)")
            errorMessage = "Could not load transcripts."
        }
    }

    public func delete(_ id: Transcript.ID) async {
        do {
            try await store.delete(id: id)
        } catch {
            Log.store.error("Failed to delete transcript \(id): \(error)")
            errorMessage = "Could not delete the transcript."
        }
    }
}
