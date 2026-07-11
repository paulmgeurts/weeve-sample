import Foundation
import WeeveAI
import WeeveCore
import WeeveShared

public struct SharedSummarizationError: Error, Equatable, Sendable {
    public let code: String
    public let message: String
    public let retryable: Bool

    public init(code: String, message: String, retryable: Bool) {
        self.code = code
        self.message = message
        self.retryable = retryable
    }
}

public actor KMPAnthropicSummarizer: Summarizer {
    private let handle: String
    private let apiKey: String
    private let model: String
    private let endpoint: String
    private let apiVersion: String
    private let maxTokens: Int32
    private var isClosed = false

    public init(
        apiKey: String,
        model: String = "claude-sonnet-5",
        endpoint: String = "https://api.anthropic.com/v1/messages",
        apiVersion: String = "2023-06-01",
        maxTokens: Int32 = 1_024
    ) {
        handle = UUID().uuidString
        self.apiKey = apiKey
        self.model = model
        self.endpoint = endpoint
        self.apiVersion = apiVersion
        self.maxTokens = maxTokens
    }

    public func summarize(_ transcript: Transcript) async throws -> TranscriptSummary {
        try await summarizeMutation(transcript).summary
    }

    public func summarizeMutation(_ transcript: Transcript) async throws -> TranscriptSummaryUpdate {
        guard !isClosed else {
            throw SharedSummarizationError(
                code: "client_closed",
                message: "The summary client is closed.",
                retryable: false)
        }

        let configuration = SummaryConfigurationDTO(
            apiKey: apiKey,
            model: model,
            endpoint: endpoint,
            apiVersion: apiVersion,
            maxTokens: maxTokens)
        let request = SummaryRequestDTO(
            source: transcript.source.displayName,
            durationSeconds: transcript.duration,
            transcript: transcript.fullText,
            previousModifiedAtEpochMilliseconds: try epochMilliseconds(transcript.modifiedAt))
        let outcome = try await summarizeTranscript(
            handle: handle,
            configuration: configuration,
            request: request)
        try Task.checkCancellation()

        if let mutation = outcome.mutation {
            return mapMutation(mutation)
        }
        if let error = outcome.error {
            throw SharedSummarizationError(
                code: error.code,
                message: error.message,
                retryable: error.retryable)
        }
        throw SharedSummarizationError(
            code: "invalid_outcome",
            message: "The shared summary returned no result.",
            retryable: false)
    }

    public func close() async {
        guard !isClosed else { return }
        isClosed = true
        do {
            try await closeSummaryClient(handle: handle)
        } catch {
            // Kotlin cleanup is non-cancellable and idempotent. There is no
            // recovery action for an app-lifetime client at this boundary.
        }
    }
}

func epochMilliseconds(_ date: Date) throws -> Int64 {
    let value = date.timeIntervalSince1970 * 1_000
    guard value.isFinite,
          value >= Double(Int64.min),
          value <= Double(Int64.max)
    else {
        throw SharedSummarizationError(
            code: "invalid_timestamp",
            message: "The transcript timestamp is invalid.",
            retryable: false)
    }
    return Int64(value.rounded(.down))
}

private func mapMutation(_ mutation: SummaryMutationDTO) -> TranscriptSummaryUpdate {
    let summary = mutation.summary
    return TranscriptSummaryUpdate(
        summary: TranscriptSummary(
            overview: summary.overview,
            actionItems: summary.actionItems,
            generatedAt: date(epochMilliseconds: summary.generatedAtEpochMilliseconds)),
        modifiedAt: date(epochMilliseconds: mutation.modifiedAtEpochMilliseconds))
}

private func date(epochMilliseconds: Int64) -> Date {
    Date(timeIntervalSince1970: Double(epochMilliseconds) / 1_000)
}
