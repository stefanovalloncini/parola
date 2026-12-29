import Foundation
import Observation
import ParolaCore
import os

/// A line as an edit found or left it, with its translation in each language the transcript keeps.
struct LineState: Equatable, Sendable {
    var line: TranscriptSegment
    var translations: [String: String] = [:]
}

/// A line taken out of a transcript, with all it takes to put it back.
struct RemovedLine: Equatable, Sendable {
    let state: LineState
    /// The line after it, which takes over its paragraph break.
    let next: TranscriptSegment.ID?
    let nextBreak: Bool?
    var isStarred = false
    var note: String?
}

enum LineChange: Equatable, Sendable {
    case reword(from: LineState, to: LineState)
    case remove(RemovedLine)
    case restore(RemovedLine)
    case reshape(LineReshape)
    /// Found words replaced, in one line or in all of them at once.
    case replace([LineChange], all: Bool)
    case speakers(SpeakerChange)

    var reversed: LineChange {
        switch self {
        case .reword(let old, let new): .reword(from: new, to: old)
        case .remove(let gone): .restore(gone)
        case .restore(let back): .remove(back)
        case .reshape(let reshape): .reshape(reshape.reversed)
        case .replace(let changes, let all): .replace(changes.reversed().map(\.reversed), all: all)
        case .speakers(let change): .speakers(change.reversed)
        }
    }

    var name: String {
        switch self {
        case .reword: String(localized: "Edit Text")
        case .remove, .restore: String(localized: "Delete Line")
        case .reshape(let reshape): reshape.name
        case .replace(_, let all): all ? String(localized: "Replace All") : String(localized: "Replace")
        case .speakers: String(localized: "Rename Speaker")
        }
    }

    /// The same change among speakers who go by other names by now.
    func renamingSpeakers(_ names: [String: String]) -> LineChange {
        func renamed(_ state: LineState) -> LineState {
            var state = state
            state.line = Transcript(segments: [state.line], language: "", modelName: "").renamingSpeakers(names).segments[0]
            return state
        }
        func renamed(_ line: RemovedLine) -> RemovedLine {
            RemovedLine(state: renamed(line.state), next: line.next, nextBreak: line.nextBreak, isStarred: line.isStarred, note: line.note)
        }
        return switch self {
        case .reword(let old, let new): .reword(from: renamed(old), to: renamed(new))
        case .remove(let gone): .remove(renamed(gone))
        case .restore(let back): .restore(renamed(back))
        case .reshape(let reshape):
            .reshape(LineReshape(
                kind: reshape.kind, old: reshape.old.map(renamed), new: reshape.new.map(renamed),
                oldMarks: reshape.oldMarks, newMarks: reshape.newMarks
            ))
        case .replace(let changes, let all): .replace(changes.map { $0.renamingSpeakers(names) }, all: all)
        case .speakers(let change): .speakers(change.renamingSpeakers(names))
        }
    }
}

/// The edits a person makes to the lines of an open transcript and to the names in it. Each goes into what the library holds now, and only where the line still says what it said when the edit was opened: anything else is refused, so neither side's words are lost.
@MainActor
@Observable
final class LineEdits {
    /// For the menu; a shake goes to the undo manager by itself.
    private(set) var canUndo = false
    /// Whether there is something to undo or to redo.
    private(set) var hasHistory = false
    /// What a menu calls the next step back and the next one forward; nil where there is none.
    private(set) var undoTitle: String?
    private(set) var redoTitle: String?
    /// Goes up with each edit that was undone or redone, or could not be.
    private(set) var reverts = 0
    /// Why the last one could not be.
    private(set) var failure: (any Error)?
    /// The note deleted last, as long as that is what an undo takes back.
    private(set) var deletedNote: TakeNote?
    @ObservationIgnored let library: LibraryStore
    @ObservationIgnored let entryID: LibraryEntry.ID
    /// Its own: in the window's, what was typed in a field that is gone would be undone first, and nothing be seen of it.
    @ObservationIgnored let undoManager: UndoManager
    @ObservationIgnored private(set) var reverting: Task<Void, Never>?
    @ObservationIgnored private var depth = 0
    /// The names speakers got since the first of these edits other than by one of them, in the order they got them.
    @ObservationIgnored private var renames: [[String: String]] = []
    /// What the library held after the last of these edits. A speaker who goes by another name there got it elsewhere: an undone name is no new one.
    @ObservationIgnored private var left: Transcript?
    @ObservationIgnored private var writing: Task<Void, Never>?
    @ObservationIgnored private var isClosed = false

    init(library: LibraryStore, entryID: LibraryEntry.ID, undoManager: UndoManager = UndoManager()) {
        self.library = library
        self.entryID = entryID
        self.undoManager = undoManager
    }

    /// The line with new words, timed the way the Mac times an edited line.
    func reword(_ line: TranscriptSegment, to text: String) async throws {
        await reverting?.value
        try await change { $0.reword(line, to: text) }
    }

    /// The line goes, with its star and its note.
    func remove(_ line: TranscriptSegment) async throws {
        await reverting?.value
        let entry = try await library.load(entryID).entry
        let isStarred = entry.manifest.favoriteSegments.contains(line.id)
        let note = entry.segmentNotes[String(line.id)]
        let change = try await change { stored in
            guard var gone = stored.remove(line) else { return nil }
            gone.isStarred = isStarred
            gone.note = note
            return .remove(gone)
        }
        // The line is gone by now: a mark that stays behind names nothing.
        try? await moveMarks(of: change)
    }

    /// The page's notes are undone in turn with its lines.
    func deleteNote(_ id: TakeNote.ID, from draft: NotesDraft) {
        guard let note = draft.pad.lines.first(where: { $0.id == id }) else { return }
        draft.delete(id)
        guard note.text.contains(where: { !$0.isWhitespace }) else { return }
        register(named: String(localized: "Delete Note")) { edits in
            let id = draft.restore(note)
            edits.register(named: String(localized: "Delete Note")) { $0.deleteNote(id, from: draft) }
        }
        if !isClosed { deletedNote = note }
    }

    /// The message is gone; the page's Undo stays.
    func dismissDeletedNote() { deletedNote = nil }

    func undo() { if undoManager.canUndo { undoManager.undo() } }

    func redo() { if undoManager.canRedo { undoManager.redo() } }

    /// A step belongs to its manager once the event it was made in is over.
    private func nameSteps() {
        Task {
            undoTitle = undoManager.canUndo ? undoManager.undoMenuItemTitle : nil
            redoTitle = undoManager.canRedo ? undoManager.redoMenuItemTitle : nil
        }
    }

    /// The lines are not the ones these edits were made to any more.
    func forget() {
        undoManager.removeAllActions(withTarget: self)
        deletedNote = nil
        renames = []
        left = nil
        depth = 0
        canUndo = false
        hasHistory = false
        nameSteps()
    }

    /// The page is gone. An edit still on its way is saved, but no page is left to undo it on.
    func close() {
        forget()
        isClosed = true
    }

    private func register(_ change: LineChange) {
        let known = renames.count
        register(named: change.name) { edits in edits.revert(edits.renames.dropFirst(known).reduce(change) { $0.renamingSpeakers($1) }) }
    }

    private func register(named name: String, _ takeBack: @escaping @MainActor (LineEdits) -> Void) {
        guard !isClosed else { return }
        undoManager.registerUndo(withTarget: self) { edits in MainActor.assumeIsolated { takeBack(edits) } }
        undoManager.setActionName(name)
        deletedNote = nil
        depth += undoManager.isUndoing ? -1 : 1
        canUndo = depth > 0
        hasHistory = true
        nameSteps()
    }

    private func revert(_ change: LineChange) {
        let back = change.reversed, known = renames.count
        // While the undo manager is undoing, this is what a redo takes back.
        register(back)
        let earlier = reverting
        reverting = Task {
            await earlier?.value
            let isPartial = OSAllocatedUnfairLock(initialState: false)
            do {
                let made = try await write { stored, names in
                    let back = names.dropFirst(known).reduce(back) { $0.renamingSpeakers($1) }
                    guard case .speakers(let speakers) = back else { return stored.make(back) ? back : nil }
                    let others = speakers.make(in: &stored)
                    isPartial.withLock { $0 = others > 0 }
                    return others < speakers.lines.count ? back : nil
                }
                guard let change = made.change else { throw LibraryStore.LibraryError.staleContent(entryID) }
                try await moveMarks(of: change)
                if isPartial.withLock(\.self) {
                    throw PresentedFailure(message: String(localized: "Some lines have changed since then and stay as they are."))
                }
                failure = nil
            } catch {
                forget()
                failure = error
            }
            reverts += 1
        }
    }

    /// Makes an edit that can be undone, or refuses it where `edit` returns nil.
    @discardableResult
    func change(_ edit: @escaping @Sendable (inout Transcript) -> LineChange?) async throws -> LineChange {
        guard let change = try await make(edit).change else { throw LibraryStore.LibraryError.staleContent(entryID) }
        return change
    }

    /// The same where there may be nothing to change.
    func make(_ edit: @escaping @Sendable (inout Transcript) -> LineChange?) async throws -> (change: LineChange?, stored: Transcript) {
        try await write(canBeUndone: true) { stored, _ in edit(&stored) }
    }

    /// Writes what `edit` makes of the transcript, or nothing at all when it returns nil. It gets the names given elsewhere, up to this moment.
    private func write(
        canBeUndone: Bool = false, _ edit: @escaping @Sendable (inout Transcript, [[String: String]]) -> LineChange?
    ) async throws -> (change: LineChange?, stored: Transcript) {
        let earlier = writing
        let task = Task {
            await earlier?.value
            let made = OSAllocatedUnfairLock<(change: LineChange, renames: [[String: String]])?>(initialState: nil)
            let stored = try await library.mutateTranscript(for: entryID) { [left, renames] stored in
                let names = left.map { stored.newNames(since: $0) } ?? [:]
                let known = names.isEmpty ? renames : renames + [names]
                var edited = stored
                guard let change = edit(&edited, known) else { return }
                stored = edited
                made.withLock { $0 = (change, known) }
            }
            guard let made = made.withLock(\.self) else { return (change: LineChange?.none, stored: stored) }
            renames = made.renames
            left = stored
            if canBeUndone { register(made.change) }
            return (made.change, stored)
        }
        writing = Task { _ = await task.result }
        return try await task.value
    }

    func moveMarks(of change: LineChange) async throws {
        let (line, stays): (RemovedLine, Bool)
        switch change {
        case .reword, .speakers: return
        case .remove(let gone): (line, stays) = (gone, false)
        case .restore(let back): (line, stays) = (back, true)
        case .reshape(let reshape): return try await moveMarks(of: reshape)
        case .replace(let changes, _):
            for change in changes { try await moveMarks(of: change) }
            return
        }
        let id = line.state.line.id
        if line.isStarred { try await library.setSegmentFavorite(stays, segmentID: id, for: entryID) }
        if let note = line.note { try await library.setSegmentNote(stays ? note : nil, segmentID: id, for: entryID) }
    }
}

extension TranscriptSegment {
    /// Whether this is `line` with the words it was seen with.
    func isStill(_ line: TranscriptSegment) -> Bool {
        id == line.id && text == line.text && start == line.start
    }
}

extension Transcript {
    /// The new name of each speaker of `old` whose lines are all under that one name by now, as far as they are still there.
    fileprivate func newNames(since old: Transcript) -> [String: String] {
        let now = Dictionary(segments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var names: [String: Set<String?>] = [:]
        for line in old.segments {
            guard let speaker = line.speaker, let same = now[line.id], same.start == line.start else { continue }
            names[speaker, default: []].insert(same.speaker)
        }
        return names.compactMapValues { $0.count == 1 ? $0.first ?? nil : nil }.filter { $0.key != $0.value }
    }

    func position(of line: TranscriptSegment) -> Int? {
        segments.firstIndex { $0.isStill(line) }
    }

    func state(at index: Int) -> LineState {
        let id = segments[index].id
        let kept = translations.compactMap { translation in translation.segments[id].map { (translation.targetLanguage, $0) } }
        return LineState(line: segments[index], translations: Dictionary(kept, uniquingKeysWith: { first, _ in first }))
    }

    mutating func setTranslations(_ kept: [String: String], of id: TranscriptSegment.ID) {
        if let language = translation?.targetLanguage { translation?.segments[id] = kept[language] }
        for index in otherTranslations?.indices ?? 0..<0 {
            guard let language = otherTranslations?[index].targetLanguage else { continue }
            otherTranslations?[index].segments[id] = kept[language]
        }
    }

    mutating func reword(_ line: TranscriptSegment, to text: String) -> LineChange? {
        guard let index = position(of: line), let edited = rewording(line.id, to: text) else { return nil }
        let before = state(at: index)
        self = edited
        return .reword(from: before, to: state(at: index))
    }

    mutating func remove(_ line: TranscriptSegment) -> RemovedLine? {
        guard let index = position(of: line), let removal = SegmentSurgery.delete(segments: segments, id: line.id) else { return nil }
        let next = segments.indices.contains(index + 1) ? segments[index + 1] : nil
        let gone = RemovedLine(state: state(at: index), next: next?.id, nextBreak: next?.paragraphBreak)
        segments = removal.segments
        setTranslations([:], of: line.id)
        return gone
    }

    /// Makes a change that was made or undone before; false where the lines are not what it left, and then this copy may be half changed.
    mutating func make(_ change: LineChange) -> Bool {
        switch change {
        case .reword(let old, let new):
            guard let index = position(of: old.line) else { return false }
            segments[index].retext(new.line.text)
            // A speaker named since stands in every word, so those times are worked out again.
            if segments[index].speaker == new.line.speaker { segments[index].words = new.line.words }
            setTranslations(new.translations, of: new.line.id)
        case .remove(let gone):
            return remove(gone.state.line) != nil
        case .restore(let back):
            let line = back.state.line
            guard !segments.contains(where: { $0.id == line.id }) else { return false }
            if let next = segments.firstIndex(where: { $0.id == back.next }) {
                segments[next].paragraphBreak = back.nextBreak
                segments.insert(line, at: next)
            } else {
                segments.insert(line, at: segments.firstIndex { $0.start > line.start } ?? segments.endIndex)
            }
            setTranslations(back.state.translations, of: line.id)
        case .reshape(let reshape):
            return make(reshape)
        case .replace(let changes, _):
            return changes.allSatisfy { make($0) }
        case .speakers(let change):
            return change.make(in: &self) == 0
        }
        return true
    }
}
