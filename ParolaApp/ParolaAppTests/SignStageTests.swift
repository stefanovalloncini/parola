import AppKit
import SwiftUI
import Testing
@testable import Parola
import ParolaCore
import ParolaTestSupport

@MainActor
@Suite("Sign stage", .serialized)
struct SignStageTests {
    private let sign = SignStage.Stand(frame: NSRect(x: 400, y: 456, width: 44, height: 44), hasPill: false)
    private let pill = SignStage.Stand(frame: NSRect(x: 400, y: 456, width: 200, height: 44), hasPill: true)

    private func panel() -> FloatingPanel {
        let panel = FloatingPanel(kind: .hud, contentRect: NSRect(x: 0, y: 0, width: 200, height: 44))
        panel.host(DictationHUDFace(style: .nearField, phase: .listening, isSign: true))
        return panel
    }

    @Test("the panel has the room of both shapes while it changes, and only its own once it is there, so clicks beside it reach the page")
    func roomOnlyWhileMoving() async {
        let panel = panel()
        defer { panel.orderOut(nil) }
        panel.take(to: sign, animated: false, glides: true)
        #expect(panel.frame == sign.frame)
        panel.show()
        panel.take(to: pill, animated: true, glides: true)
        if !FloatingPanel.reducesMotion { #expect(panel.frame.contains(sign.frame) && panel.frame.contains(pill.frame)) }
        #expect(panel.stand == pill)
        panel.take(to: sign, animated: true, glides: true)
        #expect(await waitUntil { panel.frame == sign.frame })
        #expect(!panel.hasShadow)
    }

    @Test("a sign that was put away stays away, whatever place it is given meanwhile")
    func staysAway() async {
        let panel = panel()
        defer { panel.orderOut(nil) }
        var far = sign
        far.frame.origin.x += 600
        panel.take(to: sign, animated: false, glides: true)
        panel.show()
        panel.take(to: far, animated: true, glides: false)
        panel.hide()
        panel.take(to: sign, animated: true, glides: true)
        #expect(await waitUntil { !panel.isVisible })
        await settle(for: .milliseconds(400))
        #expect(!panel.isVisible)
    }

    @Test("a sign called to a far place and on at once ends up at the last one, and is seen")
    func overtakenJump() async {
        let panel = panel()
        defer { panel.orderOut(nil) }
        var far = sign, farther = sign
        far.frame.origin.x += 600
        farther.frame.origin.y += 300
        panel.take(to: sign, animated: false, glides: true)
        panel.show()
        panel.take(to: far, animated: true, glides: false)
        panel.take(to: farther, animated: true, glides: false)
        #expect(await waitUntil { panel.frame == farther.frame })
        await settle(for: .milliseconds(400))
        #expect(panel.frame == farther.frame)
        #expect(panel.isVisible)
    }

    @Test("another style gets a panel its face fills, with the window's shadow")
    func leavesTheStage() {
        let panel = panel()
        panel.take(to: sign, animated: false, glides: true)
        panel.leaveStage()
        panel.setFrame(NSRect(x: 100, y: 100, width: 336, height: 64), display: true)
        #expect(panel.stand == nil)
        #expect(panel.hasShadow)
        #expect(panel.contentView?.subviews.first?.frame == NSRect(x: 0, y: 0, width: 336, height: 64))
    }

    @Test("the wave ends where it begins, so it repeats without a step")
    func waveCloses() {
        for wave in SignBar.waves {
            #expect(abs(wave[0] - wave[wave.count - 1]) < 0.01)
            #expect((wave.max() ?? 0) > 2)
        }
    }
}
