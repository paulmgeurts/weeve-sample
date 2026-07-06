import Foundation
import Testing
import WeeveCore
@testable import WeeveSync

struct FileTranscriptStoreTests {
    private func makeStore() throws -> FileTranscriptStore {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FileTranscriptStoreTests-\(UUID().uuidString)", isDirectory: true)
        return try FileTranscriptStore(directory: directory)
    }

    @Test func savedTranscriptSurvivesRoundTrip() async throws {
        let store = try makeStore()
        let transcript = Transcript.fixture()

        try await store.save(transcript)

        #expect(try await store.transcript(id: transcript.id) == transcript)
    }

    @Test func allTranscriptsSortedNewestFirst() async throws {
        let store = try makeStore()
        let older = Transcript.fixture(createdAt: Date(timeIntervalSince1970: 100))
        let newer = Transcript.fixture(createdAt: Date(timeIntervalSince1970: 200))

        try await store.save(older)
        try await store.save(newer)

        #expect(try await store.allTranscripts() == [newer, older])
    }

    @Test func deleteRemovesFile() async throws {
        let store = try makeStore()
        let transcript = Transcript.fixture()

        try await store.save(transcript)
        try await store.delete(id: transcript.id)

        #expect(try await store.transcript(id: transcript.id) == nil)
        #expect(try await store.allTranscripts().isEmpty)
    }

    @Test func deleteOfUnknownIDIsANoOp() async throws {
        let store = try makeStore()

        try await store.delete(id: UUID())

        #expect(try await store.allTranscripts().isEmpty)
    }

    @Test(.timeLimit(.minutes(1)))
    func changeStreamYieldsOnSave() async throws {
        let store = try makeStore()
        var iterator = store.changeStream().makeAsyncIterator()

        try await store.save(.fixture())

        #expect(await iterator.next() != nil)
    }
}
