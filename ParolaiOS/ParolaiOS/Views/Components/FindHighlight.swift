import SwiftUI

enum FindHighlight {
    /// The matches in `text`, of which `attributed` has the characters; the one the find bar stands on is marked more strongly.
    static func mark(_ search: TranscriptFind.Search, in text: String, of attributed: inout AttributedString, current: Int?) {
        for (index, found) in TranscriptFind.ranges(of: search, in: text).enumerated() {
            guard let range = Range(found, in: attributed) else { continue }
            attributed[range].backgroundColor = index == current ? DS.Color.findCurrent : DS.Color.findMatch
            if index == current { attributed[range].foregroundColor = DS.Color.findInk }
        }
    }

    /// The words of a library search in `text`.
    static func attributed(_ text: String, query: String) -> AttributedString {
        var attributed = AttributedString(text)
        for found in SearchWords(query).ranges(in: text) {
            guard let range = Range(found, in: attributed) else { continue }
            attributed[range].backgroundColor = DS.Color.findCurrent
            attributed[range].foregroundColor = DS.Color.findInk
        }
        return attributed
    }
}
