import Foundation
import Observation
import WeeveCore

/// Route-based navigation for the transcripts feature. Views emit intents
/// (`router.showDetail(...)`) and never construct destination views —
/// which also makes deep links and AI-driven navigation one-liners.
public enum TranscriptsRoute: Hashable, Sendable {
    case detail(Transcript.ID)
}

@MainActor
@Observable
public final class TranscriptsRouter {
    public var path: [TranscriptsRoute] = []

    public init() {}

    public func showDetail(for id: Transcript.ID) {
        path.append(.detail(id))
    }

    public func popToRoot() {
        path.removeAll()
    }
}
