import AppKit
import QuartzCore
import Testing
@testable import Parola

@MainActor
@Suite("A progress ring")
struct ProgressRingTests {
    @Test("a ring shows its first value at once and keeps within a whole round")
    func ringStartsAtItsValue() {
        let ring = ProgressRing.RingView()
        ring.setFrameSize(NSSize(width: 13, height: 13))
        for (fraction, end) in [(0.4, 0.4), (1.7, 1), (-1, 0)] {
            ring.show(fraction, color: CGColor(gray: 0, alpha: 1), lineWidth: 2, sliding: true)
            #expect(abs(ring.shownEnd - end) < 0.000_1)
            #expect(!ring.isSliding)
        }
    }

    @Test("a small ring takes a small step at once and slides over a large one")
    func ringSlidesOnlyWhereItShows() {
        let ring = ProgressRing.RingView()
        ring.setFrameSize(NSSize(width: 13, height: 13))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 20, height: 20), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(ring)
        defer { window.close() }
        ring.show(0.40, color: CGColor(gray: 0, alpha: 1), lineWidth: 2, sliding: true)
        ring.show(0.41, color: CGColor(gray: 0, alpha: 1), lineWidth: 2, sliding: true)
        #expect(!ring.isSliding)
        #expect(abs(ring.shownEnd - 0.41) < 0.000_1)
        ring.show(0.80, color: CGColor(gray: 0, alpha: 1), lineWidth: 2, sliding: true)
        #expect(ring.isSliding)
    }

    @Test("a slide gets a frame for each half point it crosses, at most thirty a second, and none under a point")
    func framesFollowTheDistance() {
        let frames = [0.4, -0.9, 1, 3, -6, 200].map { CAFrameRateRange.crossing($0, in: 0.5)?.preferred }
        #expect(frames == [nil, nil, 10, 12, 24, 30])
    }
}
