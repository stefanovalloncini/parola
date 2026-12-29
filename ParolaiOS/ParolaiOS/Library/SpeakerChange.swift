import Foundation
import ParolaCore
import os

/// Who said some lines and whose some tasks are, before and after somebody got another name.
struct SpeakerChange: Equatable, Sendable {
    struct Line: Equatable, Sendable {
        var old: TranscriptSegment
        var new: TranscriptSegment
    }

    /// A task of the summary, by its place there, with the owner it opens with.
    struct SummaryTask: Equatable, Sendable {
        let place: Int
        var old: String
        var new: String
    }

    struct Item: Equatable, Sendable {
        let id: ActionItem.ID
        var old: String?
        var new: String?
    }

    private(set) var lines: [Line]
    /// The summary the tasks are part of. One written since is another.
    private let summary: String?
    private var tasks: [SummaryTask]
    private var items: [Item]

    /// Nil where both have the same speakers.
    init?(from old: Transcript, to new: Transcript) {
        lines = zip(old.segments, new.segments).filter { $0 != $1 }.map(Line.init)
        guard !lines.isEmpty else { return nil }
        summary = old.summary?.text
        tasks = zip(old.summary?.actionItems ?? [], new.summary?.actionItems ?? []).enumerated()
            .filter { $1.0 != $1.1 }.map { SummaryTask(place: $0, old: $1.0, new: $1.1) }
        items = zip(old.actionItems ?? [], new.actionItems ?? []).filter { $0 != $1 }.map { Item(id: $0.id, old: $0.assignee, new: $1.assignee) }
    }

    var reversed: SpeakerChange {
        var back = self
        back.lines = lines.map { Line(old: $0.new, new: $0.old) }
        back.tasks = tasks.map { SummaryTask(place: $0.place, old: $0.new, new: $0.old) }
        back.items = items.map { Item(id: $0.id, old: $0.new, new: $0.old) }
        return back
    }

    /// The names the change puts on lines that had others.
    var given: Set<String> {
        Set(lines.flatMap { zip($0.old.voices, $0.new.voices).filter { $0 != $1 }.compactMap(\.1) })
    }

    /// The same change among speakers who go by other names by now.
    func renamingSpeakers(_ names: [String: String]) -> SpeakerChange {
        func renamed(_ line: TranscriptSegment) -> TranscriptSegment {
            Transcript(segments: [line], language: "", modelName: "").renamingSpeakers(names).segments[0]
        }
        func renamed(_ task: String) -> String {
            Summary(text: "", actionItems: [task]).renamingOwners(names).actionItems[0]
        }
        func renamed(_ owner: String?) -> String? { owner.map { names[$0] ?? $0 } }
        var change = self
        change.lines = lines.map { Line(old: renamed($0.old), new: renamed($0.new)) }
        change.tasks = tasks.map { SummaryTask(place: $0.place, old: renamed($0.old), new: renamed($0.new)) }
        change.items = items.map { Item(id: $0.id, old: renamed($0.old), new: renamed($0.new)) }
        return change
    }

    /// Gives the lines and tasks that are still as the change found them to whom it gave them, and returns how many lines are others by now.
    func make(in transcript: inout Transcript) -> Int {
        let places = Dictionary(transcript.segments.indices.map { (transcript.segments[$0].id, $0) }, uniquingKeysWith: { first, _ in first })
        var others = 0
        for line in lines {
            guard let place = places[line.old.id], transcript.segments[place].isStill(line.old),
                  transcript.segments[place].voices == line.old.voices else {
                others += 1
                continue
            }
            transcript.segments[place].voices = line.new.voices
        }
        guard others < lines.count else { return others }
        if transcript.summary?.text == summary {
            for task in tasks where transcript.summary?.actionItems.indices.contains(task.place) == true && transcript.summary?.actionItems[task.place] == task.old {
                transcript.summary?.actionItems[task.place] = task.new
            }
        }
        transcript.actionItems = transcript.actionItems?.map { item in
            guard let owned = items.first(where: { $0.id == item.id }), item.assignee == owned.old else { return item }
            return ActionItem(id: item.id, assignee: owned.new, task: item.task, dueDate: item.dueDate)
        }
        return others
    }
}

/// What became of the speakers between two edits, other than by one of them, as when the voices were looked for again.
struct SpeakersElsewhere: Equatable, Sendable {
    /// The name all lines of a speaker go by now, as far as they are still there. One whose lines went to several isn't in it.
    let names: [String: String]
    /// The names that lines of somebody else, or of nobody, got.
    let taken: Set<String>

    /// Nil where everybody still says their lines.
    init?(from old: Transcript, to new: Transcript) {
        let now = Dictionary(new.segments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let before = Dictionary(old.segments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var names: [String: Set<String?>] = [:]
        for line in old.segments {
            guard let speaker = line.speaker, let same = now[line.id], same.start == line.start else { continue }
            names[speaker, default: []].insert(same.speaker)
        }
        self.names = names.compactMapValues { $0.count == 1 ? $0.first ?? nil : nil }
        taken = Set(new.segments.compactMap { line in
            let same = before[line.id].flatMap { $0.start == line.start ? $0 : nil }
            // A line that was cut has a part under a new number.
            let was = same ?? old.segments.last { $0.start <= line.start }
            return line.speaker == was?.speaker ? nil : line.speaker
        })
        if taken.isEmpty { return nil }
    }
}

extension LineChange {
    /// The same change among speakers who go by other names by now. Nil where a name it gives back is somebody else's since: two people would become one.
    func following(_ elsewhere: ArraySlice<SpeakersElsewhere>) -> LineChange? {
        var change = self
        for since in elsewhere {
            if case .speakers(let speakers) = change, speakers.given.contains(where: { since.names[$0] == nil && since.taken.contains($0) }) { return nil }
            change = change.renamingSpeakers(since.names)
        }
        return change
    }
}

private extension TranscriptSegment {
    /// Who says the line, and who each of its words.
    var voices: [String?] {
        get { [speaker] + (words ?? []).map(\.speaker) }
        set {
            speaker = newValue[0]
            for (index, voice) in newValue.dropFirst().enumerated() { words?[index].speaker = voice }
        }
    }
}

extension LineEdits {
    /// The names were meant for other voices than those that go by these labels now.
    struct OtherVoices: Error {
        let stored: Transcript
    }

    /// The speakers under other names, and those who end up under one name as one. Renames in what the library holds, and returns that.
    /// With what the person `seen` when they gave the names, only where each label still stands for the same voice.
    func rename(_ names: [String: String], seen: Transcript? = nil) async throws -> Transcript {
        await reverting?.value
        let areOthers = OSAllocatedUnfairLock(initialState: false)
        let made = try await make { stored in
            if let seen, !stored.hasVoices(of: seen, named: Set(names.keys).union(names.values)) {
                areOthers.withLock { $0 = true }
                return nil
            }
            let old = stored
            stored = stored.renamingSpeakers(names)
            return SpeakerChange(from: old, to: stored).map(LineChange.speakers)
        }
        if areOthers.withLock(\.self) { throw OtherVoices(stored: made.stored) }
        return made.stored
    }

    /// The one turn the line is part of under another name.
    func nameTurn(at line: TranscriptSegment, _ name: String, seen: Transcript? = nil) async throws -> Transcript {
        await reverting?.value
        let made = try await make { stored in
            guard let label = line.speaker, let held = stored.segments.first(where: { $0.isStill(line) }), held.speaker == label,
                  seen.map({ stored.hasVoices(of: $0, named: [name]) }) ?? true else { return nil }
            let old = stored
            stored = stored.assigningSpeaker(name, toSegments: SpeakerTurns(of: label, in: stored.segments, chapters: []).lines(at: line.id))
            return SpeakerChange(from: old, to: stored).map(LineChange.speakers)
        }
        guard made.change != nil else { throw LibraryStore.LibraryError.staleContent(entryID) }
        return made.stored
    }
}
