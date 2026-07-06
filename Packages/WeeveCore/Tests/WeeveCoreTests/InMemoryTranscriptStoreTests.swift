import Foundation
import Testing
@testable import WeeveCore

struct InMemoryTranscriptStoreTests {
    @Test func savedTranscriptCanBeFetched() async throws {
        let store = InMemoryTranscriptStore()
        let transcript = Transcript.fixture()

        try await store.save(transcript)

        #expect(try await store.transcript(id: transcript.id) == transcript)
        #expect(try await store.allTranscripts() == [transcript])
    }

    @Test func transcriptsAreSortedNewestFirst() async throws {
        let older = Transcript.fixture(createdAt: Date(timeIntervalSince1970: 100))
        let newer = Transcript.fixture(createdAt: Date(timeIntervalSince1970: 200))
        let store = InMemoryTranscriptStore(transcripts: [older, newer])

        #expect(try await store.allTranscripts() == [newer, older])
    }

    @Test func deleteRemovesTranscript() async throws {
        let transcript = Transcript.fixture()
        let store = InMemoryTranscriptStore(transcripts: [transcript])

        try await store.delete(id: transcript.id)

        #expect(try await store.allTranscripts().isEmpty)
    }

    @Test(.timeLimit(.minutes(1)))
    func changeStreamYieldsOnSave() async throws {
        let store = InMemoryTranscriptStore()
        var iterator = store.changeStream().makeAsyncIterator()

        try await store.save(.fixture())

        // AsyncStream buffers, so the yield above is waiting even though we
        // subscribe-then-save sequentially.
        #expect(await iterator.next() != nil)
    }
}
