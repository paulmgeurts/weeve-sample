import Foundation
import WeeveCore

/// Production store: one JSON file per transcript. Deliberately boring —
/// transcripts are small, the sync engine is the interesting part, and a
/// file-per-record layout keeps sync-driven writes conflict-free on disk.
public actor FileTranscriptStore: TranscriptStore {
    private let directory: URL
    private let broadcaster = ChangeBroadcaster()
    private let encoder: JSONEncoder
    private let decoder = JSONDecoder()

    public init(directory: URL) throws {
        self.directory = directory
        encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Store rooted in Application Support, shared by the whole app.
    public static func makeDefault() throws -> FileTranscriptStore {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return try FileTranscriptStore(directory: base.appendingPathComponent("Weeve/Transcripts", isDirectory: true))
    }

    public func allTranscripts() throws -> [Transcript] {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        return try files
            .map { try decoder.decode(Transcript.self, from: Data(contentsOf: $0)) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    public func transcript(id: Transcript.ID) throws -> Transcript? {
        let url = fileURL(for: id)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try decoder.decode(Transcript.self, from: Data(contentsOf: url))
    }

    public func save(_ transcript: Transcript) throws {
        let data = try encoder.encode(transcript)
        try data.write(to: fileURL(for: transcript.id), options: .atomic)
        broadcaster.broadcast()
    }

    public func delete(id: Transcript.ID) throws {
        let url = fileURL(for: id)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
        broadcaster.broadcast()
    }

    public nonisolated func changeStream() -> AsyncStream<Void> {
        broadcaster.makeStream()
    }

    private func fileURL(for id: Transcript.ID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).json")
    }
}
