import Foundation
import ParolaCore

/// The voices found in a recording, put on its transcript as the library holds it by then.
struct SpeakerLabels: Sendable {
    /// The transcript the voices were looked for in.
    let asked: Transcript
    /// The same one with their labels, and its lines cut where the voice changes.
    let heard: Transcript
    /// Somebody said how many people there are, so each of them counts.
    var isCountGiven = false

    /// How long each voice speaks.
    private var seconds: [String: Double] {
        heard.segments.reduce(into: [:]) { seconds, line in
            if let voice = Self.voice(of: line) { seconds[voice, default: 0] += line.duration }
        }
    }

    var voices: Int { seconds.count }

    /// The diarizer now and then hears somebody else for a few seconds in half an hour of one person.
    var isOneVoice: Bool {
        let seconds = seconds
        guard seconds.count > 1, let longest = seconds.values.max() else { return true }
        return !isCountGiven && longest > 0.99 * seconds.values.reduce(0, +)
    }

    /// The words stay as they are stored. A name somebody gave stays on the lines that got it since, and on the voice that speaks most
    /// of its lines. One voice alone gets no label.
    func fitted(to stored: Transcript) -> Transcript {
        guard !isOneVoice else { return withoutVoice(stored) }
        let before = Dictionary(asked.segments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let lines = zip(stored.segments, parts(of: stored, before: before)).map { line, parts in
            let isNamed = line.speaker.map { LibraryPeople.isGiven($0) && before[line.id]?.speaker != $0 } ?? false
            return Line(stored: line, parts: parts, isNamed: isNamed)
        }
        let names = names(on: lines)
        var next = (stored.segments.map(\.id).max() ?? -1) + 1
        var labelled = heard
        labelled.segments = lines.filter { !$0.isNamed }.flatMap { line in
            line.parts.enumerated().map { index, part in
                var part = part
                if index == 0 {
                    part.id = line.stored.id
                } else {
                    part.id = next
                    next += 1
                }
                // Words no voice was heard near keep the name they have; an old number would point at somebody else.
                let label = Self.voice(of: part).map { names[$0] ?? $0 } ?? line.stored.speaker.flatMap { LibraryPeople.isGiven($0) ? $0 : nil }
                part.speaker = label
                part.words = part.words?.map { word in
                    var word = word
                    word.speaker = label
                    return word
                }
                return part
            }
        }
        return stored.takingSpeakers(from: labelled)
    }

    private struct Line {
        let stored: TranscriptSegment
        let parts: [TranscriptSegment]
        /// Somebody gave it its name since the voices were looked for.
        let isNamed: Bool
    }

    private static func voice(of line: TranscriptSegment) -> String? {
        line.speaker.flatMap { $0.isEmpty || $0 == "Unknown" ? nil : $0 }
    }

    /// Numbers alone say nothing about one voice; names were given by somebody who knows.
    private func withoutVoice(_ stored: Transcript) -> Transcript {
        guard !stored.uniqueSpeakers.contains(where: LibraryPeople.isGiven) else { return stored }
        var bare = stored
        bare.speakersSkipped = nil
        for index in bare.segments.indices {
            bare.segments[index].speaker = nil
            for word in (bare.segments[index].words ?? []).indices { bare.segments[index].words?[word].speaker = nil }
        }
        return bare
    }

    /// A line cut or joined since, and one whose translation would be torn, go whole to the voice heard longest in their time.
    private func parts(of stored: Transcript, before: [TranscriptSegment.ID: TranscriptSegment]) -> [[TranscriptSegment]] {
        var parts: [TranscriptSegment.ID: [TranscriptSegment]] = [:]
        var line: TranscriptSegment.ID?
        for part in heard.segments {
            if before[part.id] != nil { line = part.id }
            if let line { parts[line, default: []].append(part) }
        }
        return stored.segments.map { line in
            let isInPlace = before[line.id].map { $0.start == line.start && $0.end == line.end } ?? false
            let isTranslated = stored.translations.contains { $0.segments[line.id] != nil }
            if isInPlace, let found = parts[line.id], found.count == 1 || !isTranslated { return found }
            var whole = line
            whole.speaker = longestVoice(from: line.start, to: line.end)
            return [whole]
        }
    }

    private func longestVoice(from start: Double, to end: Double) -> String? {
        var seconds: [String: Double] = [:]
        for part in heard.segments where part.start < end && part.end > start {
            if let voice = Self.voice(of: part) { seconds[voice, default: 0] += min(part.end, end) - max(part.start, start) }
        }
        return seconds.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    /// Which voice goes by which name: the one that speaks most of the name's lines, if at least half of what it says was said under it.
    private func names(on lines: [Line]) -> [String: String] {
        var spoken: [String: Double] = [:]
        var shared: [String: [String: Double]] = [:]
        for line in lines {
            for part in line.parts {
                guard let voice = Self.voice(of: part) else { continue }
                spoken[voice, default: 0] += part.duration
                if let name = line.stored.speaker, LibraryPeople.isGiven(name) { shared[voice, default: [:]][name, default: 0] += part.duration }
            }
        }
        let pairs = shared.flatMap { voice, names in names.map { (voice: voice, name: $0.key, seconds: $0.value) } }
            .sorted { ($1.seconds, $0.voice, $0.name) < ($0.seconds, $1.voice, $1.name) }
        var names: [String: String] = [:]
        for pair in pairs where names[pair.voice] == nil && !names.values.contains(pair.name) {
            if pair.seconds * 2 >= spoken[pair.voice, default: 0] { names[pair.voice] = pair.name }
        }
        return names
    }
}
