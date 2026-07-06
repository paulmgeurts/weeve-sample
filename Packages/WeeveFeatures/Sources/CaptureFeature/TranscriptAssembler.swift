import Foundation
import WeeveAI
import WeeveCore

/// Pure state machine that folds `TranscriptionUpdate`s into segments.
/// Extracted from the view model so the accumulation logic is unit-testable
/// without any async machinery.
struct TranscriptAssembler {
    private(set) var segments: [TranscriptSegment] = []
    /// In-flight partial text for the current utterance.
    private(set) var volatileText = ""

    mutating func apply(_ update: TranscriptionUpdate) {
        if update.isFinal {
            appendSegment(from: update)
            volatileText = ""
        } else {
            volatileText = update.text
        }
    }

    /// Called on stop: promotes a dangling partial (recognizer never sent a
    /// final result) into a segment so no speech is lost.
    mutating func finalize(elapsed: TimeInterval) {
        guard !volatileText.isEmpty else { return }
        let start = segments.last?.endTime ?? 0
        segments.append(TranscriptSegment(
            startTime: start,
            endTime: max(elapsed, start),
            text: volatileText
        ))
        volatileText = ""
    }

    var duration: TimeInterval {
        segments.last?.endTime ?? 0
    }

    private mutating func appendSegment(from update: TranscriptionUpdate) {
        guard !update.text.isEmpty else { return }
        segments.append(TranscriptSegment(
            startTime: update.start,
            endTime: update.start + update.duration,
            text: update.text
        ))
    }
}
