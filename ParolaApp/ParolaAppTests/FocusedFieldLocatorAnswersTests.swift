import ApplicationServices
import Foundation
import Testing
@testable import Parola

/// What may be read and refused goes by a few answers alone; the names are what Chrome, Firefox and TextEdit gave on 29 December 2026.
@Suite("What a focused element says")
struct FocusedElementRulesTests {
    @Test("a page of Chrome, Electron or Firefox is known by its names, and so is one that didn't answer")
    func wokenPages() {
        #expect(FocusedFieldLocator.mayBeInWokenPage(attributes: ["AXRole", "ChromeAXNodeId"], parameterized: []))
        #expect(FocusedFieldLocator.mayBeInWokenPage(attributes: ["AXRole"], parameterized: ["AXIndexForTextMarker", "AXMozDebugDescriptionForTextMarker"]))
        #expect(!FocusedFieldLocator.mayBeInWokenPage(attributes: ["AXRole", "AXValue"], parameterized: ["AXStringForRange"]))
        #expect(FocusedFieldLocator.mayBeInWokenPage(attributes: nil, parameterized: []))
        #expect(FocusedFieldLocator.mayBeInWokenPage(attributes: ["AXRole"], parameterized: nil))
    }
}
