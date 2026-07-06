import Foundation
import Testing
import WeeveAI
import WeeveCore
@testable import TranscriptsFeature

@MainActor
struct TranscriptDetailViewModelTests {
    @Test func loadFetchesTranscript() async throws {
        let transcript = Transcript.fixture()
        let viewModel = TranscriptDetailViewModel(
            transcriptID: transcript.id,
            store: InMemoryTranscriptStore(transcripts: [transcript]),
            summarizer: MockSummarizer()
        )

        await viewModel.load()

        #expect(viewModel.transcript == transcript)
    }

    @Test func summarizePersistsSummaryAndBumpsModifiedAt() async throws {
        let transcript = Transcript.fixture()
        let store = InMemoryTranscriptStore(transcripts: [transcript])
        let viewModel = TranscriptDetailViewModel(
            transcriptID: transcript.id,
            store: store,
            summarizer: MockSummarizer()
        )

        await viewModel.load()
        await viewModel.summarize()

        let saved = try await store.transcript(id: transcript.id)
        #expect(saved?.summary != nil)
        #expect(viewModel.transcript?.summary == saved?.summary)
        // modifiedAt must move forward so the summary wins last-writer-wins
        // conflict resolution and syncs to other devices.
        #expect(saved!.modifiedAt > transcript.modifiedAt)
    }

    @Test func failingSummarizerSurfacesErrorAndKeepsTranscript() async throws {
        struct FailingSummarizer: Summarizer {
            func summarize(_ transcript: Transcript) async throws -> TranscriptSummary {
                throw SummarizationError.requestFailed(statusCode: 500)
            }
        }

        let transcript = Transcript.fixture()
        let store = InMemoryTranscriptStore(transcripts: [transcript])
        let viewModel = TranscriptDetailViewModel(
            transcriptID: transcript.id,
            store: store,
            summarizer: FailingSummarizer()
        )

        await viewModel.load()
        await viewModel.summarize()

        #expect(viewModel.errorMessage != nil)
        #expect(try await store.transcript(id: transcript.id) == transcript)
    }
}
