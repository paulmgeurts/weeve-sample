import Foundation
import Testing
import WeeveCore
@testable import WeeveKMPBridge

struct KMPAnthropicSummarizerTests {
    @Test func mapsTypedSharedFailureWithoutCallingNetwork() async throws {
        let summarizer = KMPAnthropicSummarizer(apiKey: "")
        let transcript = Transcript.fixture()

        await #expect(throws: SharedSummarizationError.self) {
            _ = try await summarizer.summarizeMutation(transcript)
        }
        await summarizer.close()
    }

    @Test func closeIsIdempotentAndPreventsReuse() async {
        let summarizer = KMPAnthropicSummarizer(apiKey: "test")
        await summarizer.close()
        await summarizer.close()

        do {
            _ = try await summarizer.summarizeMutation(.fixture())
            Issue.record("Expected a closed-client error")
        } catch let error as SharedSummarizationError {
            #expect(error.code == "client_closed")
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test func epochConversionTruncatesSoKotlinCanAdvanceSubmillisecondDates() throws {
        let previous = Date(timeIntervalSince1970: 1_000.0009)

        let milliseconds = try epochMilliseconds(previous)
        let advanced = Date(timeIntervalSince1970: Double(milliseconds + 1) / 1_000)

        #expect(milliseconds == 1_000_000)
        #expect(advanced > previous)
    }
}
