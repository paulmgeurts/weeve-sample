import Foundation

extension Transcript {
    /// Deterministic fixture for tests and previews.
    public static func fixture(
        id: UUID = UUID(),
        title: String = "Team standup notes",
        createdAt: Date = Date(timeIntervalSince1970: 1_750_000_000),
        source: DeviceSource = .iPhone,
        segments: [TranscriptSegment] = [
            TranscriptSegment(startTime: 0, endTime: 4.2, text: "Yesterday I finished the sync engine spike."),
            TranscriptSegment(startTime: 4.2, endTime: 9.8, text: "Today I want to wire up the capture flow and write tests.")
        ],
        summary: TranscriptSummary? = nil
    ) -> Transcript {
        Transcript(
            id: id,
            title: title,
            createdAt: createdAt,
            modifiedAt: createdAt,
            duration: segments.last?.endTime ?? 0,
            source: source,
            status: .ready,
            segments: segments,
            summary: summary
        )
    }

    public static var previewSet: [Transcript] {
        [
            .fixture(title: "Team standup notes", source: .iPhone),
            .fixture(
                title: "Product brainstorm",
                createdAt: Date(timeIntervalSince1970: 1_749_900_000),
                source: .mac,
                summary: TranscriptSummary(
                    overview: "Brainstorm about the v2 capture flow.",
                    actionItems: ["Prototype waveform view", "Validate CloudKit quota"]
                )
            ),
            .fixture(
                title: "Walk-and-talk ideas",
                createdAt: Date(timeIntervalSince1970: 1_749_800_000),
                source: .iPhone
            )
        ]
    }
}
