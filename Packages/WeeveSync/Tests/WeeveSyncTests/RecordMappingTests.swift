import CloudKit
import Foundation
import Testing
import WeeveCore
@testable import WeeveSync

struct RecordMappingTests {
    private let zoneID = CKRecordZone.ID(zoneName: "WeeveTranscripts", ownerName: CKCurrentUserDefaultName)

    @Test func roundTripPreservesAllFields() throws {
        let original = Transcript.fixture(
            source: .mac,
            summary: TranscriptSummary(overview: "Overview", actionItems: ["First", "Second"])
        )

        let record = CKRecord(
            recordType: RecordMapping.recordType,
            recordID: RecordMapping.recordID(for: original.id, zoneID: zoneID)
        )
        try RecordMapping.populate(record, with: original)
        let decoded = try RecordMapping.transcript(from: record)

        #expect(decoded == original)
    }

    @Test func roundTripWithoutSummary() throws {
        let original = Transcript.fixture(summary: nil)

        let record = CKRecord(
            recordType: RecordMapping.recordType,
            recordID: RecordMapping.recordID(for: original.id, zoneID: zoneID)
        )
        try RecordMapping.populate(record, with: original)
        let decoded = try RecordMapping.transcript(from: record)

        #expect(decoded.summary == nil)
        #expect(decoded == original)
    }

    @Test func malformedRecordThrows() {
        let record = CKRecord(
            recordType: RecordMapping.recordType,
            recordID: RecordMapping.recordID(for: UUID(), zoneID: zoneID)
        )

        #expect(throws: SyncError.self) {
            _ = try RecordMapping.transcript(from: record)
        }
    }

    @Test func recordIDUsesTranscriptUUID() {
        let id = UUID()

        let recordID = RecordMapping.recordID(for: id, zoneID: zoneID)

        #expect(recordID.recordName == id.uuidString)
        #expect(UUID(uuidString: recordID.recordName) == id)
    }
}
