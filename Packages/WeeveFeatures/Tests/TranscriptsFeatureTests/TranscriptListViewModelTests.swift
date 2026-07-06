import Foundation
import Testing
import WeeveAI
import WeeveCore
@testable import TranscriptsFeature

@MainActor
struct TranscriptListViewModelTests {
    @Test func reloadLoadsTranscriptsNewestFirst() async throws {
        let older = Transcript.fixture(createdAt: Date(timeIntervalSince1970: 100))
        let newer = Transcript.fixture(createdAt: Date(timeIntervalSince1970: 200))
        let viewModel = TranscriptListViewModel(store: InMemoryTranscriptStore(transcripts: [older, newer]))

        await viewModel.reload()

        #expect(viewModel.transcripts == [newer, older])
    }

    @Test func deleteRemovesTranscript() async throws {
        let transcript = Transcript.fixture()
        let store = InMemoryTranscriptStore(transcripts: [transcript])
        let viewModel = TranscriptListViewModel(store: store)

        await viewModel.reload()
        await viewModel.delete(transcript.id)
        await viewModel.reload()

        #expect(viewModel.transcripts.isEmpty)
        #expect(try await store.allTranscripts().isEmpty)
    }

    @Test func routerPushesAndPopsRoutes() {
        let router = TranscriptsRouter()
        let id = UUID()

        router.showDetail(for: id)
        #expect(router.path == [.detail(id)])

        router.popToRoot()
        #expect(router.path.isEmpty)
    }
}
