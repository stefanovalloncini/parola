import AppKit
import Testing
@testable import Parola

@Suite("Scroll bar at the window's edge")
@MainActor
struct ScrollerAtEdgeTests {
    private func edge(inset: CGFloat, in window: NSWindow) -> ScrollerAtEdge.EdgeView {
        let view = ScrollerAtEdge.EdgeView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        view.inset = inset
        window.contentView?.addSubview(view)
        return view
    }

    @Test("two pages that come upon the same list don't correct each other without end, and the one that stays has it in the end")
    func oneOwnerPerList() {
        let window = NSWindow(contentRect: NSRect(x: -5_000, y: 0, width: 400, height: 300), styleMask: .borderless, backing: .buffered, defer: true)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let leaving = edge(inset: 0, in: window), coming = edge(inset: 6, in: window)

        leaving.hold(scroll)
        coming.hold(scroll)
        scroll.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 12)
        #expect(scroll.scrollerInsets.right == 0)

        leaving.removeFromSuperview()
        #expect(scroll.scrollerInsets.right == -6)
        scroll.scrollerInsets = NSEdgeInsets()
        #expect(scroll.scrollerInsets.right == -6)
    }
}
