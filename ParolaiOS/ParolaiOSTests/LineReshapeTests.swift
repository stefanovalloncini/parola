import Foundation
import Testing
@testable import Parola
import ParolaCore

/// A library with one short meeting, the edits made to it and what it holds afterwards.
@MainActor
private struct Rig {
    let library: LibraryStore
    let id: LibraryEntry.ID
    let undo = UndoManager()
    let edits: LineEdits

    init(_ transcript: Transcript = Rig.meeting) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-line-reshape-\(UUID().uuidString)", isDirectory: true)
        library = LibraryStore(libraryURL: folder)
        id = try await library.add(transcript: transcript, audioSource: nil).id
        edits = LineEdits(library: library, entryID: id, undoManager: undo)
    }

    static func line(_ id: Int, _ text: String, _ speaker: String?, words: [String]? = nil, breaks: Bool? = nil) -> TranscriptSegment {
        let words = words ?? text.split(separator: " ").map(String.init), start = Double(id) * 10
        return TranscriptSegment(
            id: id, start: start, end: start + 9, text: text, speaker: speaker,
            words: words.enumerated().map { index, word in
                WordTiming(id: "\(id)-\(index)", word: word, start: start + Double(index), end: start + Double(index) + 0.5, probability: 1, speaker: speaker)
            },
            paragraphBreak: breaks
        )
    }

    static let meeting = Transcript(
        segments: [
            line(0, "Good morning everyone", "Anna"),
            line(1, "Shall we start? Yes, let's start", "Anna", breaks: true),
            line(2, "First the budget", "Ben"),
        ],
        language: "en", modelName: "test",
        chapters: [Chapter(title: "Start", start: 12)],
        translation: TranscriptTranslation(
            targetLanguage: "it", segments: [0: "Buongiorno a tutti", 1: "Cominciamo? Sì, cominciamo", 2: "Prima il budget"],
            createdAt: Date(timeIntervalSince1970: 0), provider: "test"
        )
    )

    func stored() async throws -> Transcript { try await library.load(id).document.transcript }

    func marks() async throws -> LineMarks {
        let entry = try await library.load(id).entry
        return LineMarks(
            favorites: Set(entry.manifest.favoriteSegments),
            notes: Dictionary(uniqueKeysWithValues: entry.segmentNotes.map { (Int($0.key) ?? -1, $0.value) })
        )
    }

    func mark(_ id: Int, note: String) async throws {
        try await library.setSegmentFavorite(true, segmentID: id, for: self.id)
        try await library.setSegmentNote(note, segmentID: id, for: self.id)
    }

    func goBack() async {
        undo.undo()
        await edits.reverting?.value
    }

    func goForward() async {
        undo.redo()
        await edits.reverting?.value
    }

    func change(_ edit: @escaping @Sendable (inout Transcript) -> Void) async throws {
        try await library.mutateTranscript(for: id, edit)
    }

    /// A speaker gets another name while the page is open, in all lines or only in some.
    func rename(_ speaker: String, to name: String, onlyLines ids: Set<Int>? = nil) async throws {
        let old = try await stored()
        try await change { stored in
            stored = if let ids { stored.assigningSpeaker(name, toSegments: ids) } else { stored.renamingSpeakers([speaker: name]) }
        }
        edits.speakersChanged(from: old, to: try await stored())
    }
}

@Suite("Replacing words in lines")
@MainActor
struct LineReplacingTests {
    private func all(_ query: String, _ replacement: String, in transcript: Transcript) -> [NewWords] {
        TranscriptFind.replacing(.init(query: query), with: replacement, at: nil, in: transcript.segments)
    }

    @Test("Replace All is one step: words, times and translations as on the Mac, and undo and redo bring back all of it")
    func replaceAll() async throws {
        let rig = try await Rig()
        try await rig.mark(1, note: "check this")

        try await rig.edits.replace(all("start", "begin", in: Rig.meeting), all: true)

        let after = try await rig.stored()
        #expect(after.segments.map(\.text) == ["Good morning everyone", "Shall we begin? Yes, let's begin", "First the budget"])
        #expect(after.segments == Rig.meeting.replacingAll("start", with: "begin", foldingAccents: true).segments)
        #expect(after.segments[1].words?.map(\.start) == Rig.meeting.segments[1].words?.map(\.start))
        #expect(after.translation?.segments == [0: "Buongiorno a tutti", 2: "Prima il budget"])
        #expect(try await rig.marks() == LineMarks(favorites: [1], notes: [1: "check this"]))
        #expect(rig.undo.undoActionName == String(localized: "Replace All"))

        await rig.goBack()
        #expect(try await rig.stored() == Rig.meeting)
        #expect(!rig.edits.canUndo)
        await rig.goForward()
        #expect(try await rig.stored() == after)
    }

    @Test("a line left without words goes with its star and note, and comes back with them")
    func emptiedLine() async throws {
        var meeting = Rig.meeting
        meeting.segments[1] = Rig.line(1, "Um", "Anna", breaks: true)
        meeting.segments[2] = Rig.line(2, "First um the budget", "Ben")
        let rig = try await Rig(meeting)
        try await rig.mark(1, note: "who?")

        try await rig.edits.replace(all("um", "", in: meeting), all: true)

        let after = try await rig.stored()
        #expect(after.segments.map(\.text) == ["Good morning everyone", "First the budget"])
        #expect(after.segments[1].words?.map(\.word) == ["First", "the", "budget"])
        #expect(try await rig.marks() == LineMarks())

        await rig.goBack()
        #expect(try await rig.stored() == meeting)
        #expect(try await rig.marks() == LineMarks(favorites: [1], notes: [1: "who?"]))
        await rig.goForward()
        #expect(try await rig.stored() == after)
        #expect(try await rig.marks() == LineMarks())
    }

    @Test("where one line has changed since, no line is replaced, and none goes back")
    func changedUnderneath() async throws {
        let rig = try await Rig()
        let seen = all("the", "a", in: Rig.meeting) + all("morning", "evening", in: Rig.meeting)
        try await rig.change { $0.segments[0].text = "Good morning to everyone" }
        let before = try await rig.stored()
        await #expect(throws: LibraryStore.LibraryError.self) { try await rig.edits.replace(seen, all: true) }
        #expect(try await rig.stored() == before)
        #expect(!rig.edits.canUndo)

        try await rig.edits.replace(all("s", "z", in: before), all: true)
        #expect(try await rig.stored().segments.map(\.text) == ["Good morning to everyone", "zhall we ztart? Yez, let'z ztart", "Firzt the budget"])
        try await rig.change { $0.segments[2].text = "Someone else's words" }
        let changed = try await rig.stored()
        await rig.goBack()
        #expect(try await rig.stored() == changed)
        #expect(rig.edits.failure != nil && !rig.edits.canUndo)
    }

    @Test("single replacements are undone one by one")
    func oneByOne() async throws {
        let rig = try await Rig()
        let search = TranscriptFind.Search(query: "start")
        for _ in 0..<2 {
            let lines = try await rig.stored().segments
            let match = try #require(TranscriptFind.matches(of: search, in: lines).first)
            try await rig.edits.replace(TranscriptFind.replacing(search, with: "go", at: match, in: lines), all: false)
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(try await rig.stored().segments[1].text == "Shall we go? Yes, let's go")
        await rig.goBack()
        #expect(try await rig.stored().segments[1].text == "Shall we go? Yes, let's start")
        await rig.goBack()
        #expect(try await rig.stored() == Rig.meeting)
    }
}

@Suite("Splitting and joining lines")
@MainActor
struct LineReshapeTests {
    private let line = Rig.meeting.segments[1]

    @Test("a split takes its time from the words; star, note and translation stay with the first part, and the second gets its speaker")
    func split() async throws {
        let rig = try await Rig()
        try await rig.mark(1, note: "check this")

        try await rig.edits.split(line, head: "Shall we start?", tail: "Yes, let's start", speaker: "Ben")

        let after = try await rig.stored()
        #expect(after.segments.map(\.text) == ["Good morning everyone", "Shall we start?", "Yes, let's start", "First the budget"])
        let (first, second) = (after.segments[1], after.segments[2])
        #expect(first.start == 10 && first.end == 13 && second.start == 13 && second.end == 19)
        #expect(first.speaker == "Anna" && second.speaker == "Ben")
        #expect(second.words?.map(\.speaker) == ["Ben", "Ben", "Ben"])
        #expect(second.words?.map(\.start) == [13, 14, 15] && second.words?.contains { $0.estimated == true } == false)
        #expect(first.paragraphBreak == true && second.paragraphBreak == nil)
        #expect(after.chapters == Rig.meeting.chapters)
        #expect(after.translation?.segments == [0: "Buongiorno a tutti", first.id: "Cominciamo? Sì, cominciamo", 2: "Prima il budget"])
        #expect(try await rig.marks() == LineMarks(favorites: [first.id], notes: [first.id: "check this"]))
        #expect(rig.undo.undoActionName == String(localized: "Split Line"))

        await rig.goBack()
        #expect(try await rig.stored() == Rig.meeting)
        #expect(try await rig.marks() == LineMarks(favorites: [1], notes: [1: "check this"]))
        await rig.goForward()
        #expect(try await rig.stored() == after)
        #expect(try await rig.marks() == LineMarks(favorites: [first.id], notes: [first.id: "check this"]))
        await rig.goBack()
        #expect(try await rig.stored() == Rig.meeting)
    }

    @Test("the cut may go through a word or through words typed in the sheet; the others keep their times")
    func splitTypedWords() async throws {
        let rig = try await Rig()
        try await rig.edits.split(line, head: "Shall we sta", tail: "rt? Yes, let us start")

        let after = try await rig.stored()
        #expect(after.segments[1].text == "Shall we sta" && after.segments[2].text == "rt? Yes, let us start")
        #expect(after.segments[1].words?.map(\.word) == ["Shall", "we", "sta"])
        #expect(after.segments[1].words?.map(\.start) == [10, 11, 12])
        #expect(after.segments[2].words?.map(\.word) == ["rt?", "Yes,", "let", "us", "start"])
        #expect(after.segments[2].words?[1].start == 13)
        #expect(after.segments[1].end == after.segments[2].start && after.segments[2].start > 12)
        // Its words are others now, so the translation of the old ones goes.
        #expect(after.translation?.segments == [0: "Buongiorno a tutti", 2: "Prima il budget"])

        await rig.goBack()
        #expect(try await rig.stored() == Rig.meeting)
    }

    @Test("a line without word times and one written without spaces split where the cursor stands")
    func splitWithoutWordsOrSpaces() throws {
        let bare = TranscriptSegment(id: 4, start: 0, end: 10, text: "one two three four")
        let halves = try #require([bare].split(at: 0, head: "one two three", tail: "four")).segments
        #expect(halves.map(\.text) == ["one two three", "four"])
        #expect(halves[0].end == halves[1].start && halves[1].start > 5 && halves[1].end == 10)

        let japanese = Rig.line(1, "今日は天気です", nil, words: ["今日", "は", "天気", "です"])
        let parts = try #require([japanese].split(at: 0, head: "今日は", tail: "天気です")).segments
        #expect(parts.map(\.text) == ["今日は", "天気です"])
        #expect(parts[1].start == 12 && parts[1].words?.map(\.word) == ["天気", "です"])
    }

    @Test("the comma or full stop after the cursor stays with the word before it, and a cut at an end is none")
    func cutBesidePunctuation() throws {
        func parts(_ marked: String) -> [String]? {
            let cursor = marked.firstIndex(of: "|")!, text = marked.filter { $0 != "|" }
            let cut = LineCut(text, at: text.index(text.startIndex, offsetBy: marked.distance(from: marked.startIndex, to: cursor)))
            return cut.map { [$0.head, $0.tail] }
        }
        #expect(parts("Yes|, we do.") == ["Yes,", "we do."])
        #expect(parts("“Really?|” she said") == ["“Really?”", "she said"])
        #expect(parts("Hola. |¿Vamos?") == ["Hola.", "¿Vamos?"])
        #expect(parts("今日は|。天気です") == ["今日は。", "天気です"])
        #expect(parts("thank|you") == ["thank", "you"])
        #expect(parts("Yes|.") == nil && parts("| Yes") == nil && parts("Yes |") == nil)
    }

    @Test("undoing a split keeps a name given since, and a star, a note and a translation made since")
    func undoSplitAfterMore() async throws {
        let rig = try await Rig()
        try await rig.edits.split(line, head: "Shall we start?", tail: "Yes, let's start", speaker: "Ben")
        let second = try await rig.stored().segments[2]
        try await rig.mark(second.id, note: "his idea")
        try await rig.change { stored in
            stored = stored.renamingSpeakers(["Anna": "Zoe"])
            stored.translation?.segments[second.id] = "Sì, cominciamo"
        }

        await rig.goBack()

        let back = try await rig.stored()
        #expect(back.segments.map(\.text) == Rig.meeting.segments.map(\.text))
        #expect(back.segments[1].id == 1 && back.segments[1].speaker == "Zoe")
        #expect(back.segments[1].words?.allSatisfy { $0.speaker == "Zoe" } == true)
        #expect(back.translation?.segments[1] == "Cominciamo? Sì, cominciamo Sì, cominciamo")
        #expect(try await rig.marks() == LineMarks(favorites: [1], notes: [1: "his idea"]))
    }

    @Test("a joined line has both texts, all word times and both notes, and undo takes them apart again")
    func join() async throws {
        let rig = try await Rig()
        try await rig.library.setSegmentNote("first", segmentID: 1, for: rig.id)
        try await rig.mark(2, note: "second")

        try await rig.edits.join(Rig.meeting.segments[2], to: line)

        let after = try await rig.stored()
        #expect(after.segments.map(\.id) == [0, 1])
        let joined = after.segments[1]
        #expect(joined.text == "Shall we start? Yes, let's start First the budget")
        #expect(joined.start == 10 && joined.end == 29 && joined.speaker == "Anna")
        #expect(joined.words?.map(\.start) == [10, 11, 12, 13, 14, 15, 20, 21, 22])
        #expect(after.translation?.segments == [0: "Buongiorno a tutti", 1: "Cominciamo? Sì, cominciamo Prima il budget"])
        #expect(try await rig.marks() == LineMarks(favorites: [1], notes: [1: "first\n\nsecond"]))
        #expect(rig.undo.undoActionName == String(localized: "Join Lines"))

        await rig.goBack()
        #expect(try await rig.stored() == Rig.meeting)
        #expect(try await rig.marks() == LineMarks(favorites: [2], notes: [1: "first", 2: "second"]))
        await rig.goForward()
        #expect(try await rig.stored() == after)
        #expect(try await rig.marks() == LineMarks(favorites: [1], notes: [1: "first\n\nsecond"]))
    }

    @Test("lines that are not what the page showed are neither cut nor joined, and nothing is lost")
    func changedUnderneath() async throws {
        let rig = try await Rig()
        try await rig.mark(1, note: "check this")
        try await rig.change { $0.segments[1].text = "Shall we go? Yes, let's go" }
        let before = try await rig.stored()

        await #expect(throws: LibraryStore.LibraryError.self) { try await rig.edits.split(line, head: "Shall we start?", tail: "Yes, let's start") }
        await #expect(throws: LibraryStore.LibraryError.self) { try await rig.edits.join(Rig.meeting.segments[2], to: line) }
        // The two still read the same, but another line stands between them by now.
        await #expect(throws: LibraryStore.LibraryError.self) { try await rig.edits.join(Rig.meeting.segments[2], to: Rig.meeting.segments[0]) }

        #expect(try await rig.stored() == before)
        #expect(try await rig.marks() == LineMarks(favorites: [1], notes: [1: "check this"]))
        #expect(!rig.edits.canUndo)
    }

    @Test("an undo is refused when a part has changed since, and the parts stay as they are")
    func undoAfterAnotherChange() async throws {
        let rig = try await Rig()
        try await rig.edits.split(line, head: "Shall we start?", tail: "Yes, let's start")
        try await rig.change { $0.segments[2].text = "Yes, please" }
        let changed = try await rig.stored()

        await rig.goBack()

        #expect(try await rig.stored() == changed)
        #expect(rig.edits.failure != nil && !rig.edits.canUndo)
    }

    @Test("a split, an edit of its second part and a deletion are undone in turn")
    func severalInTurn() async throws {
        let rig = try await Rig()
        try await rig.edits.split(line, head: "Shall we start?", tail: "Yes, let's start")
        try await Task.sleep(for: .milliseconds(50))
        try await rig.edits.reword(try await rig.stored().segments[2], to: "Yes")
        try await Task.sleep(for: .milliseconds(50))
        try await rig.edits.remove(try await rig.stored().segments[3])
        #expect(try await rig.stored().segments.map(\.text) == ["Good morning everyone", "Shall we start?", "Yes"])

        for _ in 0..<3 { await rig.goBack() }
        #expect(try await rig.stored() == Rig.meeting)
        #expect(rig.edits.failure == nil && !rig.edits.canUndo)
        for _ in 0..<3 { await rig.goForward() }
        #expect(try await rig.stored().segments.map(\.text) == ["Good morning everyone", "Shall we start?", "Yes"])
    }
}

@Suite("Undoing an edit after a speaker got a name")
@MainActor
struct RenamedSpeakerUndoTests {
    private let named = Rig.meeting.renamingSpeakers(["Anna": "Zoe"])

    @Test("a deleted line comes back under the name its speaker got since, and so do its words")
    func deletedLine() async throws {
        let rig = try await Rig()
        try await rig.edits.remove(Rig.meeting.segments[0])
        try await rig.rename("Anna", to: "Zoe")
        await rig.goBack()
        #expect(try await rig.stored() == named)
        await rig.goForward()
        #expect(try await rig.stored().segments == Array(named.segments.dropFirst()))

        try await rig.rename("Zoe", to: "Zoe Conti")
        await rig.goBack()
        #expect(try await rig.stored() == Rig.meeting.renamingSpeakers(["Anna": "Zoe Conti"]))
    }

    @Test("a name given to one turn only is not given to the others")
    func oneTurn() async throws {
        var meeting = Rig.meeting
        meeting.segments.append(Rig.line(3, "And then we go home", "Anna"))
        let rig = try await Rig(meeting)
        try await rig.edits.remove(meeting.segments[0])
        try await rig.rename("Anna", to: "Zoe", onlyLines: [3])
        await rig.goBack()
        #expect(try await rig.stored().segments.map(\.speaker) == ["Anna", "Anna", "Ben", "Zoe"])
    }

    @Test("two speakers who swap names keep them apart")
    func swappedNames() async throws {
        let rig = try await Rig()
        try await rig.edits.remove(Rig.meeting.segments[0])
        let old = try await rig.stored()
        try await rig.change { $0 = $0.renamingSpeakers(["Anna": "Ben", "Ben": "Anna"]) }
        rig.edits.speakersChanged(from: old, to: try await rig.stored())
        await rig.goBack()
        #expect(try await rig.stored().segments.map(\.speaker) == ["Ben", "Ben", "Anna"])
    }

    @Test("new words, a split, a join and Replace All go back and forth under the new names")
    func everyEdit() async throws {
        let line = Rig.meeting.segments[1], last = Rig.meeting.segments[2]
        let changes: [@MainActor (LineEdits) async throws -> Void] = [
            { try await $0.reword(line, to: "Shall we begin?") },
            { try await $0.split(line, head: "Shall we start?", tail: "Yes, let's start", speaker: "Ben") },
            { try await $0.join(last, to: line) },
            { try await $0.replace([NewWords(line: line, text: ""), NewWords(line: last, text: "First a budget")], all: true) },
        ]
        for change in changes {
            let rig = try await Rig()
            try await change(rig.edits)
            let edited = try await rig.stored()
            try await rig.rename("Anna", to: "Zoe")
            await rig.goBack()
            #expect(try await rig.stored() == named)
            await rig.goForward()
            #expect(try await rig.stored() == edited.renamingSpeakers(["Anna": "Zoe"]))
            #expect(rig.edits.failure == nil)
        }
    }

    @Test("a speaker the split brought in comes back by the name they got while it was undone")
    func namedWhileUndone() async throws {
        let rig = try await Rig()
        try await rig.edits.split(Rig.meeting.segments[1], head: "Shall we start?", tail: "Yes, let's start", speaker: "Ben")
        await rig.goBack()
        try await rig.rename("Ben", to: "Carl")
        await rig.goForward()
        #expect(try await rig.stored().uniqueSpeakers == ["Anna", "Carl"])
    }

    @Test("an edit that lands after its page closed is saved and leaves nothing to undo")
    func landsAfterClosing() async throws {
        let rig = try await Rig()
        let first = Task { try await rig.edits.reword(Rig.meeting.segments[0], to: "Good evening") }
        await Task.yield()
        rig.edits.close()
        try await first.value
        try await rig.edits.replace([NewWords(line: Rig.meeting.segments[2], text: "First a budget")], all: true)

        #expect(try await rig.stored().segments.map(\.text) == ["Good evening", "Shall we start? Yes, let's start", "First a budget"])
        #expect(!rig.undo.canUndo && !rig.edits.canUndo && !rig.edits.hasHistory)
    }
}
