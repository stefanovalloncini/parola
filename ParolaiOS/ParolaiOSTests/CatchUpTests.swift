import Foundation
import Testing
import ParolaCore
@testable import Parola

@MainActor
@Suite("Catch Me Up")
struct CatchUpTests {
    private struct Says: LanguageModel {
        let words: String
        func respond(history: [ChatTurn]) async throws -> String { words }
    }

    private let line = TranscriptSegment(id: 0, start: 0, end: 2, text: "We ship on Friday.")

    @Test("the points show once they are written, and nothing is left after closing")
    func pointsShow() async {
        let catchUp = CatchUp { _ in Says(words: "- They ship on Friday.") }
        await catchUp.start(on: [line]).value
        #expect(catchUp.state == .ready("- They ship on Friday."))
        catchUp.end()
        #expect(catchUp.state == nil)
    }

    @Test("points that come after closing stay away")
    func lateAnswerStaysAway() async {
        let catchUp = CatchUp { _ in
            try? await Task.sleep(for: .milliseconds(50))
            return Says(words: "late")
        }
        let work = catchUp.start(on: [line])
        catchUp.end()
        await work.value
        #expect(catchUp.state == nil)
    }
}
