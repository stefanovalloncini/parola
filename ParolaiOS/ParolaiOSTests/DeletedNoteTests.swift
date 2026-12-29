import Foundation
import Testing
@testable import Parola
import ParolaCore

@Suite("Taking back a deleted note")
@MainActor
struct DeletedNoteTests {
    @MainActor
    private struct Rig {
        let library: LibraryStore
        let id: LibraryEntry.ID
        let edits: LineEdits
        let notes: NotesDraft
        static let first = TakeNote(time: 12, text: "Ask about the budget"), second = TakeNote(time: 60, text: "Send the slides")
        static let line = TranscriptSegment(id: 0, start: 0, end: 4, text: "Good morning")

        init() async throws {
            library = LibraryStore(libraryURL: FileManager.default.temporaryDirectory.appendingPathComponent("parola-note-undo-\(UUID().uuidString)", isDirectory: true))
            id = try await library.add(transcript: Transcript(segments: [Self.line], language: "en", modelName: "test"), audioSource: nil).id
            notes = NotesDraft(library: library, entry: try await library.mergeTakeNotes([Self.first, Self.second], for: id))
            edits = LineEdits(library: library, entryID: id)
        }

        /// What the library holds: the text and the moment of each note.
        func stored() async throws -> [String] {
            await notes.settled()
            return try await library.load(id).entry.takeNotes.map { "\(Int($0.time)) \($0.text)" }
        }

        /// The undo manager takes two steps made in one turn of the run loop for one.
        func pause() async throws { try await Task.sleep(for: .milliseconds(50)) }
    }

    private static let both = ["12 Ask about the budget", "60 Send the slides"]

    @Test("a deleted note comes back with its words and its moment, also before its deletion is saved, and redo takes it again")
    func backAndForth() async throws {
        let rig = try await Rig()
        rig.edits.deleteNote(Rig.first.id, from: rig.notes)
        #expect(rig.edits.deletedNote == Rig.first && rig.edits.canUndo)
        try await rig.pause()
        rig.edits.undo()
        #expect(rig.edits.deletedNote == nil && !rig.edits.canUndo)
        #expect(try await rig.stored() == Self.both)

        rig.edits.redo()
        #expect(try await rig.stored() == ["60 Send the slides"])
        rig.edits.undo()
        #expect(try await rig.stored() == Self.both)
    }

    @Test("two notes and a line go back in turn, and the message goes with the next edit")
    func inTurn() async throws {
        let rig = try await Rig()
        rig.edits.deleteNote(Rig.first.id, from: rig.notes)
        try await rig.pause()
        rig.edits.deleteNote(Rig.second.id, from: rig.notes)
        #expect(rig.edits.deletedNote == Rig.second)
        #expect(try await rig.stored().isEmpty)
        try await rig.edits.reword(Rig.line, to: "Good evening")
        #expect(rig.edits.deletedNote == nil)
        try await rig.pause()

        rig.edits.undo()
        await rig.edits.reverting?.value
        #expect(try await rig.library.load(rig.id).document.transcript.segments[0].text == "Good morning")
        #expect(try await rig.stored().isEmpty)
        rig.edits.undo()
        #expect(try await rig.stored() == ["60 Send the slides"])
        rig.edits.undo()
        #expect(try await rig.stored() == Self.both)
    }

    @Test("the text of the recording arrives after a note was deleted, and the note can still come back, without the edits of the old lines")
    func textArrives() async throws {
        let rig = try await Rig()
        try await rig.edits.reword(Rig.line, to: "Good evening")
        try await rig.pause()
        rig.edits.deleteNote(Rig.first.id, from: rig.notes)
        try await rig.pause()
        rig.edits.textChanged()
        #expect(rig.edits.deletedNote == Rig.first && rig.edits.canUndo)
        try await rig.pause()
        rig.edits.undo()
        #expect(try await rig.stored() == Self.both)
        #expect(!rig.edits.canUndo && rig.edits.deletedNote == nil)
        rig.edits.textChanged()
        #expect(!rig.edits.hasHistory && rig.edits.deletedNote == nil)
    }

    @Test("words written in a note that came back are the ones a redo and an undo keep")
    func changedSince() async throws {
        let rig = try await Rig()
        rig.edits.deleteNote(Rig.first.id, from: rig.notes)
        try await rig.pause()
        rig.edits.undo()
        try await rig.pause()
        let back = try #require(rig.notes.pad.lines.first)
        #expect(back.id != Rig.first.id)
        rig.notes.write(Rig.first.id, text: "late words of a field that closed")
        rig.notes.write(back.id, text: "Ask about the new budget")
        rig.edits.redo()
        try await rig.pause()
        rig.edits.undo()
        #expect(try await rig.stored() == ["12 Ask about the new budget", "60 Send the slides"])
    }
}
