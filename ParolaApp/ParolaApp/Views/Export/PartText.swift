import Foundation
import ParolaCore

/// How a part of a recording is named: by its times when it is one stretch, and by its lines when it is several.
enum PartText {
    static func name(of part: TranscriptPart) -> String {
        part.stretches.count == 1 ? clock(part.span) : String(localized: "\(part.count) selected")
    }

    static func clock(_ span: Range<Double>) -> String {
        "\(Timecode.format(span.lowerBound))–\(Timecode.format(span.upperBound))"
    }
}
