import Foundation
import WeeveCore

/// Provider-agnostic summarization. Features depend on this protocol; the
/// composition root decides whether it's Anthropic, a local model, or a mock.
public protocol Summarizer: Sendable {
    func summarize(_ transcript: Transcript) async throws -> TranscriptSummary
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
