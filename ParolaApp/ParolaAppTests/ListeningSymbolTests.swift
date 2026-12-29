import AppKit
import Testing
@testable import Parola

@MainActor
@Suite("The sign that Parola listens")
struct ListeningSymbolTests {
    @Test("the listening sign stands still while nobody can see it")
    func symbolRestsUnseen() {
        let symbol = ListeningSymbol.SymbolView()
        symbol.show("waveform", size: 15, weight: .medium)
        symbol.moves = true
        #expect(!symbol.isMoving)
        let window = OffscreenWindow(width: 60, height: 40, styleMask: [.borderless])
        window.isReleasedWhenClosed = false
        window.contentView = symbol
        #expect(!symbol.isMoving)
    }
}
