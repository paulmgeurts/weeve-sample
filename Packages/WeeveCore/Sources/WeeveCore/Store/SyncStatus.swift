import Foundation
import Observation

/// Observable sync activity for the UI. The app layer wires the sync engine
/// to this; features read it without depending on WeeveSync.
///
/// Counts overlapping operations (a fetch and a send can run concurrently)
/// so `isSyncing` only turns off when the last one finishes.
@MainActor
@Observable
public final class SyncStatus {
    public private(set) var isSyncing = false
    public private(set) var lastSyncedAt: Date?

    private var activeOperations = 0

    public init() {}

    public func operationStarted() {
        activeOperations += 1
        isSyncing = true
    }

    public func operationFinished() {
        activeOperations = max(0, activeOperations - 1)
        isSyncing = activeOperations > 0
        lastSyncedAt = .now
    }
}
