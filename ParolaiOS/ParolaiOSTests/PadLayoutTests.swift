import Foundation
import Testing
@testable import Parola

@MainActor
@Suite("How an iPad's window was left")
struct PadLayoutTests {
    @Test("upright the list steps aside for a text, and comes back with nothing open")
    func listStepsAside() {
        let layout = PadLayout(defaults: temporaryDefaults())
        #expect(layout.showsList(isRoomy: true, isReading: true))
        #expect(!layout.showsList(isRoomy: false, isReading: true))
        #expect(layout.showsList(isRoomy: false, isReading: false))
    }

    @Test("what somebody chose is there after a restart, but upright the list goes again with the next recording")
    func choicesAreKept() {
        let defaults = temporaryDefaults()
        let layout = PadLayout(defaults: defaults)
        layout.chooseList(true, isRoomy: false)
        #expect(!layout.showsList(isRoomy: false, isReading: true))
        layout.showsPanel = false
        layout.openRecording = "lecture"

        let again = PadLayout(defaults: defaults)
        #expect(again.showsList(isRoomy: true, isReading: true))
        #expect(!again.showsPanel)
        #expect(again.openRecording == "lecture")

        again.chooseList(false, isRoomy: true)
        #expect(!PadLayout(defaults: defaults).showsList(isRoomy: true, isReading: true))
        #expect(!PadLayout(defaults: defaults).showsList(isRoomy: false, isReading: true))
    }
}
