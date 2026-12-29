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

    @Test("a password field may not be read, nor one that didn't say in time what it is")
    func passwords() {
        #expect(FocusedFieldLocator.mayBeSecure(.success, subrole: kAXSecureTextFieldSubrole))
        #expect(FocusedFieldLocator.mayBeSecure(.cannotComplete, subrole: nil))
        #expect(!FocusedFieldLocator.mayBeSecure(.success, subrole: kAXSearchFieldSubrole))
        #expect(!FocusedFieldLocator.mayBeSecure(.noValue, subrole: nil))
        #expect(!FocusedFieldLocator.mayBeSecure(.attributeUnsupported, subrole: nil))
    }

    @Test("the text around the cursor is left out when the app counts its letters another way")
    func countedAnotherWay() {
        let text = "The walk starts at nine.\nBring the old log books."
        #expect(MacContextSource.countsAlike(text, upTo: 34) { String(text.prefix($0)) })
        #expect(!MacContextSource.countsAlike(text, upTo: 33) { _ in "The walk starts at nine.Bring the" })
        #expect(MacContextSource.countsAlike(text, upTo: 8) { _ in Issue.record("asked with no line before"); return nil })
        #expect(MacContextSource.countsAlike(text, upTo: 34) { _ in nil })
    }
}
