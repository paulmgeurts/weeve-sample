import Foundation
import Synchronization

/// Fan-out of "something changed" signals to any number of `AsyncStream`
/// subscribers. Shared by all `TranscriptStore` implementations.
public final class ChangeBroadcaster: Sendable {
    private let continuations = Mutex<[UUID: AsyncStream<Void>.Continuation]>([:])

    public init() {}

    public func makeStream() -> AsyncStream<Void> {
        AsyncStream { continuation in
            let id = UUID()
            continuations.withLock { $0[id] = continuation }
            continuation.onTermination = { [weak self] _ in
                self?.continuations.withLock { $0[id] = nil }
            }
        }
    }

    public func broadcast() {
        let active = continuations.withLock { Array($0.values) }
        for continuation in active {
            continuation.yield()
        }
    }
}
