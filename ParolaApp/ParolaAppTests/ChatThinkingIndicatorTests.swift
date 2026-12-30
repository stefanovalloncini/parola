import AppKit
import Testing
@testable import Parola

@MainActor
@Suite("Dots while an answer is on its way")
struct ChatThinkingIndicatorTests {
    @Test("they stand still while nobody can see them")
    func restsUnseen() {
        let dots = ThinkingDotsView()
        dots.moves = true
        #expect(!dots.isMoving)
        let window = OffscreenWindow(width: 200, height: 50, styleMask: [.borderless])
        window.isReleasedWhenClosed = false
        window.contentView = dots
        #expect(!dots.isMoving)
    }

    @Test("each dot swells from faint to full and back once a round")
    func swells() {
        for dot in 0..<3 {
            let round = (0..<ThinkingDotsView.steps).map { ThinkingDotsView.opacity(at: $0, dot: dot) }
            #expect(round.allSatisfy { (0.3...1).contains($0) })
            #expect((round.max() ?? 0) > 0.98)
            #expect((round.min() ?? 1) < 0.45)
        }
    }
}
