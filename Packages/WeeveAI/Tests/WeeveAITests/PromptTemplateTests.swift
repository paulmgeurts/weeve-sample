import Foundation
import Testing
@testable import WeeveAI

struct PromptTemplateTests {
    @Test func rendersPlaceholders() throws {
        let template = PromptTemplate(raw: "Summarize {{transcript}} recorded on {{source}}.")

        let rendered = try template.render(["transcript": "hello world", "source": "Mac"])

        #expect(rendered == "Summarize hello world recorded on Mac.")
    }

    @Test func unresolvedPlaceholderThrows() {
        let template = PromptTemplate(raw: "Summarize {{transcript}} in {{language}}.")

        #expect(throws: PromptError.unresolvedPlaceholder("{{language}}")) {
            _ = try template.render(["transcript": "hello"])
        }
    }

    @Test func missingResourceThrows() {
        #expect(throws: PromptError.missingResource("does-not-exist")) {
            _ = try PromptTemplate(resource: "does-not-exist")
        }
    }

    @Test func bundledSummarizePromptRendersCompletely() throws {
        let template = try PromptTemplate(resource: "summarize-transcript")

        let rendered = try template.render([
            "source": "iPhone",
            "duration": "2 minutes",
            "transcript": "Test transcript."
        ])

        #expect(rendered.contains("Test transcript."))
        #expect(!rendered.contains("{{"))
    }
}
