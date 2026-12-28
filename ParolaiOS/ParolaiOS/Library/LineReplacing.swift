import Foundation
import ParolaCore

/// A line and the words it gets.
struct NewWords: Equatable, Sendable {
    let line: TranscriptSegment
    let text: String
}

extension LineEdits {
    /// New words for several lines in one step, timed the way the Mac times them. Where one of the lines no longer says what it said, none of them changes.
    /// A line left without words goes, with its star and its note: the library keeps no empty ones.
    func replace(_ changed: [NewWords], all: Bool) async throws {
        await reverting?.value
        let entry = try await library.load(entryID).entry
        let starred = Set(entry.manifest.favoriteSegments), notes = entry.segmentNotes
        let change = try await write { stored in
            var changes: [LineChange] = []
            for new in changed {
                if new.text.allSatisfy(\.isWhitespace) {
                    guard var gone = stored.remove(new.line) else { return nil }
                    gone.isStarred = starred.contains(new.line.id)
                    gone.note = notes[String(new.line.id)]
                    changes.append(.remove(gone))
                } else {
                    guard let change = stored.setWords(of: new.line, to: new.text) else { return nil }
                    changes.append(change)
                }
            }
            return changes.isEmpty ? nil : .replace(changes, all: all)
        }
        register(change)
        try? await moveMarks(of: change)
    }
}

private extension Transcript {
    /// The words as they come out of the replacement, without the translation of the old ones.
    mutating func setWords(of line: TranscriptSegment, to text: String) -> LineChange? {
        guard let index = position(of: line) else { return nil }
        let before = state(at: index)
        segments[index].retext(text)
        setTranslations([:], of: line.id)
        return .reword(from: before, to: state(at: index))
    }
}
