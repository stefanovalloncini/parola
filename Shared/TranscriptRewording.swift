import Foundation
import ParolaCore

extension Transcript {
    /// The transcript with one line reworded, without the translation of its old words; nil when the line is gone or nothing changes.
    func rewording(_ id: TranscriptSegment.ID, to newText: String) -> Transcript? {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return nil }
        let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != segments[index].text else { return nil }
        var edited = self
        edited.segments[index].retext(trimmed)
        edited.updateTranslations { translation in
            var translation = translation
            translation.segments[id] = nil
            return translation
        }
        return edited
    }
}
