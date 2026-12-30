import Foundation
import Testing
@testable import Parola

/// The rectangles are what the apps answered on 29 December 2026, on macOS 27.3.
@Suite("Caret finder")
struct CaretFinderTests {
    @Test("Terminal's and Chrome's answers of no size are no caret")
    func emptyAnswers() {
        #expect(CaretFinder.caret(CGRect(x: 0, y: 1080, width: 0, height: 0), within: CGRect(x: 373, y: 290, width: 650, height: 353)) == nil)
        #expect(CaretFinder.caret(CGRect(x: 300, y: 227, width: 0, height: 0), within: nil) == nil)
        #expect(CaretFinder.caret(CGRect(x: CGFloat.nan, y: 10, width: 2, height: 18), within: nil) == nil)
    }

    @Test("a caret outside its field, or as high as a page, is none")
    func implausibleAnswers() {
        let field = CGRect(x: 314, y: 268, width: 520, height: 130)
        #expect(CaretFinder.caret(CGRect(x: 254, y: 120, width: 2, height: 18), within: field) == nil)
        #expect(CaretFinder.caret(CGRect(x: 314, y: 268, width: 520, height: 130), within: field) == nil)
        #expect(CaretFinder.caret(CGRect(x: 443, y: 298, width: 2, height: 24), within: field) == CGRect(x: 443, y: 298, width: 2, height: 24))
    }

    @Test("the box of a whole empty line counts from its left edge")
    func lineBox() {
        let line = CGRect(x: 371, y: 588, width: 498, height: 24)
        #expect(CaretFinder.caret(line, within: CGRect(x: 360, y: 547, width: 520, height: 110)) == CGRect(x: 371, y: 588, width: 2, height: 24))
    }

    @Test("an answer of no width with nothing to check it by covers the line below too")
    func unconfirmedAnswer() {
        let field = CGRect(x: -1360, y: 105, width: 656, height: 384)
        #expect(CaretFinder.unconfirmed(CGRect(x: -1350, y: 92, width: 0, height: 13), within: field) == CGRect(x: -1350, y: 92, width: 0, height: 26))
        #expect(CaretFinder.unconfirmed(CGRect(x: -1300, y: 200, width: 1, height: 18), within: field) == CGRect(x: -1300, y: 200, width: 1, height: 18))
    }

    @Test("a selection counts as far as it shows in its field")
    func selectionIsClipped() {
        let field = CGRect(x: 100, y: 100, width: 400, height: 300)
        #expect(CaretFinder.selected(CGRect(x: 110, y: -500, width: 300, height: 2000), within: field) == CGRect(x: 110, y: 100, width: 300, height: 300))
        #expect(CaretFinder.selected(CGRect(x: 110, y: 900, width: 300, height: 40), within: field) == nil)
    }

    @Test("in one line the letters before the caret give its place")
    func placeInALine() throws {
        let line = CGRect(x: 371, y: 591, width: 172, height: 18)
        let mid = try #require(CaretFinder.caret(inParagraph: line, offset: 9, length: 24))
        #expect(mid.minX == 435.5)
        #expect(mid.minY == 591)
        #expect(CaretFinder.caret(inParagraph: line, offset: 24, length: 24)?.minX == line.maxX)
        #expect(CaretFinder.caret(inParagraph: CGRect(x: 0, y: 0, width: 10, height: 18), offset: 3, length: 3)?.minX == 10)
    }

    @Test("a paragraph of several lines is known by its foot, so what stands under it covers none of it")
    func footOfAParagraph() {
        let paragraph = CGRect(x: 371, y: 500, width: 498, height: 90)
        #expect(CaretFinder.caret(inParagraph: paragraph, offset: 40, length: 213) == CGRect(x: 371, y: 570, width: 0, height: 20))
        #expect(CaretFinder.caret(inParagraph: .zero, offset: 0, length: 0) == nil)
    }

    @Test("a field the size of a letter is where its page keeps the caret")
    func letterSizedField() {
        #expect(CaretFinder.caret(heldBy: CGRect(x: -947, y: 724, width: 7, height: 14))?.rect == CGRect(x: -947, y: 724, width: 2, height: 14))
        #expect(CaretFinder.caret(heldBy: CGRect(x: -1057, y: 149, width: 0, height: 18)) != nil)
        #expect(CaretFinder.caret(heldBy: CGRect(x: 360, y: 291, width: 520, height: 42)) == nil)
    }
}
