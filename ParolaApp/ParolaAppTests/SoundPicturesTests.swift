import Foundation
import ParolaCore
import Testing
@testable import Parola

@Suite("Recordings drawn by their sound")
struct SoundPicturesTests {
    @Test("a row's picture reaches from its own quietest bar to its loudest, silence stays a dot, and a level sound stays level")
    func spread() {
        let hour = SoundPicture.spread([0.25, 0.4, 0, 0.64])
        #expect(abs(hour[0] - 0.2) < 1e-9 && hour[2] == 0 && abs(hour[3] - 1) < 1e-9)
        #expect(hour[1] > hour[0] && hour[1] < hour[3])
        let level = SoundPicture.spread([0.8, 0.82])
        #expect(level[1] - level[0] < 0.12 && level.allSatisfy { (0.2...1).contains($0) })
        #expect(SoundPicture.spread([0, 0]) == [0, 0] && SoundPicture.spread([]).isEmpty)
    }
}
