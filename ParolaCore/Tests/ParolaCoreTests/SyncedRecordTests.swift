import CloudKit
import Foundation
import Testing
@testable import ParolaCore

@Suite("A recording as an iCloud record")
struct SyncedRecordTests {
    private func recording() -> SyncedRecording {
        var manifest = ParolaDocument.Manifest(createdAt: Date(timeIntervalSince1970: 1_800_000_000), originalAudioName: "take.m4a", modelName: "base", language: "it")
        manifest.title = "Riunione è finita"
        manifest.labels = ["Lavoro"]
        manifest.segmentNotes = ["0": "chiedere ad Anna"]
        let segments = (0..<2000).map { TranscriptSegment(id: $0, start: Double($0), end: Double($0) + 1, text: "Riga numero \($0), detta con calma.", speaker: "Anna") }
        return SyncedRecording(manifest: manifest, transcript: Transcript(segments: segments, language: "it", modelName: "base"), editedAt: Date(timeIntervalSince1970: 1_800_000_100), editedOn: "Mac")
    }

    @Test("comes back as it went, and nothing written in it is readable in the record")
    func roundTrip() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-record-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sent = recording()
        let record = try SyncedRecord.record(for: sent, id: "20270115T080000-a", version: nil, folder: folder)
        #expect(try SyncedRecord.recording(from: record) == sent)
        #expect(try SyncedRecord.recording(from: record).base == sent.base)
        let inTheClear = record.allKeys().filter { record[$0] != nil }
        #expect(Set(inTheClear) == ["format", "words"], "the words are an asset, which CloudKit encrypts itself")
        #expect(Set(record.encryptedValues.allKeys()) == ["manifest", "editedAt", "editedOn"])
        let again = try SyncedRecord.record(for: sent, id: "20270115T080000-a", version: SyncedRecord.version(of: record), folder: folder)
        #expect(again.recordID == record.recordID)
    }

    @Test("a newer format and a damaged record are told apart, and neither is stored")
    func unreadable() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-record-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let newer = try SyncedRecord.record(for: recording(), id: "a", version: nil, folder: folder)
        newer["format"] = SyncedRecord.format + 1
        #expect(throws: SyncedRecord.Unreadable(reason: .newerFormat)) { try SyncedRecord.recording(from: newer) }
        let damaged = try SyncedRecord.record(for: recording(), id: "b", version: nil, folder: folder)
        try Data("no words".utf8).write(to: #require((damaged["words"] as? CKAsset)?.fileURL))
        #expect(throws: SyncedRecord.Unreadable(reason: .damaged)) { try SyncedRecord.recording(from: damaged) }
    }
}
