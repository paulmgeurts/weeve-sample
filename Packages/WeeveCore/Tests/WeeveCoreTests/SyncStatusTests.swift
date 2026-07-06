import Foundation
import Testing
@testable import WeeveCore

@MainActor
struct SyncStatusTests {
    @Test func overlappingOperationsKeepSyncingUntilLastFinishes() {
        let status = SyncStatus()

        status.operationStarted()
        status.operationStarted()
        #expect(status.isSyncing)

        status.operationFinished()
        #expect(status.isSyncing)

        status.operationFinished()
        #expect(!status.isSyncing)
        #expect(status.lastSyncedAt != nil)
    }

    @Test func unbalancedFinishDoesNotUnderflow() {
        let status = SyncStatus()

        status.operationFinished()
        status.operationStarted()
        #expect(status.isSyncing)

        status.operationFinished()
        #expect(!status.isSyncing)
    }
}
