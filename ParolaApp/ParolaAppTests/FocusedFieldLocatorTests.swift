import Foundation
import Testing
@testable import Parola

@Suite("Focused field locator")
struct FocusedFieldLocatorTests {
    private let primary: (frame: NSRect, visible: NSRect) = (
        NSRect(x: 0, y: 0, width: 1512, height: 982),
        NSRect(x: 0, y: 0, width: 1512, height: 944)
    )
    private let secondary: (frame: NSRect, visible: NSRect) = (
        NSRect(x: 1512, y: 0, width: 1920, height: 1080),
        NSRect(x: 1512, y: 0, width: 1920, height: 1055)
    )

    private func geometry(_ screens: [(frame: NSRect, visible: NSRect)]) -> ScreenGeometry {
        ScreenGeometry(primaryHeight: 982, screens: screens)
    }

    @Test("AX top-left rects flip into AppKit coordinates")
    func coordinateFlip() {
        let flipped = FocusedFieldLocator.appKitRect(
            fromTopLeft: CGRect(x: 100, y: 100, width: 200, height: 24),
            primaryScreenHeight: 982
        )
        #expect(flipped == NSRect(x: 100, y: 982 - 100 - 24, width: 200, height: 24))
    }

    @Test("caret wins over the element frame")
    func caretPreferred() {
        let anchor = FocusedFieldLocator.anchor(
            caret: FoundCaret(rect: CGRect(x: 400, y: 300, width: 2, height: 18)),
            field: CGRect(x: 380, y: 280, width: 400, height: 120),
            on: geometry([primary])
        )
        #expect(anchor?.source == .caret)
        #expect(anchor?.rect == NSRect(x: 400, y: 982 - 300 - 18, width: 2, height: 18))
        #expect(anchor?.screenVisibleFrame == primary.visible)
    }

    @Test("element frame anchors when there is no caret")
    func elementFallback() {
        let anchor = FocusedFieldLocator.anchor(
            field: CGRect(x: 380, y: 280, width: 400, height: 120),
            on: geometry([primary])
        )
        #expect(anchor?.source == .field)
    }

    @Test("giant elements are not fields")
    func giantElementRejected() {
        let anchor = FocusedFieldLocator.anchor(
            field: CGRect(x: 0, y: 0, width: 1500, height: 900),
            on: geometry([primary])
        )
        #expect(anchor == nil)
    }

    @Test("anchor on the second display carries that screen's frames")
    func secondDisplay() {
        let anchor = FocusedFieldLocator.anchor(
            caret: FoundCaret(rect: CGRect(x: 2000, y: 300, width: 2, height: 18)),
            on: geometry([primary, secondary])
        )
        #expect(anchor?.screenVisibleFrame == secondary.visible)
    }

    @Test("no screens means no anchor")
    func noScreens() {
        let anchor = FocusedFieldLocator.anchor(
            caret: FoundCaret(rect: CGRect(x: 10, y: 10, width: 2, height: 18)),
            on: geometry([])
        )
        #expect(anchor == nil)
    }

    @Test("zero element frames are not anchors")
    func zeroElementRejected() {
        let anchor = FocusedFieldLocator.anchor(
            field: .zero,
            on: geometry([primary])
        )
        #expect(anchor == nil)
    }

    @Test("a degenerate caret falls through to the element frame")
    func degenerateCaretFallsThrough() {
        let anchor = FocusedFieldLocator.anchor(
            caret: FoundCaret(rect: CGRect(x: CGFloat.nan, y: 10, width: 2, height: 18)),
            field: CGRect(x: 380, y: 280, width: 400, height: 120),
            on: geometry([primary])
        )
        #expect(anchor?.source == .field)
    }

    @Test("a guessed place in the line says so")
    func guessedLine() {
        let caret = FoundCaret(rect: CGRect(x: 400, y: 300, width: 0, height: 18), isGuess: true)
        #expect(FocusedFieldLocator.anchor(caret: caret, on: geometry([primary]))?.source == .line)
    }

    @Test("the window stands in for a field that fills the screen, and for none")
    func windowFallback() {
        let window = CGRect(x: 100, y: 60, width: 1300, height: 860)
        let huge = FocusedFieldLocator.anchor(field: CGRect(x: 0, y: 40, width: 1500, height: 900), window: window, on: geometry([primary]))
        #expect(huge?.source == .window)
        #expect(huge?.rect == NSRect(x: 100, y: 982 - 60 - 860, width: 1300, height: 860))
        #expect(FocusedFieldLocator.anchor(window: window, on: geometry([primary]))?.source == .window)
        #expect(FocusedFieldLocator.anchor(on: geometry([primary])) == nil)
    }
}
