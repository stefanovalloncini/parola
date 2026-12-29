import ParolaCore
import Testing
@testable import Parola

@Suite("What stands above a line")
struct LineHeadTests {
    private func line(_ id: Int, _ start: Double, _ end: Double, _ speaker: String? = nil, _ text: String = "And so on.") -> TranscriptSegment {
        TranscriptSegment(id: id, start: start, end: end, text: text, speaker: speaker)
    }

    @Test("a name only where the speaker changes, a gap after a pause, and a time over each paragraph of one voice")
    func heads() {
        let several = [line(0, 0, 2, "Anna"), line(1, 2.1, 4, "Anna"), line(2, 4.1, 6, "Ben"), line(3, 9, 11, "Ben"), line(4, 11.1, 12), line(5, 12.1, 14, "Anna")]
        #expect(LineHead.heads(of: several, showsSpeakers: true, chapters: []) == [
            0: .turn("Anna"), 1: .line, 2: .turn("Ben"), 3: .paragraph, 4: .line, 5: .turn("Anna"),
        ])
        let one = [line(0, 0, 2), line(1, 2.1, 4), line(2, 8, 10)]
        #expect(LineHead.heads(of: one, showsSpeakers: false, chapters: []) == [0: .time, 1: .line, 2: .time])
    }
}
