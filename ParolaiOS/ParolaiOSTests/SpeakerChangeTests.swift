import Foundation
import Testing
@testable import Parola
import ParolaCore

/// A meeting of three with tasks in its summary, and the names given in it.
@MainActor
private struct Rig {
    let library: LibraryStore
    let id: LibraryEntry.ID
    let undo = UndoManager()
    let edits: LineEdits

    init(_ transcript: Transcript = Rig.meeting) async throws {
        library = LibraryStore(libraryURL: FileManager.default.temporaryDirectory.appendingPathComponent("parola-names-\(UUID().uuidString)", isDirectory: true))
        id = try await library.add(transcript: transcript, audioSource: nil).id
        edits = LineEdits(library: library, entryID: id, undoManager: undo)
    }

    static func line(_ id: Int, _ text: String, _ speaker: String, wordsOf voices: [String]? = nil) -> TranscriptSegment {
        let words = text.split(separator: " ").map(String.init), start = Double(id) * 10
        return TranscriptSegment(id: id, start: start, end: start + 9, text: text, speaker: speaker, words: words.enumerated().map { index, word in
            WordTiming(id: "\(id)-\(index)", word: word, start: start + Double(index), end: start + Double(index) + 0.5, probability: 1, speaker: voices?[index] ?? speaker)
        })
    }

    static let meeting: Transcript = {
        var meeting = Transcript(
            segments: [
                line(0, "Good morning", "Sam Carter"),
                line(1, "The budget is ready", "Giulia Rossi", wordsOf: ["Giulia Rossi", "Giulia Rossi", "Sam Carter", "Giulia Rossi"]),
                line(2, "Send it today", "Sam Carter"),
                line(3, "I will", "Tom"),
                line(4, "Then we are done", "Sam Carter"),
            ],
            language: "en", modelName: "test",
            summary: Summary(text: "A budget", actionItems: ["Sam Carter: send the notes", "Giulia Rossi: send the notes", "Book a room"])
        )
        meeting.actionItems = [ActionItem(id: UUID(), assignee: "Sam Carter", task: "send the notes"), ActionItem(id: UUID(), assignee: "Giulia Rossi", task: "call")]
        return meeting
    }()

    static let merge = ["Sam Carter": "Giulia Rossi"]

    func stored() async throws -> Transcript { try await library.load(id).document.transcript }

    func change(_ edit: @escaping @Sendable (inout Transcript) -> Void) async throws {
        try await library.mutateTranscript(for: id, edit)
    }

    func goBack() async {
        edits.undo()
        await edits.reverting?.value
    }

    func goForward() async {
        edits.redo()
        await edits.reverting?.value
    }

    /// The undo manager takes two edits made in one turn of the run loop for one.
    func pause() async throws { try await Task.sleep(for: .milliseconds(50)) }
}

@Suite("Taking back a name")
@MainActor
struct SpeakerChangeTests {
    @Test("two people made one are two again: lines, words and tasks, and redo makes them one")
    func mergeAndBack() async throws {
        let rig = try await Rig()
        let merged = try await rig.edits.rename(Rig.merge)
        #expect(merged.uniqueSpeakers == ["Giulia Rossi", "Tom"])
        #expect(merged.summary?.actionItems == ["Giulia Rossi: send the notes", "Giulia Rossi: send the notes", "Book a room"])
        #expect(rig.edits.canUndo)

        await rig.goBack()
        #expect(try await rig.stored() == Rig.meeting)
        #expect(!rig.edits.canUndo && rig.edits.failure == nil)

        await rig.goForward()
        #expect(try await rig.stored() == merged)
        await rig.goBack()
        #expect(try await rig.stored() == Rig.meeting)
    }

    @Test("a line deleted before two people became one comes back under its own speaker once they are two again")
    func undoneMergeIsNoNewName() async throws {
        let rig = try await Rig()
        try await rig.edits.remove(Rig.meeting.segments[0])
        try await rig.pause()
        let without = try await rig.stored()
        _ = try await rig.edits.rename(Rig.merge)

        await rig.goBack()
        #expect(try await rig.stored() == without)
        await rig.goBack()
        #expect(try await rig.stored() == Rig.meeting)
        await rig.goForward()
        await rig.goForward()
        #expect(try await rig.stored().segments.map(\.speaker) == ["Giulia Rossi", "Giulia Rossi", "Tom", "Giulia Rossi"])
        #expect(rig.edits.failure == nil)
    }

    @Test("every edit made before or after a merge goes back with it, in turn")
    func editsAroundAMerge() async throws {
        let line = Rig.meeting.segments[2]
        let changes: [@MainActor (LineEdits, Transcript) async throws -> Void] = [
            { try await $0.reword($1.segments[2], to: "Send it tomorrow morning") },
            { try await $0.remove($1.segments[2]) },
            { try await $0.split($1.segments[2], head: "Send it", tail: "today", speaker: "Tom") },
            { try await $0.join($1.segments[2], to: $1.segments[1]) },
            { try await $0.replace([NewWords(line: $1.segments[2], text: "Send them today")], all: true) },
        ]
        #expect(line.speaker == "Sam Carter")
        for change in changes {
            for isBefore in [true, false] {
                let rig = try await Rig()
                if isBefore { try await change(rig.edits, Rig.meeting) } else { _ = try await rig.edits.rename(Rig.merge) }
                try await rig.pause()
                let between = try await rig.stored()
                if isBefore { _ = try await rig.edits.rename(Rig.merge) } else { try await change(rig.edits, between) }
                let after = try await rig.stored()

                await rig.goBack()
                #expect(try await rig.stored() == between)
                await rig.goBack()
                #expect(try await rig.stored() == Rig.meeting)
                await rig.goForward()
                await rig.goForward()
                #expect(try await rig.stored() == after)
                #expect(rig.edits.failure == nil)
            }
        }
    }

    @Test("one turn given to somebody else goes back, and the tasks were never touched")
    func oneTurn() async throws {
        let rig = try await Rig()
        let named = try await rig.edits.nameTurn(at: Rig.meeting.segments[2], "Giulia Rossi")
        #expect(named.segments.map(\.speaker) == ["Sam Carter", "Giulia Rossi", "Giulia Rossi", "Tom", "Sam Carter"])
        #expect(named.summary == Rig.meeting.summary)
        await rig.goBack()
        #expect(try await rig.stored() == Rig.meeting)
        await rig.goForward()
        #expect(try await rig.stored() == named)
    }

    @Test("two who swapped names on the names page swap them back")
    func swap() async throws {
        let rig = try await Rig()
        _ = try await rig.edits.rename(["Sam Carter": "Tom", "Tom": "Sam Carter"])
        await rig.goBack()
        #expect(try await rig.stored() == Rig.meeting)
    }

    @Test("an undo after the lines were written anew touches nothing and says so")
    func writtenAnew() async throws {
        let rig = try await Rig()
        _ = try await rig.edits.rename(Rig.merge)
        try await rig.change { stored in
            for index in stored.segments.indices { stored.segments[index].retext("New words \(index)") }
        }
        let anew = try await rig.stored()
        await rig.goBack()
        #expect(try await rig.stored() == anew)
        #expect(rig.edits.failure != nil && !rig.edits.canUndo && rig.edits.reverts == 1)
    }

    @Test("a line with other words or another speaker by now stays, the others go back, and that is said")
    func someChangedSince() async throws {
        let rig = try await Rig()
        _ = try await rig.edits.rename(Rig.merge)
        try await rig.change { stored in
            stored.segments[0].retext("Good evening")
            stored = stored.assigningSpeaker("Ada", toSegments: [4])
        }
        await rig.goBack()
        let back = try await rig.stored()
        #expect(back.segments.map(\.speaker) == ["Giulia Rossi", "Giulia Rossi", "Sam Carter", "Tom", "Ada"])
        #expect(back.segments[0].text == "Good evening")
        #expect(back.segments[1] == Rig.meeting.segments[1])
        #expect(rig.edits.failure != nil && !rig.edits.canUndo)
    }

    @Test("a summary written since keeps its tasks")
    func newSummary() async throws {
        let rig = try await Rig()
        _ = try await rig.edits.rename(Rig.merge)
        let since = Summary(text: "Another", actionItems: ["Giulia Rossi: send the notes"])
        try await rig.change { $0.summary = since }
        await rig.goBack()
        #expect(try await rig.stored().segments == Rig.meeting.segments)
        #expect(try await rig.stored().summary == since)
        #expect(rig.edits.failure == nil)
    }

    @Test("somebody whose name changed elsewhere since is still told apart from the one they were made one with")
    func renamedElsewhere() async throws {
        let rig = try await Rig()
        _ = try await rig.edits.rename(Rig.merge)
        try await rig.change { $0 = $0.renamingSpeakers(["Giulia Rossi": "Giulia Bianchi"]) }
        await rig.goBack()
        #expect(try await rig.stored() == Rig.meeting.renamingSpeakers(["Giulia Rossi": "Giulia Bianchi"]))
        #expect(rig.edits.failure == nil)
    }

    /// The meeting as the voices were first told apart.
    private static let numbered = Rig.meeting.renamingSpeakers(["Sam Carter": "Speaker 1", "Giulia Rossi": "Speaker 2", "Tom": "Speaker 3"])

    @Test("a name isn't taken back once the voices were looked for again and its number is somebody else's", arguments: [
        // Somebody else is heard first now, so the numbers move on.
        (isOneTurn: false, anew: ["Speaker 1", "Giulia Rossi", "Speaker 2", "Speaker 3", "Speaker 2"]),
        (isOneTurn: true, anew: ["Speaker 2", "Speaker 3", "Speaker 3", "Speaker 1", "Speaker 1"]),
    ])
    func detectedAgain(isOneTurn: Bool, anew: [String]) async throws {
        let rig = try await Rig(Self.numbered)
        if isOneTurn {
            _ = try await rig.edits.nameTurn(at: Self.numbered.segments[2], "Speaker 2")
        } else {
            _ = try await rig.edits.rename(["Speaker 2": "Giulia Rossi"])
        }
        try await rig.change { stored in
            for (id, speaker) in anew.enumerated() { stored = stored.assigningSpeaker(speaker, toSegments: [id]) }
        }
        await rig.goBack()
        #expect(try await rig.stored().segments.map(\.speaker) == anew)
        #expect(rig.edits.failure != nil && !rig.edits.canUndo)
    }

    @Test("a number that went to a part of a line cut since is somebody else's too")
    func detectedInParts() async throws {
        let rig = try await Rig(Self.numbered)
        _ = try await rig.edits.rename(["Speaker 2": "Giulia Rossi"])
        try await rig.change { stored in
            var part = stored.segments[4]
            part.id = 9
            part.start += 2
            part.speaker = "Speaker 2"
            stored.segments.append(part)
        }
        let anew = try await rig.stored()
        await rig.goBack()
        #expect(try await rig.stored() == anew && rig.edits.failure != nil)
    }

    @Test("a name goes back where the voices were looked for again and its number stayed theirs, also with a line more")
    func detectedAgainAlike() async throws {
        let rig = try await Rig(Self.numbered)
        _ = try await rig.edits.nameTurn(at: Self.numbered.segments[2], "Ada")
        try await rig.change { $0 = $0.assigningSpeaker("Speaker 1", toSegments: [3]) }
        await rig.goBack()
        #expect(try await rig.stored().segments.map(\.speaker) == ["Speaker 1", "Speaker 2", "Speaker 1", "Speaker 1", "Speaker 1"])
        #expect(rig.edits.failure == nil)
    }

    @Test("a name in other letters is the speaker of the recording, unless it is only a new spelling of their own")
    func spelling() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-names-\(UUID().uuidString)", isDirectory: true)
        let model = AppModel(libraryURL: folder, defaults: temporaryDefaults())
        let id = try await model.library.add(transcript: Rig.meeting, audioSource: nil).id
        let edits = LineEdits(library: model.library, entryID: id)

        let merged = await model.applySpeakerRenames(["Sam Carter": "giulia rossi "], on: Rig.meeting, entryID: id, by: edits)
        #expect(merged.uniqueSpeakers == ["Giulia Rossi", "Tom"])
        edits.undo()
        await edits.reverting?.value
        #expect(try await model.library.load(id).document.transcript == Rig.meeting)

        let turn = await model.nameTurn(at: Rig.meeting.segments[2], "GIULIA ROSSI", on: Rig.meeting, entryID: id, by: edits)
        #expect(turn.segments[2].speaker == "Giulia Rossi")
        for own in ["tom", " TOM "] {
            let same = await model.nameTurn(at: turn.segments[3], own, on: turn, entryID: id, by: edits)
            #expect(same == turn && model.lastError == nil, "another spelling of the speaker's own name makes no second one")
        }
        let spelled = "Bob"
        let named = await model.applySpeakerRenames(["Tom": spelled], on: turn, entryID: id, by: edits)
        #expect(named.uniqueSpeakers.contains(spelled))
        let respelled = ["Ann Lee", "Bo"].speaker(named: " ann lee")
        #expect(respelled == "Ann Lee")
        #expect(["Speaker 1"].speaker(named: "Speaker 10") == nil)
    }
}
