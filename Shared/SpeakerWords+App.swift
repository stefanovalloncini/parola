import Foundation
import ParolaCore

extension SpeakerWords {
    /// The words of the app's language. For drawing only: a comparison, a key and anything saved take the stored label.
    static let app = SpeakerWords(in: .main, language: Bundle.main.preferredLocalizations.first ?? "en")

    init(in bundle: Bundle, language: String) {
        self.init(
            numbered: bundle.localizedString(forKey: "Speaker %lld", value: nil, table: nil),
            unknown: bundle.localizedString(forKey: "Unknown", value: nil, table: nil),
            language: language
        )
    }

    /// What the field for a speaker's name starts with: the name they have, or nothing while nobody named them.
    static func field(for label: String) -> String { isDetected(label) ? "" : label }

    /// What stands in that field while it is empty.
    func placeholder(for label: String) -> String {
        Self.isDetected(label) ? drawn(label) : String(localized: "Name")
    }
}

extension SpeakerMentions {
    /// The voices among `labels` in the words of the app's language.
    init(of labels: some Sequence<String>) {
        self.init(of: labels, words: .app)
    }
}

extension LibraryAnswer {
    /// Draws the voices of the recordings it cites.
    var mentions: SpeakerMentions { SpeakerMentions(of: speakers) }
}
