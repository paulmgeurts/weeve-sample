import Foundation

/// Abstraction over transcript persistence. Features depend on this protocol
/// only — the app decides at composition time whether that's the file-backed
/// store, an in-memory store for previews/tests, or a store wrapped by sync.
public protocol TranscriptStore: Sendable {
    func allTranscripts() async throws -> [Transcript]
    func transcript(id: Transcript.ID) async throws -> Transcript?
    func save(_ transcript: Transcript) async throws
    func delete(id: Transcript.ID) async throws

    /// Emits whenever the store's contents change (local edits and remote
    /// sync alike). Consumers re-fetch rather than diffing payloads.
    func changeStream() -> AsyncStream<Void>
}
