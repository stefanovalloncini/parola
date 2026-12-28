import AppKit
import Foundation
import ParolaCore
import ParolaTestSupport
import SwiftUI
import Testing
@testable import Parola

/// Another device, as far as a library's sync can tell.
private struct OtherDevice {
    let sync: LibrarySync

    init(for library: LibraryStore, in root: URL) throws {
        sync = try LibrarySync(library: library, ledgerURL: root.appendingPathComponent("ledger.json"), device: "Mac")
    }

    /// Both hold the entry as it is now.
    func agree(on id: LibraryEntry.ID) async throws -> SyncedRecording {
        let out = try await sync.outgoing(id)
        try await sync.sent(out.recording, id: id, version: Data([1]))
        return out.recording
    }

    func send(_ text: String, over base: SyncedRecording, id: LibraryEntry.ID) async throws {
        var transcript = base.transcript
        transcript.segments[0].text = text
        let there = SyncedRecording(manifest: base.manifest, transcript: transcript, editedAt: Date(), editedOn: "iPhone")
        try await sync.arrived(there, id: id, version: Data([2]))
    }
}

@MainActor
@Suite("Sync and the open transcript", .serialized)
struct ICloudControllerTests {
    private func makeModel() throws -> (AppModel, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("parola-icloud-open-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return (AppModel(skipBootstrap: true, defaults: temporaryDefaults(), libraryURL: root.appendingPathComponent("Library")), root)
    }

    private func open(_ text: String, in model: AppModel) async throws -> LibraryEntry.ID {
        let entry = try await model.library.add(
            transcript: Transcript(segments: [TranscriptSegment(id: 0, start: 0, end: 2, text: text)], language: "en", modelName: "base"), audioSource: nil
        )
        _ = try await model.openEntry(entry.id)
        return entry.id
    }

    @Test("words from another device show on the open page, and an edit made in them is saved")
    func showsWhatArrives() async throws {
        let (model, root) = try makeModel()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = try await open("Buy the bread.", in: model)
        let other = try OtherDevice(for: model.library, in: root)
        let base = try await other.agree(on: id)
        try await other.send("Buy the red.", over: base, id: id)
        await model.iCloud.readOpenEntryAgain()
        #expect(model.transcript?.segments.first?.text == "Buy the red.")

        model.editSegment(id: 0, newText: "Buy the red one.")
        #expect(await model.flushPendingTranscriptSave())
        #expect(try await model.library.load(id).document.transcript.text == "Buy the red one.")
    }

    @Test("an edit made in the old words, after others came in, overwrites nothing and is in Recently Deleted", arguments: [true, false])
    func editsTooLate(savesFirst: Bool) async throws {
        let (model, root) = try makeModel()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = try await open("Buy the bread.", in: model)
        let other = try OtherDevice(for: model.library, in: root)
        let base = try await other.agree(on: id)
        try await other.send("From the iPhone.", over: base, id: id)
        model.editSegment(id: 0, newText: "Typed on the Mac.")
        if savesFirst { await model.flushPendingTranscriptSave() }
        await model.iCloud.readOpenEntryAgain()

        func deletedTexts() async throws -> [String] {
            var texts: [String] = []
            for entry in await model.library.listDeleted() { texts.append(try await model.library.load(entry.id).document.transcript.text) }
            return texts
        }
        for _ in 0..<200 {
            if try await deletedTexts() == ["Typed on the Mac."], model.transcript?.text == "From the iPhone." { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(try await deletedTexts() == ["Typed on the Mac."])
        #expect(try await model.library.load(id).document.transcript.text == "From the iPhone.")
        #expect(model.transcript?.text == "From the iPhone.")
        #expect(model.exportNotice != nil)
    }
}
