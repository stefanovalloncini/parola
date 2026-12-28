import CloudKit
import Foundation

/// A recording as iCloud holds it. Everything written in it is encrypted before it leaves the device: the fields as encrypted values, the words as an asset, which CloudKit encrypts by itself.
enum SyncedRecord {
    static let zoneID = CKRecordZone.ID(zoneName: "Library")
    static let recordType = "Recording"
    /// Raised when an older Parola couldn't read what a newer one writes. In the clear, so it can be told before anything else is read.
    static let format = 1

    struct Unreadable: Error, Equatable {
        enum Reason: Equatable { case newerFormat, damaged }
        let reason: Reason
    }

    static func recordID(for id: LibraryEntry.ID) -> CKRecord.ID {
        CKRecord.ID(recordName: id, zoneID: zoneID)
    }

    /// `version` is what iCloud gave with the version this one follows. The words go through a file in `folder`, which has to stay until the record is sent.
    static func record(
        for recording: SyncedRecording, sound: SyncedSound? = nil, id: LibraryEntry.ID, version: Data?, folder: URL
    ) throws -> CKRecord {
        let record = version.flatMap(record(fromVersion:)) ?? CKRecord(recordType: recordType, recordID: recordID(for: id))
        record["format"] = format
        record.encryptedValues["manifest"] = try encoder.encode(recording.manifest)
        record.encryptedValues["editedAt"] = recording.editedAt
        record.encryptedValues["editedOn"] = recording.editedOn
        record.encryptedValues["sound"] = try sound.map { try encoder.encode($0) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(UUID().uuidString)
        try (try encoder.encode(recording.transcript) as NSData).compressed(using: .lzfse).write(to: file)
        record["words"] = CKAsset(fileURL: file)
        return record
    }

    static func recording(from record: CKRecord) throws -> SyncedRecording {
        guard let written = record["format"] as? Int, written <= format else { throw Unreadable(reason: .newerFormat) }
        guard let manifest = record.encryptedValues["manifest"] as? Data, let editedAt = record.encryptedValues["editedAt"] as? Date,
              let file = (record["words"] as? CKAsset)?.fileURL, let words = try? NSData(contentsOf: file).decompressed(using: .lzfse) as Data
        else { throw Unreadable(reason: .damaged) }
        do {
            let decoded = try decoder.decode(ParolaDocument.Manifest.self, from: manifest)
            guard decoded.version <= ParolaDocument.Manifest.currentVersion else { throw Unreadable(reason: .newerFormat) }
            return SyncedRecording(manifest: decoded, transcript: try decoder.decode(Transcript.self, from: words), editedAt: editedAt,
                                    editedOn: record.encryptedValues["editedOn"] as? String)
        } catch let error as Unreadable {
            throw error
        } catch {
            throw Unreadable(reason: .damaged)
        }
    }

    static func sound(from record: CKRecord) -> SyncedSound? {
        (record.encryptedValues["sound"] as? Data).flatMap { try? decoder.decode(SyncedSound.self, from: $0) }
    }

    // MARK: - Sounds

    /// A zone of their own, which the engine leaves out: it would download every sound to every device.
    static let soundZoneID = CKRecordZone.ID(zoneName: "Sounds")

    static func soundRecordID(for id: LibraryEntry.ID, contentID: UUID?) -> CKRecord.ID {
        CKRecord.ID(recordName: "\(id)_\(contentID?.uuidString ?? "whole")", zoneID: soundZoneID)
    }

    static func soundRecord(for id: LibraryEntry.ID, contentID: UUID?, file: URL) -> CKRecord {
        let record = CKRecord(recordType: "Sound", recordID: soundRecordID(for: id, contentID: contentID))
        record["format"] = format
        record["file"] = CKAsset(fileURL: file)
        return record
    }

    /// What iCloud wants to see again with the next save: the record without its fields.
    static func version(of record: CKRecord) -> Data {
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: archiver)
        archiver.finishEncoding()
        return archiver.encodedData
    }

    private static func record(fromVersion data: Data) -> CKRecord? {
        guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        unarchiver.requiresSecureCoding = true
        defer { unarchiver.finishDecoding() }
        return CKRecord(coder: unarchiver)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
