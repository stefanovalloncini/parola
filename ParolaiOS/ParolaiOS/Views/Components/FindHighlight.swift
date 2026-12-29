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

    static func attributed(_ text: String, query: String, current: Bool = false) -> AttributedString {
        var attributed = AttributedString(text)
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return attributed }
        for term in terms {
            var searchStart = text.startIndex
            while searchStart < text.endIndex,
                  let found = text.range(
                      of: term,
                      options: [.caseInsensitive, .diacriticInsensitive],
                      range: searchStart..<text.endIndex
                  ) {
                if let range = Range(found, in: attributed) {
                    attributed[range].backgroundColor = current ? DS.Color.findCurrent : DS.Color.findMatch
                    attributed[range].foregroundColor = current ? DS.Color.findInk : nil
                }
                searchStart = found.upperBound
            }
        }
        return attributed
    }
}
