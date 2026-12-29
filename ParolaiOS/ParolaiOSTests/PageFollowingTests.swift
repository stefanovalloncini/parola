import ParolaCore
import Testing
@testable import Parola

@MainActor
@Suite("Reading ahead of the player")
struct PageFollowingTests {
    private let lines = (0..<20).map { TranscriptSegment(id: $0 + 100, start: Double($0) * 10, end: Double($0) * 10 + 8, text: "Line \($0)") }

    @Test("the way back shows while the player's line is off the screen, and which way it is")
    func sides() {
        let page = PageFollowing()
        page.show(lines)
        page.saw([100, 101, 102, 103])
        #expect(page.side == nil, "nobody has played anything")
        page.moved(to: 25)
        #expect(page.line == 102 && page.side == nil)
        page.moved(to: 129)
        #expect(page.line == 112 && page.side == .below, "in the pause after a line")
        page.saw([116, 114, 115])
        #expect(page.side == .above)
        page.saw([])
        page.show(lines.filter { $0.id != 101 })
        #expect(page.side == .above && page.firstSeen?.id == 114, "an edit elsewhere moves nothing")
    }

    @Test("with one speaker's lines on the page, the place is the last of them that has begun")
    func filtered() {
        let page = PageFollowing()
        page.show(lines.filter { $0.id.isMultiple(of: 5) })
        page.moved(to: 72)
        #expect(page.line == 105)
        page.moved(to: 0)
        #expect(page.line == 100)
    }

    @Test("only a finger that scrolls stops the page from going along")
    func finger() {
        let page = PageFollowing()
        page.scrolled(.tracking)
        #expect(page.isTouched && page.follows)
        page.scrolled(.interacting)
        page.scrolled(.idle)
        #expect(!page.isTouched && !page.follows)
        page.follows = true
        page.scrolled(.animating)
        #expect(page.follows)
    }
}
