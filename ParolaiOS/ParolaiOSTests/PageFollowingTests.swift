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

    @Test("somebody who looks elsewhere is shown the way back to where they listened, until they listen there")
    func lookElsewhere() {
        let page = PageFollowing()
        page.show(lines)
        page.saw([100, 101, 102])
        page.moved(to: 12)
        page.leaves(155)
        #expect(page.side == .below && page.left == 155 && page.line == 101)
        page.saw([114, 115, 116])
        #expect(page.side == nil)
        page.leaves(nil)
        #expect(page.side == .above)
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

    @Test("under the finger stands the line that is spoken there, in a pause the nearer one")
    func nearest() {
        func line(_ time: Double) -> Int? { PageFollowing.nearest(to: time, in: Array(lines[1...])).map { $0.id - 100 } }
        #expect([0, 10, 17.9, 18.5, 19.5, 20, 500].map(line) == [1, 1, 1, 1, 2, 2, 19])
        #expect(PageFollowing.nearest(to: 3, in: []) == nil)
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
