import Foundation
import ParolaCore
import Testing
@testable import Parola

@MainActor
@Suite("Deleting several recordings")
struct LibraryDeletionTests {
    private let model: AppModel

    init() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-deletions-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        model = AppModel(libraryURL: folder, defaults: temporaryDefaults())
    }

    /// Four recordings, as the list shows them.
    private func fill() async throws -> [LibraryEntry.ID] {
        var ids: [LibraryEntry.ID] = []
        for word in ["one", "two", "three", "four"] {
            let transcript = Transcript(segments: [TranscriptSegment(id: 0, start: 0, end: 1, text: word)], language: "en", modelName: "test")
            ids.append(try await model.library.add(transcript: transcript, audioSource: nil).id)
        }
        model.refreshLibrary()
        try await pollUntil { model.libraryEntries.count == 4 }
        return ids
    }

    private var listed: Set<LibraryEntry.ID> { Set(model.libraryEntries.map(\.id)) }
    private var deleted: Set<LibraryEntry.ID> { Set(model.deletedEntries.map(\.id)) }

    @Test("Only the picked recordings go, and Undo brings back those and no others")
    func deleteAndUndo() async throws {
        let ids = try await fill()
        await model.deleteEntries([ids[3]]).value
        await model.deleteEntries([ids[0], ids[2]]).value
        try await pollUntil { deleted == [ids[0], ids[2], ids[3]] }
        #expect(listed == [ids[1]])
        #expect(model.deletions.offer?.entries == [ids[0], ids[2]])

        await model.undoDeletion().value
        try await pollUntil { deleted == [ids[3]] }
        #expect(listed == [ids[0], ids[1], ids[2]])
        #expect(model.deletions.offer == nil)
    }

    @Test("Undo brings back the rest when one was deleted for good meanwhile, and a purge right after it leaves them")
    func undoBesidePurge() async throws {
        let ids = try await fill()
        await model.deleteEntries([ids[0], ids[1]]).value
        await model.purgeDeleted([ids[0]]).value

        model.undoDeletion()
        await model.purgeDeleted([ids[1]]).value
        try await pollUntil { deleted.isEmpty }
        #expect(listed == [ids[1], ids[2], ids[3]])
        #expect(model.lastError == nil)
    }

    @Test("Undo is offered until nothing is left to bring back")
    func offerGoes() async throws {
        let ids = try await fill()
        await model.deleteEntries([ids[0]]).value
        try await pollUntil { deleted == [ids[0]] }
        #expect(model.deletions.offer != nil)

        model.restoreEntry(ids[0])
        try await pollUntil { model.deletions.offer == nil }
        #expect(listed.count == 4)
    }

    @Test("A recording that leaves the list, or is being written, is no longer picked")
    func picksOnlyWhatIsShown() {
        let selection = LibrarySelection()
        selection.mode = .active
        selection.list(["a", "b", "c"], except: "b")
        selection.chooseAll(true)
        #expect(selection.ids == ["a", "c"])
        #expect(selection.hasAll)

        selection.list(["d", "c", "b"], except: "b")
        #expect(selection.ids == ["c"])
        #expect(!selection.hasAll)

        selection.mode = .inactive
        #expect(selection.chosen.isEmpty)
    }
}
