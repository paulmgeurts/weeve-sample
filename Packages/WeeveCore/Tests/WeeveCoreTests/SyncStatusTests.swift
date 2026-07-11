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

    @Test func blockingStopsActivityAndPreventsNewOperations() {
        let status = SyncStatus()
        status.operationStarted()

        status.block(.iCloudAccountChanged)
        status.operationStarted()

        #expect(status.blockReason == .iCloudAccountChanged)
        #expect(!status.isSyncing)

        status.unblock()
        status.operationStarted()
        #expect(status.blockReason == nil)
        #expect(status.isSyncing)
    }

    @Test func localOnlyModeStopsActivityUntilCloudReturns() {
        let status = SyncStatus()
        status.operationStarted()

        status.enterLocalOnlyMode()
        status.operationStarted()
        #expect(status.isLocalOnly)
        #expect(!status.isSyncing)

        status.cloudAccountAvailable()
        status.operationStarted()
        #expect(!status.isLocalOnly)
        #expect(status.isSyncing)
    }

    @Test func failedOperationDoesNotReportSuccessfulSync() {
        let status = SyncStatus()

        status.operationStarted()
        status.operationFailed()
        status.operationFinished()

        #expect(!status.isSyncing)
        #expect(status.lastSyncedAt == nil)

        status.operationStarted()
        status.operationFinished()
        #expect(status.lastSyncedAt != nil)
    }
}
