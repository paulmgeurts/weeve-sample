import Foundation
import WeeveCore

/// Native value that keeps summary content and its sync mutation timestamp together.
public struct TranscriptSummaryUpdate: Hashable, Sendable {
    public var summary: TranscriptSummary
    public var modifiedAt: Date

    public init(summary: TranscriptSummary, modifiedAt: Date) {
        self.summary = summary
        self.modifiedAt = modifiedAt
    }

    public func applying(to transcript: Transcript) -> Transcript {
        var updated = transcript
        updated.summary = summary
        updated.modifiedAt = modifiedAt
        return updated
    }
}
