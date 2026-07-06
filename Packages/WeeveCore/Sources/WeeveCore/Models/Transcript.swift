import Foundation

/// A recorded and transcribed note. The canonical model shared between the iOS
/// companion app and the macOS app — both platforms read and write the same
/// schema through CloudKit.
public struct Transcript: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var createdAt: Date
    /// Drives last-writer-wins conflict resolution during sync.
    /// Every mutation must bump this.
    public var modifiedAt: Date
    public var duration: TimeInterval
    public var source: DeviceSource
    public var status: TranscriptStatus
    public var segments: [TranscriptSegment]
    public var summary: TranscriptSummary?

    public init(
        id: UUID = UUID(),
        title: String,
        createdAt: Date = .now,
        modifiedAt: Date = .now,
        duration: TimeInterval = 0,
        source: DeviceSource,
        status: TranscriptStatus = .ready,
        segments: [TranscriptSegment] = [],
        summary: TranscriptSummary? = nil
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.duration = duration
        self.source = source
        self.status = status
        self.segments = segments
        self.summary = summary
    }

    public var fullText: String {
        segments.map(\.text).joined(separator: " ")
    }
}

public enum TranscriptStatus: String, Codable, Sendable {
    case recording
    case transcribing
    case ready
    case failed
}
