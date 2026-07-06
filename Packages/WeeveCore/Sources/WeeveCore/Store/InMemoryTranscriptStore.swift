import Foundation

/// Non-persisting store for tests and SwiftUI previews. Behaviorally
/// identical to the production stores, so view models can be tested
/// against it without mocking.
public actor InMemoryTranscriptStore: TranscriptStore {
    private var storage: [Transcript.ID: Transcript]
    private let broadcaster = ChangeBroadcaster()

    public init(transcripts: [Transcript] = []) {
        storage = Dictionary(uniqueKeysWithValues: transcripts.map { ($0.id, $0) })
    }

    public func allTranscripts() throws -> [Transcript] {
        storage.values.sorted { $0.createdAt > $1.createdAt }
    }

    public func transcript(id: Transcript.ID) throws -> Transcript? {
        storage[id]
    }

    public func save(_ transcript: Transcript) throws {
        storage[transcript.id] = transcript
        broadcaster.broadcast()
    }

    public func delete(id: Transcript.ID) throws {
        storage[id] = nil
        broadcaster.broadcast()
    }

    public nonisolated func changeStream() -> AsyncStream<Void> {
        broadcaster.makeStream()
    }
}
