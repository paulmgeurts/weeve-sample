import Foundation
import WeeveAI
import WeeveCore
import WeeveShared

@MainActor
public final class KMPTranscriptAssembler {
    private let shared = SharedTranscriptAssembler()

    public private(set) var segments: [TranscriptSegment] = []

    public var volatileText: String { shared.volatileText }
    public var duration: TimeInterval { shared.durationSeconds }

    public init() {}

    public func apply(_ update: TranscriptionUpdate) {
        shared.apply(update: TranscriptionUpdateDTO(
            text: update.text,
            isFinal: update.isFinal,
            startSeconds: update.start,
            durationSeconds: update.duration))
        synchronizeSegments()
    }

    public func finalize(elapsed: TimeInterval) {
        shared.finalizeCapture(elapsedSeconds: elapsed)
        synchronizeSegments()
    }

    private func synchronizeSegments() {
        segments = shared.segments.enumerated().map { index, draft in
            TranscriptSegment(
                id: index < segments.count ? segments[index].id : UUID(),
                startTime: draft.startSeconds,
                endTime: draft.endSeconds,
                text: draft.text,
                speaker: draft.speaker)
        }
    }
}
