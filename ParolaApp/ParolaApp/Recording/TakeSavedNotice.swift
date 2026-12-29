import Foundation
import ParolaCore

/// A take that landed on its own Stage, and the entry it became. Its own page shows it without a word; the floating panel and VoiceOver say where it went.
struct TakeSavedNotice: Equatable, Identifiable {
    let id = UUID()
    let entryID: LibraryEntry.ID
    /// The entry's title as it was saved.
    let title: String
    let category: EntryCategory
    /// The folder the take was filed in, as a path; named in place of the page the kind goes to.
    var folderName: String?

    /// Long enough to reach for Open or Copy; the pointer resting on the notice holds it longer.
    static let lifetime: Duration = .seconds(5)

    /// The take, and the library page it went to, named as the sidebar names it.
    nonisolated static func message(title: String, category: EntryCategory, folder: String? = nil, bundle: Bundle = .main) -> String {
        if let folder { return String(localized: "Saved “\(title)” to \(folder)", bundle: bundle) }
        switch category {
        case .transcription: return String(localized: "Saved “\(title)” to Transcriptions", bundle: bundle)
        case .meeting: return String(localized: "Saved “\(title)” to Meetings", bundle: bundle)
        case .dictation: return String(localized: "Saved “\(title)” to Dictations", bundle: bundle)
        }
    }
}
