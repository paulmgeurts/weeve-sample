import Foundation

/// AI-generated summary of a transcript. Stored on the model (not recomputed)
/// so it syncs across devices and is generated only once.
public struct TranscriptSummary: Codable, Hashable, Sendable {
    public var overview: String
    public var actionItems: [String]
    public var generatedAt: Date

    public init(overview: String, actionItems: [String] = [], generatedAt: Date = .now) {
        self.overview = overview
        self.actionItems = actionItems
        self.generatedAt = generatedAt
    }
}
