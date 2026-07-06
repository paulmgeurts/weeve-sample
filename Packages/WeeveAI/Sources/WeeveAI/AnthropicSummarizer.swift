import Foundation
import WeeveCore

/// Summarizer backed by the Anthropic Messages API.
///
/// The API key comes from the composition root (environment variable during
/// development, Keychain in production) — never hardcode or persist it in
/// UserDefaults.
public struct AnthropicSummarizer: Summarizer {
    public var model: String
    private let apiKey: String
    private let session: URLSession

    public init(apiKey: String, model: String = "claude-sonnet-5", session: URLSession = .shared) {
        self.apiKey = apiKey
        self.model = model
        self.session = session
    }

    public func summarize(_ transcript: Transcript) async throws -> TranscriptSummary {
        let prompt = try PromptTemplate(resource: "summarize-transcript").render([
            "source": transcript.source.displayName,
            "duration": Duration.seconds(transcript.duration).formatted(),
            "transcript": transcript.fullText
        ])

        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONEncoder().encode(MessagesRequest(
            model: model,
            maxTokens: 1024,
            messages: [.init(role: "user", content: prompt)]
        ))

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
            let body = String(decoding: data, as: UTF8.self)
            Log.ai.error("Anthropic API request failed: \(body)")
            throw SummarizationError.requestFailed(statusCode: (response as? HTTPURLResponse)?.statusCode ?? -1)
        }

        let decoded = try JSONDecoder().decode(MessagesResponse.self, from: data)
        return try Self.parseSummary(from: decoded.text)
    }

    /// Parses the model's JSON reply. Tolerates markdown fences in case the
    /// model ignores the "no fences" instruction.
    static func parseSummary(from text: String) throws -> TranscriptSummary {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            cleaned = cleaned
                .replacingOccurrences(of: #"^```[a-z]*\n?"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\n?```$"#, with: "", options: .regularExpression)
        }
        guard let data = cleaned.data(using: .utf8) else {
            throw SummarizationError.malformedModelOutput(text)
        }
        do {
            let payload = try JSONDecoder().decode(SummaryPayload.self, from: data)
            return TranscriptSummary(overview: payload.overview, actionItems: payload.actionItems)
        } catch {
            throw SummarizationError.malformedModelOutput(text)
        }
    }
}

public enum SummarizationError: Error {
    case requestFailed(statusCode: Int)
    case malformedModelOutput(String)
}

// MARK: - Wire types

struct MessagesRequest: Encodable {
    struct Message: Encodable {
        let role: String
        let content: String
    }

    let model: String
    let maxTokens: Int
    let messages: [Message]

    enum CodingKeys: String, CodingKey {
        case model
        case maxTokens = "max_tokens"
        case messages
    }
}

struct MessagesResponse: Decodable {
    struct ContentBlock: Decodable {
        let type: String
        let text: String?
    }

    let content: [ContentBlock]

    var text: String {
        content.compactMap(\.text).joined()
    }
}

struct SummaryPayload: Decodable {
    let overview: String
    let actionItems: [String]

    enum CodingKeys: String, CodingKey {
        case overview
        case actionItems = "action_items"
    }
}
