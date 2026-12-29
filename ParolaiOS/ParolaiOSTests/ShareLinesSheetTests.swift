import Testing
@testable import Parola

@MainActor
@Suite("A part to share")
struct ShareLinesSheetTests {
    @Test("a tap outside the part stretches it, one inside moves the nearer end")
    func taps() {
        #expect(ShareLinesSheet.part(5...5, tappedAt: 9) == 5...9)
        #expect(ShareLinesSheet.part(5...9, tappedAt: 3) == 3...9)
        #expect(ShareLinesSheet.part(3...9, tappedAt: 4) == 4...9)
        #expect(ShareLinesSheet.part(3...9, tappedAt: 8) == 3...8)
        #expect(ShareLinesSheet.part(5...5, tappedAt: 5) == 5...5)
    }
}
