import Foundation
import Testing
import WeeveCore
@testable import WeeveAI

struct TranscriptSummaryUpdateTests {
    @Test func applyingUpdatesSummaryAndModifiedTimestamp() {
        let transcript = Transcript.fixture()
        let summary = TranscriptSummary(overview: "Updated")
        let modifiedAt = transcript.modifiedAt.addingTimeInterval(1)

        let updated = TranscriptSummaryUpdate(
            summary: summary,
            modifiedAt: modifiedAt)
            .applying(to: transcript)

        #expect(updated.summary == summary)
        #expect(updated.modifiedAt == modifiedAt)
        #expect(updated.id == transcript.id)
    }

    @Test func defaultMutationAlwaysAdvancesAtMillisecondPrecision() async throws {
        struct FixedSummarizer: Summarizer {
            func summarize(_ transcript: Transcript) async throws -> TranscriptSummary {
                TranscriptSummary(overview: "Summary")
            }
        }

        var transcript = Transcript.fixture()
        transcript.modifiedAt = .now.addingTimeInterval(60)

        let update = try await FixedSummarizer().summarizeMutation(transcript)

        #expect(update.modifiedAt > transcript.modifiedAt)
    }
}
