import AppKit
import Foundation
import Testing
@testable import Parola
import ParolaCore
import ParolaDictation
import ParolaTestSupport

@MainActor
@Suite("Dictation sign", .serialized)
struct DictationSignTests {
    @MainActor
    private final class Hand {
        var pointer = NSPoint(x: 100, y: 100)
        var menuIsOpen = true
    }

    private struct NoCaret: FieldAnchorProviding {
        func currentAnchor(on geometry: ScreenGeometry) -> FieldAnchor? { nil }
    }

    private let screen = NSRect(x: 0, y: 0, width: 1512, height: 982)

    private func caret(_ x: CGFloat, _ y: CGFloat, source: FieldAnchor.Source = .caret) -> FieldAnchor {
        FieldAnchor(rect: NSRect(x: x, y: y, width: 2, height: 18), source: source, screenFrame: screen, screenVisibleFrame: screen)
    }

    private func step(from shown: FieldAnchor?, to found: FieldAnchor?, before: FieldAnchor?, isReachedFor: Bool = false) -> DictationSign.Step {
        let sign = NSRect(x: (shown?.rect.midX ?? 756) - 22, y: (shown?.rect.minY ?? 144) - 44, width: 44, height: 44)
        return DictationSign.step(from: shown, to: found, before: before, signFrame: sign, isReachedFor: isReachedFor)
    }

    @Test("a few letters don't move the sign, and a caret on its way isn't followed until it rests")
    func holdsStillWhileTyping() {
        let start = caret(400, 500)
        #expect(step(from: start, to: caret(420, 500), before: start) == .stay)
        #expect(step(from: start, to: caret(420, 500, source: .line), before: start) == .stay)
        #expect(step(from: start, to: caret(600, 500), before: caret(560, 500)) == .wait)
        #expect(step(from: start, to: caret(600, 500), before: caret(600, 500)) == .go)
        #expect(step(from: start, to: caret(400, 540), before: caret(400, 540)) == .go)
    }

    @Test("a sign that stands on the line being written leaves at once")
    func leavesTheLine() {
        let start = caret(400, 500)
        #expect(step(from: start, to: caret(410, 478), before: caret(404, 478)) == .go)
        #expect(step(from: start, to: caret(700, 478), before: caret(690, 478)) == .wait)
    }

    @Test("nothing moves it from under a hand that reaches for it")
    func staysForTheHand() {
        let start = caret(400, 500)
        #expect(step(from: start, to: caret(410, 478), before: caret(410, 478), isReachedFor: true) == .wait)
        let frame = NSRect(x: 380, y: 456, width: 44, height: 44)
        let near = NSPoint(x: 460, y: 470)
        #expect(DictationSign.isReachedFor(frame, by: near, movedAgo: 0.1, isPressed: false))
        #expect(!DictationSign.isReachedFor(frame, by: near, movedAgo: 5, isPressed: false))
        #expect(DictationSign.isReachedFor(frame, by: near, movedAgo: 5, isPressed: true))
        #expect(!DictationSign.isReachedFor(frame, by: NSPoint(x: 900, y: 470), movedAgo: 0.1, isPressed: true))
    }

    @Test("an app that stops saying where the caret is keeps the sign until that is sure")
    func lostCaret() {
        #expect(step(from: caret(400, 500), to: nil, before: caret(400, 500)) == .wait)
        #expect(step(from: caret(400, 500), to: nil, before: nil) == .go)
        #expect(step(from: nil, to: caret(400, 500), before: nil) == .wait)
    }

    @Test("a pointer opens the sign only once it moves, and a menu keeps it open")
    func pointerOpens() async {
        let sign = DictationSign()
        let hand = Hand()
        sign.pointerLocation = { hand.pointer }
        sign.isHeldOpen = { hand.menuIsOpen }
        sign.placed()
        sign.pointer(isOver: true)
        try? await Task.sleep(for: .milliseconds(350))
        #expect(!sign.isPointedAt, "it came up under a pointer at rest")
        hand.pointer.x += 10
        #expect(await waitUntil { sign.isPointedAt })
        sign.pointer(isOver: false)
        try? await Task.sleep(for: .milliseconds(900))
        #expect(sign.isPointedAt, "its menu is open")
        hand.menuIsOpen = false
        #expect(await waitUntil { !sign.isPointedAt })
    }

    @Test("a click on the sign opens it, and only one in a pill that has been open for a moment stops the take")
    func clickOpensFirst() {
        let sign = DictationSign(), start = ContinuousClock.now
        var stops = 0
        sign.click(at: start) { stops += 1 }
        #expect(sign.isPointedAt)
        sign.click(at: start + .milliseconds(200)) { stops += 1 }
        #expect(stops == 0, "the second half of a double-click")
        sign.click(at: .now + .milliseconds(600)) { stops += 1 }
        #expect(stops == 1)
        sign.wentDown()
        sign.click { stops += 1 }
        #expect(stops == 1, "the next take's sign opens first again")
    }

    @Test("only near field's own pill carries the sign; Hidden's download and Nothing heard look as they did", arguments: [
        DictationHUDPhase.nothingHeard, .downloading(0.4), .preparing,
    ])
    func hiddenHasNoSign(phase: DictationHUDPhase) {
        for style in DictationIndicatorStyle.allCases {
            let hosted = HostedWindow(DictationHUDFace(style: style, phase: phase).frame(width: 300, height: 44))
            defer { hosted.close() }
            #expect(Self.signs(in: hosted.host) == (style == .nearField ? 1 : 0), "\(style)")
        }
    }

    private static func signs(in view: NSView) -> Int {
        (view is SignLayerView ? 1 : 0) + view.subviews.map(signs).reduce(0, +)
    }

    @Test("near field shows the sign alone while there is nothing to read, and its pill for words and failures")
    func opensForWhatThereIsToRead() throws {
        let model = AppModel(skipBootstrap: true, defaults: temporaryDefaults(), libraryURL: makeTempLibraryURL("sign"))
        let controller = model.dictationController
        controller.speak = { _, _ in }
        controller.anchorProvider = NoCaret()
        let generation = controller.coordinatorGeneration
        controller.handleStateChange(.listening, generation: generation)
        #expect(controller.signIsClosed)
        #expect(controller.hudWindow?.frame.size == NSSize(width: 44, height: 44))
        controller.noteInputWarning("No sound from the microphone")
        #expect(!controller.signIsClosed)
        controller.noteInputWarning(nil)
        controller.handleStateChange(.transcribing, generation: generation)
        #expect(controller.signIsClosed)
        controller.handleStateChange(.failed("Microphone busy"), generation: generation)
        #expect(!controller.signIsClosed)
        controller.dismissFailure()

        controller.indicatorStyle = .overlay
        controller.handleStateChange(.listening, generation: controller.coordinatorGeneration)
        #expect(!controller.signIsClosed)
        controller.handleStateChange(.idle, generation: controller.coordinatorGeneration)
    }

    @Test("the sign alone says and offers what the pill does")
    func signIsAccessible() {
        var stops = 0
        let hosted = HostedWindow(
            DictationHUDFace(style: .nearField, phase: .listening, isSign: true, onStop: { stops += 1 }).frame(width: 36, height: 36)
        )
        defer { hosted.close() }
        #expect(HostedAccessibility.press(endingWith: "HUD.Button.Stop", in: hosted.host))
        #expect(stops == 1)
    }
}
