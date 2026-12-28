import Foundation
import ParolaCore

/// The stars and the notes of some lines.
struct LineMarks: Equatable, Sendable {
    var favorites: Set<TranscriptSegment.ID> = []
    var notes: [TranscriptSegment.ID: String] = [:]

    init(favorites: Set<TranscriptSegment.ID> = [], notes: [TranscriptSegment.ID: String] = [:]) {
        self.favorites = favorites
        self.notes = notes
    }

    init(of ids: [TranscriptSegment.ID], in entry: LibraryEntry) {
        favorites = Set(ids).intersection(entry.manifest.favoriteSegments)
        for id in ids { notes[id] = entry.segmentNotes[String(id)] }
    }

    func moved(by remap: SegmentRemap) -> LineMarks {
        LineMarks(favorites: remap.favorites(favorites), notes: remap.notes(notes))
    }

    /// All of them on one line, the notes in the order of `ids`.
    func gathered(on id: TranscriptSegment.ID, from ids: [TranscriptSegment.ID]) -> LineMarks {
        let note = ids.compactMap { notes[$0] }.joined(separator: "\n\n")
        return LineMarks(favorites: favorites.isEmpty ? [] : [id], notes: note.isEmpty ? [:] : [id: note])
    }
}

/// Lines next to each other and the ones that took their place: one cut in two, or two made one.
struct LineReshape: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case split, join }

    let kind: Kind
    let old: [LineState]
    let new: [LineState]
    let oldMarks: LineMarks
    let newMarks: LineMarks

    var reversed: LineReshape {
        LineReshape(kind: kind, old: new, new: old, oldMarks: newMarks, newMarks: oldMarks)
    }

    var name: String {
        switch kind {
        case .split: String(localized: "Split Line")
        case .join: String(localized: "Join Lines")
        }
    }

    /// The new lines, as `now` has the old ones: under the names their speakers have got since, and with a translation made since on the first of them.
    func arriving(over now: [LineState]) -> [LineState] {
        func speaker(_ label: String?) -> String? {
            guard let index = old.firstIndex(where: { $0.line.speaker == label }) else { return label }
            return now[index].line.speaker
        }
        var lines = new
        for index in lines.indices {
            lines[index].line.speaker = speaker(new[index].line.speaker)
            lines[index].line.words = new[index].line.words?.map { word in
                guard word.speaker != nil else { return word }
                var word = word
                word.speaker = speaker(word.speaker)
                return word
            }
        }
        for language in Set((old + now).flatMap(\.translations.keys)) {
            let shown = now.map { $0.translations[language] }
            guard shown != old.map({ $0.translations[language] }) else { continue }
            for index in lines.indices { lines[index].translations[language] = nil }
            let text = ScriptSpacing.joined(shown.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) })
            if !text.isEmpty { lines[0].translations[language] = text }
        }
        return lines
    }
}

extension LineEdits {
    /// The line in two, where `head` ends and `tail` begins; with a `speaker`, the second part is theirs. The first keeps the star, the note and the translation, as on the Mac.
    func split(_ line: TranscriptSegment, head: String, tail: String, speaker: String? = nil) async throws {
        try await reshape(.split, [line]) { $0.split(at: $1, head: head, tail: tail, speaker: speaker) }
    }

    /// The line goes on in the one above it, under that one's speaker.
    func join(_ line: TranscriptSegment, to above: TranscriptSegment) async throws {
        try await reshape(.join, [above, line]) { $0.joinWithNext(at: $1) }
    }

    private func reshape(
        _ kind: LineReshape.Kind, _ lines: [TranscriptSegment], _ edit: @Sendable (inout Transcript, Int) -> SegmentRemap?
    ) async throws {
        await reverting?.value
        let marks = LineMarks(of: lines.map(\.id), in: try await library.load(entryID).entry)
        let change = try await write { stored in
            guard let place = stored.place(of: lines) else { return nil }
            let old = place.map { stored.state(at: $0) }, count = stored.segments.count
            guard let remap = edit(&stored, place.lowerBound) else { return nil }
            let new = (place.lowerBound..<place.upperBound + stored.segments.count - count).map { stored.state(at: $0) }
            return .reshape(LineReshape(kind: kind, old: old, new: new, oldMarks: marks, newMarks: marks.moved(by: remap)))
        }
        register(change)
        try? await moveMarks(of: change)
    }

    /// Marks made on the old lines since go to the first of the new ones.
    func moveMarks(of reshape: LineReshape) async throws {
        let entry = try await library.load(entryID).entry
        let old = reshape.old.map(\.line.id), new = reshape.new.map(\.line.id)
        let now = LineMarks(of: old, in: entry), there = LineMarks(of: new.filter { !old.contains($0) }, in: entry)
        let wanted = now == reshape.oldMarks ? reshape.newMarks : now.gathered(on: new[0], from: old)
        for id in Set(old + new) {
            let isStarred = wanted.favorites.contains(id) || there.favorites.contains(id)
            if isStarred != entry.manifest.favoriteSegments.contains(id) {
                try await library.setSegmentFavorite(isStarred, segmentID: id, for: entryID)
            }
            let note = wanted.notes[id] ?? there.notes[id]
            if note != entry.segmentNotes[String(id)] { try await library.setSegmentNote(note, segmentID: id, for: entryID) }
        }
    }
}

extension Transcript {
    /// Where `lines` stand, one after the other and with the words they were seen with.
    fileprivate func place(of lines: [TranscriptSegment]) -> Range<Int>? {
        guard let first = lines.first, let start = position(of: first), start + lines.count <= segments.count else { return nil }
        let place = start..<start + lines.count
        return zip(segments[place], lines).allSatisfy { $0.isStill($1) } ? place : nil
    }

    fileprivate mutating func split(at index: Int, head: String, tail: String, speaker: String?) -> SegmentRemap? {
        let line = segments[index]
        guard let made = segments.split(at: index, head: head, tail: tail) else { return nil }
        segments = made.segments
        updateTranslations { made.remap.translation($0) ?? $0 }
        if !line.says(head, tail) { setTranslations([:], of: made.firstID) }
        if let speaker { self = assigningSpeaker(speaker, toSegments: [made.secondID]) }
        return made.remap
    }

    fileprivate mutating func joinWithNext(at index: Int) -> SegmentRemap? {
        guard let made = SegmentSurgery.mergeWithNext(segments: segments, id: segments[index].id) else { return nil }
        segments = made.segments
        updateTranslations { made.remap.translation($0) ?? $0 }
        return made.remap
    }

    mutating func make(_ reshape: LineReshape) -> Bool {
        guard let place = place(of: reshape.old.map(\.line)) else { return false }
        let old = reshape.old.map(\.line.id)
        let others = Set(segments.map(\.id)).subtracting(old)
        guard others.isDisjoint(with: reshape.new.map(\.line.id)) else { return false }
        let lines = reshape.arriving(over: place.map { state(at: $0) })
        segments.replaceSubrange(place, with: lines.map(\.line))
        for id in old { setTranslations([:], of: id) }
        for line in lines { setTranslations(line.translations, of: line.line.id) }
        return true
    }
}

extension [TranscriptSegment] {
    /// The line at `index` in two. Its words keep their times; one that was typed since, or that the cut goes through, gets its share of the time around it.
    func split(at index: Int, head: String, tail: String) -> SegmentSurgery.Split? {
        guard !head.isEmpty, !tail.isEmpty else { return nil }
        var lines = self
        let id = lines[index].id
        var made: SegmentSurgery.Split?
        if lines[index].words?.isEmpty == false {
            var word = lines[index].firstWord(after: head, before: tail)
            if word == nil {
                lines[index].retext(head + " " + tail)
                word = head.split(whereSeparator: \.isWhitespace).count
            }
            made = word.flatMap { SegmentSurgery.split(segments: lines, id: id, atWordIndex: $0) }
        } else {
            lines[index].text = head + " " + tail
            made = SegmentSurgery.split(segments: lines, id: id, atFraction: Double(head.count) / Double(lines[index].text.count))
        }
        made?.segments[index].text = head
        made?.segments[index + 1].text = tail
        return made
    }
}

private extension TranscriptSegment {
    /// Whether the line's text is these two parts, with or without a space between them.
    func says(_ head: String, _ tail: String) -> Bool {
        let text = text.singleSpaced
        return text == (head + " " + tail).singleSpaced || text == (head + tail).singleSpaced
    }

    /// The word `tail` begins with, while the line says just these two parts and the cut is between two of its words.
    func firstWord(after head: String, before tail: String) -> Int? {
        guard let words, says(head, tail), words.map(\.word.withoutSpaces).joined() == text.withoutSpaces else { return nil }
        let cut = head.withoutSpaces.unicodeScalars.count
        var read = 0
        for (index, word) in words.enumerated() where read <= cut {
            if index > 0, read == cut { return index }
            read += word.word.withoutSpaces.unicodeScalars.count
        }
        return nil
    }
}

extension String {
    var singleSpaced: String { split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    fileprivate var withoutSpaces: String { String(unicodeScalars.filter { !$0.properties.isWhitespace }) }
}
