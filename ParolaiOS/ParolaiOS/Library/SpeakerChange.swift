import Foundation
import ParolaCore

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
    /// The speakers under other names, and those who end up under one name as one. Renames in what the library holds, and returns that.
    func rename(_ names: [String: String]) async throws -> Transcript {
        await reverting?.value
        return try await make { stored in
            let old = stored
            stored = stored.renamingSpeakers(names)
            return SpeakerChange(from: old, to: stored).map(LineChange.speakers)
        }.stored
    }

    /// The one turn the line is part of under another name.
    func nameTurn(at line: TranscriptSegment, _ name: String) async throws -> Transcript {
        await reverting?.value
        let made = try await make { stored in
            guard let label = line.speaker, let held = stored.segments.first(where: { $0.isStill(line) }), held.speaker == label else { return nil }
            let old = stored
            stored = stored.assigningSpeaker(name, toSegments: SpeakerTurns(of: label, in: stored.segments, chapters: []).lines(at: line.id))
            return SpeakerChange(from: old, to: stored).map(LineChange.speakers)
        }
        guard made.change != nil else { throw LibraryStore.LibraryError.staleContent(entryID) }
        return made.stored
    }
}
