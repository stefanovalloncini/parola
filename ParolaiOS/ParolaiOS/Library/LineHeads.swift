import ParolaCore

/// What stands above a line on the page. The lines are cut into paragraphs where the Mac cuts them: at a change of speaker, at a chapter, after a pause, and where one voice has gone on for long.
enum LineHead: Equatable {
    /// Somebody begins to speak; nil where nobody is named.
    case turn(String?)
    /// A paragraph of the only voice, under its time.
    case time
    /// A paragraph within a turn.
    case paragraph
    /// The paragraph goes on.
    case line

    /// Worked out over all lines, so that with one speaker's lines on the page each turn still says when it was.
    static func heads(of lines: [TranscriptSegment], showsSpeakers: Bool, chapters: [Chapter]) -> [TranscriptSegment.ID: LineHead] {
        let openings = ChapterPlacement.openings(chapters: chapters, segments: lines)
        var walker = TranscriptParagraphBuilder.Walker(options: .init(showsSpeakers: showsSpeakers, chapterOpenings: Set(openings.keys)))
        var heads: [TranscriptSegment.ID: LineHead] = [:]
        for line in lines {
            let opening = walker.next(line)
            heads[line.id] = if !showsSpeakers {
                opening == nil ? .line : .time
            } else if opening == .turn || heads.isEmpty {
                .turn(TranscriptParagraphRule.speakerLabel(for: line.speaker))
            } else {
                opening == nil ? .line : .paragraph
            }
        }
        return heads
    }
}
