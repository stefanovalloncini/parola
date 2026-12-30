import AppKit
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
}
