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
                throw TestError.failed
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

    @Test func cancellationDoesNotPersistOrSurfaceAnError() async throws {
        let summarizer = CancellationSummarizer()
        let transcript = Transcript.fixture()
        let store = InMemoryTranscriptStore(transcripts: [transcript])
        let viewModel = TranscriptDetailViewModel(
            transcriptID: transcript.id,
            store: store,
            summarizer: summarizer)
        await viewModel.load()
        var started = summarizer.started.makeAsyncIterator()
        let operation = Task { await viewModel.summarize() }
        await started.next()

        operation.cancel()
        await operation.value

        #expect(viewModel.errorMessage == nil)
        #expect(viewModel.transcript == transcript)
        #expect(try await store.transcript(id: transcript.id) == transcript)
    }
}

private enum TestError: Error {
    case failed
}

private struct CancellationSummarizer: Summarizer {
    let started: AsyncStream<Void>
    private let startedContinuation: AsyncStream<Void>.Continuation
    private let wait: AsyncStream<Void>
    private let waitContinuation: AsyncStream<Void>.Continuation

    init() {
        (started, startedContinuation) = AsyncStream.makeStream()
        (wait, waitContinuation) = AsyncStream.makeStream()
    }

    func summarize(_ transcript: Transcript) async throws -> TranscriptSummary {
        startedContinuation.yield()
        for await _ in wait {}
        try Task.checkCancellation()
        throw CancellationError()
    }
}
