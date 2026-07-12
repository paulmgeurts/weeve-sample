import Foundation
import Testing
@testable import WeeveCore

struct TranscriptTests {
    @Test
    @MainActor
    func currentDeviceSourceMatchesPlatform() {
        #if os(macOS)
        #expect(DeviceSource.current == .mac)
        #else
        #expect([DeviceSource.iPhone, .iPad].contains(.current))
        #endif
    }

    @Test func codableRoundTrip() throws {
        let original = Transcript.fixture(summary: TranscriptSummary(overview: "Short overview", actionItems: ["Do the thing"]))

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(Transcript.self, from: data)

        #expect(decoded == original)
    }

    @Test func fullTextJoinsSegmentsInOrder() {
        let transcript = Transcript.fixture(segments: [
            TranscriptSegment(startTime: 0, endTime: 1, text: "Hello"),
            TranscriptSegment(startTime: 1, endTime: 2, text: "world.")
        ])

        #expect(transcript.fullText == "Hello world.")
    }

    @Test func fixtureDurationMatchesLastSegment() {
        let transcript = Transcript.fixture()

        #expect(transcript.duration == transcript.segments.last?.endTime)
    }
}
