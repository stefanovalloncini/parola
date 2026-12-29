import QuartzCore
import Testing
@testable import Parola

@MainActor
@Suite("The light round the question field")
struct VoiceGlowTests {
    private func glow(_ look: VoiceGlow.Look = VoiceGlow.Look()) -> VoiceGlowLayers {
        let glow = VoiceGlowLayers()
        glow.look = look
        glow.isSeen = true
        glow.lay(out: CGSize(width: 600, height: 96))
        return glow
    }

    @Test("nothing moves until the field is lit, nor once the light is out again")
    func restsWhenOut() async {
        let glow = glow()
        #expect(!glow.isMoving)
        #expect(glow.root.isHidden)
        glow.show(.thinking)
        #expect(glow.isMoving)
        glow.show(.failed)
        await waitUntil(timeoutMs: 5000) { glow.root.isHidden }
        #expect(!glow.isMoving)
        #expect(glow.root.isHidden)
    }

    @Test("it stands still while nobody can see the window, and goes on after")
    func restsUnseen() {
        let glow = glow()
        glow.show(.listening)
        glow.isSeen = false
        #expect(!glow.isMoving)
        glow.isSeen = true
        #expect(glow.isMoving)
    }

    @Test("Reduce Motion and Increase Contrast light the field without moving anything", arguments: [
        VoiceGlow.Look(moves: false),
        VoiceGlow.Look(solidLine: CGColor(gray: 0, alpha: 1)),
    ])
    func standsStill(_ look: VoiceGlow.Look) {
        let glow = glow(look)
        glow.show(.thinking)
        #expect(!glow.isMoving)
        #expect(!glow.root.isHidden)
    }
}
