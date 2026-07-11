import Foundation
import Observation
import WeeveAI
import WeeveCore

@MainActor
@Observable
public final class TranscriptDetailViewModel {
    public private(set) var transcript: Transcript?
    public private(set) var isSummarizing = false
    public private(set) var errorMessage: String?

    private let transcriptID: Transcript.ID
    private let store: any TranscriptStore
    private let summarizer: any Summarizer

    public init(transcriptID: Transcript.ID, store: any TranscriptStore, summarizer: any Summarizer) {
        self.transcriptID = transcriptID
        self.store = store
        self.summarizer = summarizer
    }

    public func load() async {
        do {
            transcript = try await store.transcript(id: transcriptID)
        } catch {
            Log.store.error("Failed to load transcript \(self.transcriptID): \(error)")
            errorMessage = "Could not load the transcript."
        }
    }

    /// Generates a summary and persists it on the transcript, so it syncs to
    /// the other devices instead of being recomputed there.
    public func summarize() async {
        guard var current = transcript, !isSummarizing else { return }
        isSummarizing = true
        defer { isSummarizing = false }

        do {
            let update = try await summarizer.summarizeMutation(current)
            try Task.checkCancellation()
            current = update.applying(to: current)
            try await store.save(current)
            try Task.checkCancellation()
            transcript = current
            errorMessage = nil
        } catch is CancellationError {
            errorMessage = nil
        } catch {
            Log.ai.error("Summarization failed: \(error)")
            errorMessage = "Could not generate a summary. Try again."
        }
    }
}
