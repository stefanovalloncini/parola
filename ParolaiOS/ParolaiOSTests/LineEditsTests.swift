import Foundation
import Testing
@testable import Parola
import ParolaCore

@Suite("Editing a line")
@MainActor
struct LineEditsTests {
    private struct Rig {
        let library: LibraryStore
        let folder: URL
        let id: LibraryEntry.ID
        let undo: UndoManager
        let edits: LineEdits

        func stored() async throws -> Transcript { try await library.load(id).document.transcript }
    }

    private static func words(_ texts: [String], from start: Double, id: Int) -> [WordTiming] {
        texts.enumerated().map { index, word in
            WordTiming(id: "\(id)-\(index)", word: word, start: start + Double(index) * 0.5, end: start + Double(index) * 0.5 + 0.4, probability: 1)
        }
    }

    private static func meeting() -> Transcript {
        Transcript(
            segments: [
                TranscriptSegment(id: 0, start: 0, end: 1, text: "Hello word", speaker: "Anna", words: words(["Hello", "word"], from: 0, id: 0)),
                TranscriptSegment(id: 1, start: 1, end: 2, text: "Good morning", speaker: "Ben", words: words(["Good", "morning"], from: 1, id: 1), paragraphBreak: true),
                TranscriptSegment(id: 2, start: 2, end: 3, text: "Shall we", speaker: "Anna", words: words(["Shall", "we"], from: 2, id: 2)),
            ],
            language: "en", modelName: "test",
            translation: TranscriptTranslation(targetLanguage: "it", segments: [0: "Ciao parola", 1: "Buongiorno", 2: "Vogliamo"], createdAt: Date(timeIntervalSince1970: 0), provider: "test")
        )
    }

    private func makeRig(audio: Bool = false) async throws -> Rig {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-line-edits-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let library = LibraryStore(libraryURL: folder.appendingPathComponent("Library", isDirectory: true))
        let take = audio ? try TestAudio.writeWav(samples: 48_000, named: "take.wav", in: folder) : nil
        let id = try await library.add(transcript: Self.meeting(), audioSource: take).id
        let undo = UndoManager()
        return Rig(library: library, folder: folder, id: id, undo: undo, edits: LineEdits(library: library, entryID: id, undoManager: undo))
    }

    @Test("new words keep the times of the ones that stay, and leave the other lines, the star and the note alone")
    func rewords() async throws {
        let rig = try await makeRig()
        try await rig.library.setSegmentFavorite(true, segmentID: 0, for: rig.id)
        try await rig.library.setSegmentNote("check this", segmentID: 0, for: rig.id)
        let before = Self.meeting()

        try await rig.edits.reword(before.segments[0], to: "  Hello world ")

        let after = try await rig.stored()
        #expect(after.segments.map(\.text) == ["Hello world", "Good morning", "Shall we"])
        #expect(after.segments[0].words?.map(\.word) == ["Hello", "world"])
        #expect(after.segments[0].words?.first == before.segments[0].words?.first)
        #expect(after.segments[0].words?.last?.estimated == true)
        #expect(Array(after.segments.dropFirst()) == Array(before.segments.dropFirst()))
        #expect(after.translation?.segments == [1: "Buongiorno", 2: "Vogliamo"])
        let entry = try await rig.library.load(rig.id).entry
        #expect(entry.manifest.favoriteSegments == [0] && entry.segmentNotes == ["0": "check this"])
        #expect(await rig.library.search("world", snippetLimit: 1).map(\.entryID) == [rig.id])
        #expect(await rig.library.search("\"hello word\"", snippetLimit: 1).isEmpty)
    }

    @Test("two edits in a row both land, on one line and on two at the same time")
    func editsInARow() async throws {
        let rig = try await makeRig()
        let first = Self.meeting().segments
        try await rig.edits.reword(first[0], to: "Hello world")
        try await rig.edits.reword(try await rig.stored().segments[0], to: "Hello, world!")
        async let second: Void = rig.edits.reword(first[1], to: "Good evening")
        async let third: Void = rig.edits.reword(first[2], to: "Shall we start")
        _ = try await (second, third)

        #expect(try await rig.stored().segments.map(\.text) == ["Hello, world!", "Good evening", "Shall we start"])
    }

    @Test("an edit that can't be written throws, changes nothing and can be made again")
    func failureToSave() async throws {
        let rig = try await makeRig()
        let bundle = try await rig.library.load(rig.id).entry.bundleURL
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: bundle.path)
        await #expect(throws: (any Error).self) { try await rig.edits.reword(Self.meeting().segments[0], to: "Hello world") }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bundle.path)

        #expect(try await rig.stored() == Self.meeting())
        #expect(!rig.edits.canUndo)
        try await rig.edits.reword(Self.meeting().segments[0], to: "Hello world")
        #expect(try await rig.stored().segments[0].text == "Hello world")
    }

    @Test("a run that ended while the sheet was open keeps its text, and the edit is refused")
    func runEndedMeanwhile() async throws {
        let rig = try await makeRig()
        let opened = Self.meeting().segments[0]
        var fresh = Self.meeting()
        fresh.segments[0].text = "Yellow world"
        #expect(try await rig.library.replaceTranscript(of: rig.id, with: fresh, ifStill: rig.library.edits(of: rig.id), carryingWork: true))

        await #expect(throws: LibraryStore.LibraryError.self) { try await rig.edits.reword(opened, to: "Hello world") }
        await #expect(throws: LibraryStore.LibraryError.self) { try await rig.edits.remove(opened) }
        #expect(try await rig.stored().segments.map(\.text) == ["Yellow world", "Good morning", "Shall we"])
    }

    @Test("an edit made while a run rewrites the text stays, and the run's text is let go", .timeLimit(.minutes(1)))
    func editDuringRun() async throws {
        let rig = try await makeRig(audio: true)
        let settings = UserSettings(defaults: temporaryDefaults())
        settings.readsTakesAgain = false
        let coordinator = TranscriptionCoordinator(library: rig.library, settings: settings)
        coordinator.transcribeFile = { _, _, _ in
            try await rig.edits.reword(Self.meeting().segments[0], to: "Hello world")
            return Transcript(segments: [TranscriptSegment(id: 0, start: 0, end: 3, text: "All new")], language: "en", modelName: "base")
        }
        let document = try await rig.library.load(rig.id).document
        let audio = try #require(document.audioURL)

        let replaced = await coordinator.transcribeEntry(rig.id, audio: audio, replacing: EntryEdits(document))

        #expect(!replaced)
        #expect(try await rig.stored().segments.map(\.text) == ["Hello world", "Good morning", "Shall we"])
    }

    @Test("undo and redo go through the edits one by one, and leave a speaker named since alone")
    func undoRedo() async throws {
        let rig = try await makeRig()
        try await rig.edits.reword(Self.meeting().segments[0], to: "Hello world")
        try await Task.sleep(for: .milliseconds(50))
        try await rig.edits.reword(try await rig.stored().segments[0], to: "Hello, world!")
        #expect(rig.edits.canUndo)

        rig.edits.undo()
        await rig.edits.reverting?.value
        #expect(try await rig.stored().segments[0].text == "Hello world")
        rig.edits.undo()
        await rig.edits.reverting?.value
        #expect(try await rig.stored() == Self.meeting())
        #expect(!rig.edits.canUndo)

        rig.undo.redo()
        await rig.edits.reverting?.value
        #expect(try await rig.stored().segments[0].text == "Hello world")
        #expect(rig.edits.canUndo)

        try await rig.library.mutateTranscript(for: rig.id) { $0 = $0.renamingSpeakers(["Anna": "Zoe"]) }
        rig.edits.undo()
        await rig.edits.reverting?.value
        let line = try await rig.stored().segments[0]
        #expect(line.text == "Hello word" && line.speaker == "Zoe" && line.words?.map(\.word) == ["Hello", "word"])
        #expect(rig.edits.reverts == 4 && rig.edits.failure == nil)
    }

    @Test("a line deleted and brought back stands where it stood, with its star, note and translation")
    func removeAndUndo() async throws {
        let rig = try await makeRig()
        try await rig.library.setSegmentFavorite(true, segmentID: 1, for: rig.id)
        try await rig.library.setSegmentNote("ask Ben", segmentID: 1, for: rig.id)

        try await rig.edits.remove(Self.meeting().segments[1])

        let without = try await rig.library.load(rig.id)
        #expect(without.document.transcript.segments.map(\.id) == [0, 2])
        #expect(without.document.transcript.translation?.segments == [0: "Ciao parola", 2: "Vogliamo"])
        #expect(without.entry.manifest.favoriteSegments.isEmpty && without.entry.segmentNotes.isEmpty)

        rig.edits.undo()
        await rig.edits.reverting?.value
        let back = try await rig.library.load(rig.id)
        #expect(back.document.transcript == Self.meeting())
        #expect(back.entry.manifest.favoriteSegments == [1] && back.entry.segmentNotes == ["1": "ask Ben"])
    }

    @Test("an undo of words that changed again since says so and touches nothing")
    func undoAfterAnotherChange() async throws {
        let rig = try await makeRig()
        try await rig.edits.reword(Self.meeting().segments[0], to: "Hello world")
        try await rig.library.mutateTranscript(for: rig.id) { $0.segments[0].text = "Someone else's words" }

        rig.edits.undo()
        await rig.edits.reverting?.value

        #expect(try await rig.stored().segments[0].text == "Someone else's words")
        #expect(rig.edits.reverts == 1 && rig.edits.failure != nil)
        #expect(!rig.edits.canUndo)
    }

    @Test("what was typed on a page that closed is saved, or copied where its line is another one by now")
    func typedWordsOfAClosedPage() async throws {
        let rig = try await makeRig()
        let before = Self.meeting()
        let draft = LineDraft(line: before.segments[0])
        draft.text = "Hello world"
        var copied: [String] = []
        #expect(await draft.keep(in: rig.edits) { copied.append($0) } == nil)
        #expect(try await rig.stored().segments[0].text == "Hello world")
        #expect(copied.isEmpty)

        draft.text = "Hello again"
        #expect(await draft.keep(in: rig.edits) { copied.append($0) } != nil)
        #expect(try await rig.stored().segments[0].text == "Hello world")
        #expect(copied == ["Hello again"])
    }

    @Test("what is typed while a line is being saved is saved after it")
    func typedWhileSaving() async throws {
        let rig = try await makeRig()
        let draft = LineDraft(line: Self.meeting().segments[0])
        draft.text = "Hello world"
        let words = draft.words
        try await rig.edits.reword(draft.line, to: words)
        draft.text += " again"

        #expect(!draft.isDone(with: words, as: try await rig.stored().segments[0]))
        #expect(draft.words == "Hello world again")
        try await rig.edits.reword(draft.line, to: draft.words)
        #expect(try await rig.stored().segments[0].text == "Hello world again")
        #expect(draft.isDone(with: draft.words, as: try await rig.stored().segments[0]))
    }

    @Test("a menu names the last correction, and each step back or forward takes one")
    func stepsAreNamed() async throws {
        let rig = try await makeRig()
        let before = Self.meeting()
        try await rig.edits.reword(before.segments[0], to: "Hello world")
        try await rig.edits.remove(before.segments[2])
        try await pollUntil { rig.edits.undoTitle == rig.undo.undoMenuItemTitle && rig.undo.canUndo }
        #expect(rig.edits.redoTitle == nil)

        rig.edits.undo()
        await rig.edits.reverting?.value
        #expect(try await rig.stored().segments.map(\.text) == ["Hello world", "Good morning", "Shall we"])
        rig.edits.undo()
        await rig.edits.reverting?.value
        #expect(try await rig.stored().segments.map(\.text) == ["Hello word", "Good morning", "Shall we"])
        try await pollUntil { rig.edits.undoTitle == nil && rig.edits.redoTitle?.isEmpty == false }

        rig.edits.redo()
        await rig.edits.reverting?.value
        #expect(try await rig.stored().segments[0].text == "Hello world")
    }
}
