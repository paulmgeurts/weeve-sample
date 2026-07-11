import Foundation
import Observation

public enum SyncBlockReason: Sendable, Equatable {
    case iCloudAccountChanged
    case cloudKitUnavailable
}

/// Observable sync activity for the UI. The app layer wires the sync engine
/// to this; features read it without depending on WeeveSync.
///
/// Counts overlapping operations (a fetch and a send can run concurrently)
/// so `isSyncing` only turns off when the last one finishes.
@MainActor
@Observable
public final class SyncStatus {
    public private(set) var isSyncing = false
    public private(set) var isLocalOnly = false
    public private(set) var lastSyncedAt: Date?
    public private(set) var blockReason: SyncBlockReason?

    private var activeOperations = 0
    private var activeCycleFailed = false

    public init() {}

    public func operationStarted() {
        guard blockReason == nil, !isLocalOnly else { return }
        activeOperations += 1
        isSyncing = true
    }

    public func operationFinished() {
        guard activeOperations > 0 else { return }
        activeOperations -= 1
        isSyncing = activeOperations > 0
        guard activeOperations == 0 else { return }
        defer { activeCycleFailed = false }
        guard blockReason == nil, !activeCycleFailed else { return }
        lastSyncedAt = .now
    }

    public func operationFailed() {
        activeCycleFailed = true
    }

    public func block(_ reason: SyncBlockReason) {
        activeOperations = 0
        activeCycleFailed = false
        isSyncing = false
        blockReason = reason
    }

    public func unblock() {
        blockReason = nil
    }

    public func enterLocalOnlyMode() {
        activeOperations = 0
        activeCycleFailed = false
        isSyncing = false
        isLocalOnly = true
    }

    public func cloudAccountAvailable() {
        isLocalOnly = false
    }
}
