import CloudKit
import Foundation
import WeeveCore

/// Mapping between `Transcript` and `CKRecord`. Scalar fields become record
/// fields (queryable, individually mergeable); segments and summary are
/// JSON-encoded blobs because they're always read and written as a unit.
public enum RecordMapping {
    public static let recordType = "Transcript"

    enum FieldKey: String {
        case title
        case createdAt
        case modifiedAt
        case duration
        case source
        case status
        case segments
        case summary
    }

    public static func recordID(for id: Transcript.ID, zoneID: CKRecordZone.ID) -> CKRecord.ID {
        CKRecord.ID(recordName: id.uuidString, zoneID: zoneID)
    }

    /// Writes all transcript fields onto a record. The record carries the
    /// CloudKit system fields (change tag etc.); we only touch our own keys.
    public static func populate(_ record: CKRecord, with transcript: Transcript) throws {
        record[FieldKey.title.rawValue] = transcript.title
        record[FieldKey.createdAt.rawValue] = transcript.createdAt
        record[FieldKey.modifiedAt.rawValue] = transcript.modifiedAt
        record[FieldKey.duration.rawValue] = transcript.duration
        record[FieldKey.source.rawValue] = transcript.source.rawValue
        record[FieldKey.status.rawValue] = transcript.status.rawValue
        record[FieldKey.segments.rawValue] = try JSONEncoder().encode(transcript.segments)
        record[FieldKey.summary.rawValue] = try transcript.summary.map { try JSONEncoder().encode($0) }
    }

    public static func transcript(from record: CKRecord) throws -> Transcript {
        guard
            let id = UUID(uuidString: record.recordID.recordName),
            let title = record[FieldKey.title.rawValue] as? String,
            let createdAt = record[FieldKey.createdAt.rawValue] as? Date,
            let modifiedAt = record[FieldKey.modifiedAt.rawValue] as? Date,
            let duration = record[FieldKey.duration.rawValue] as? Double,
            let sourceRaw = record[FieldKey.source.rawValue] as? String,
            let statusRaw = record[FieldKey.status.rawValue] as? String,
            let segmentsData = record[FieldKey.segments.rawValue] as? Data
        else {
            throw SyncError.malformedRecord(record.recordID.recordName)
        }

        let summaryData = record[FieldKey.summary.rawValue] as? Data
        return Transcript(
            id: id,
            title: title,
            createdAt: createdAt,
            modifiedAt: modifiedAt,
            duration: duration,
            source: DeviceSource(rawValue: sourceRaw) ?? .iPhone,
            status: TranscriptStatus(rawValue: statusRaw) ?? .ready,
            segments: try JSONDecoder().decode([TranscriptSegment].self, from: segmentsData),
            summary: try summaryData.map { try JSONDecoder().decode(TranscriptSummary.self, from: $0) }
        )
    }
}

public enum SyncError: Error, Equatable {
    case malformedRecord(String)
}
