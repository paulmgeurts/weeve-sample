import Foundation
import WeeveCore

/// Provider-agnostic summarization. Features depend on this protocol; the
/// composition root decides whether it's Anthropic, a local model, or a mock.
public protocol Summarizer: Sendable {
    func summarize(_ transcript: Transcript) async throws -> TranscriptSummary
    func summarizeMutation(_ transcript: Transcript) async throws -> TranscriptSummaryUpdate
}

public extension Summarizer {
    func summarizeMutation(_ transcript: Transcript) async throws -> TranscriptSummaryUpdate {
        let summary = try await summarize(transcript)
        let previousMilliseconds = Int64((transcript.modifiedAt.timeIntervalSince1970 * 1_000).rounded(.down))
        let nowMilliseconds = Int64((Date.now.timeIntervalSince1970 * 1_000).rounded(.down))
        let modifiedMilliseconds = max(nowMilliseconds, previousMilliseconds + 1)
        return TranscriptSummaryUpdate(
            summary: summary,
            modifiedAt: Date(timeIntervalSince1970: Double(modifiedMilliseconds) / 1_000))
    }
}

/// Deterministic summarizer for previews, tests, and running the app
/// without an API key.
public struct MockSummarizer: Summarizer {
    public init() {}

    public func summarize(_ transcript: Transcript) async throws -> TranscriptSummary {
        try await Task.sleep(for: .milliseconds(300))
        return TranscriptSummary(
            overview: "Mock summary of “\(transcript.title)” (\(transcript.segments.count) segments).",
            actionItems: ["Replace MockSummarizer with a real provider in AppDependencies"]
        )
    }
}
