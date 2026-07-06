import Foundation
import Testing
@testable import WeeveAI

struct AnthropicSummarizerTests {
    @Test func parsesPlainJSONOutput() throws {
        let text = #"{"overview": "A short overview.", "action_items": ["Ship it", "Test it"]}"#

        let summary = try AnthropicSummarizer.parseSummary(from: text)

        #expect(summary.overview == "A short overview.")
        #expect(summary.actionItems == ["Ship it", "Test it"])
    }

    @Test func parsesFencedJSONOutput() throws {
        let text = """
        ```json
        {"overview": "Fenced overview.", "action_items": []}
        ```
        """

        let summary = try AnthropicSummarizer.parseSummary(from: text)

        #expect(summary.overview == "Fenced overview.")
        #expect(summary.actionItems.isEmpty)
    }

    @Test func malformedOutputThrows() {
        #expect(throws: SummarizationError.self) {
            _ = try AnthropicSummarizer.parseSummary(from: "Sorry, I cannot produce JSON today.")
        }
    }

    @Test func decodesMessagesResponse() throws {
        let json = #"{"content": [{"type": "text", "text": "hello"}, {"type": "text", "text": " world"}]}"#

        let response = try JSONDecoder().decode(MessagesResponse.self, from: Data(json.utf8))

        #expect(response.text == "hello world")
    }
}
