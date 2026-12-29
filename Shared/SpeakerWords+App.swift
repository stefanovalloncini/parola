import Foundation
import ParolaCore

extension SpeakerWords {
    /// The words of the app's language. For drawing only: a comparison, a key and anything saved take the stored label.
    static let app = SpeakerWords(in: .main)

    init(in bundle: Bundle) {
        self.init(
            numbered: bundle.localizedString(forKey: "Speaker %lld", value: nil, table: nil),
            unknown: bundle.localizedString(forKey: "Unknown", value: nil, table: nil)
        )
    }

    /// What the field for a speaker's name starts with: the name they have, or nothing while nobody named them.
    static func field(for label: String) -> String { isDetected(label) ? "" : label }

    /// What stands in that field while it is empty.
    func placeholder(for label: String) -> String {
        Self.isDetected(label) ? drawn(label) : String(localized: "Name")
    }
}
