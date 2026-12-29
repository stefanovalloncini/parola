import ApplicationServices
import Foundation
import os
import Testing
@testable import Parola

/// The locator against an app whose answers the test writes.
@Suite("Focused field locator, asked")
struct FocusedFieldLocatorAnswersTests {
    // @unchecked is safe: everything in it is guarded by the lock.
    private final class ScriptedApp: @unchecked Sendable {
        private let state = OSAllocatedUnfairLock(uncheckedState: (values: [String: CFTypeRef](), isHeld: false, asked: [String]()))
        private let element = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)

        init(role: String, subrole: String? = nil, frame: CGRect, selection: CFRange? = nil, letter: CGRect? = nil) {
            var origin = frame.origin, size = frame.size
            var values: [String: CFTypeRef] = [
                kAXFocusedUIElementAttribute: element, kAXRoleAttribute: role as CFString,
                kAXPositionAttribute: AXValueCreate(.cgPoint, &origin)!, kAXSizeAttribute: AXValueCreate(.cgSize, &size)!,
            ]
            if let subrole { values[kAXSubroleAttribute] = subrole as CFString }
            if var selection { values[kAXSelectedTextRangeAttribute] = AXValueCreate(.cfRange, &selection) }
            if var letter { values[kAXBoundsForRangeParameterizedAttribute] = AXValueCreate(.cgRect, &letter) }
            values[kAXStringForRangeParameterizedAttribute] = "x" as CFString
            let written = values
            state.withLockUnchecked { $0.values = written }
        }

        var asked: [String] { state.withLock { $0.asked } }
        func hold(_ held: Bool) { state.withLock { $0.isHeld = held } }

        func questions() -> AccessibilityQuestions {
            AccessibilityQuestions { [self] _, attribute, _ in
                let (value, isHeld) = state.withLockUnchecked { state in
                    state.asked.append(attribute)
                    return (state.values[attribute], state.isHeld)
                }
                guard !isHeld else {
                    Thread.sleep(forTimeInterval: TimeInterval(FocusedFieldLocator.messagingTimeout))
                    return (.cannotComplete, nil)
                }
                return value.map { (.success, $0) } ?? (.attributeUnsupported, nil)
            }
        }

        var locator: FocusedFieldLocator { FocusedFieldLocator(isTrusted: { true }, questions: { self.questions() }) }
    }

    private let geometry = ScreenGeometry(
        primaryHeight: 982, screens: [(NSRect(x: 0, y: 0, width: 1512, height: 982), NSRect(x: 0, y: 0, width: 1512, height: 944))]
    )
    private let field = CGRect(x: 300, y: 200, width: 500, height: 120)

    private func writtenField(subrole: String? = nil) -> ScriptedApp {
        ScriptedApp(
            role: kAXTextAreaRole, subrole: subrole, frame: field,
            selection: CFRange(location: 5, length: 0), letter: CGRect(x: 340, y: 210, width: 8, height: 18)
        )
    }

    @Test("an app that hangs keeps the sign where its caret was")
    func hungApp() {
        let app = writtenField(), locator = app.locator
        let found = locator.currentAnchor(on: geometry)
        #expect(found?.source == .caret)
        app.hold(true)
        #expect(locator.currentAnchor(on: geometry) == found)
        #expect(locator.currentAnchor(on: geometry) == found, "it is left alone for a while")
    }

    @Test("a hung app's place in the last take isn't where the next one begins")
    func nextTakeForgets() {
        let app = writtenField(), locator = app.locator
        #expect(locator.currentAnchor(on: geometry) != nil)
        app.hold(true)
        _ = locator.currentAnchor(on: geometry)
        locator.takeBegan()
        #expect(locator.currentAnchor(on: geometry) == nil)
    }

    @Test("the letter before the caret is never asked for in a password field")
    func passwordIsNotRead() {
        for (subrole, asks) in [(nil, true), (kAXSecureTextFieldSubrole, false)] as [(String?, Bool)] {
            let app = ScriptedApp(role: kAXTextFieldRole, subrole: subrole, frame: field, selection: CFRange(location: 5, length: 0), letter: .zero)
            #expect(app.locator.currentAnchor(on: geometry)?.source == .field)
            #expect(app.asked.contains(kAXStringForRangeParameterizedAttribute) == asks)
            #expect(!app.asked.contains(kAXValueAttribute))
        }
    }

    @Test("a check box is no caret, a page's hidden field of its size is")
    func smallButtonIsNoCaret() {
        let small = CGRect(x: 400, y: 300, width: 13, height: 13)
        #expect(ScriptedApp(role: kAXCheckBoxRole, frame: small).locator.currentAnchor(on: geometry) == nil)
        #expect(ScriptedApp(role: kAXTextAreaRole, frame: small).locator.currentAnchor(on: geometry)?.source == .caret)
    }
}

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
        #expect(FocusedFieldLocator.secrecy(.success, subrole: kAXSecureTextFieldSubrole) == .secure)
        #expect(FocusedFieldLocator.secrecy(.cannotComplete, subrole: nil) == .unknown)
        #expect(FocusedFieldLocator.secrecy(.invalidUIElement, subrole: nil) == .unknown)
        #expect(FocusedFieldLocator.secrecy(.success, subrole: kAXSearchFieldSubrole) == .open)
        #expect(FocusedFieldLocator.secrecy(.noValue, subrole: nil) == .open)
        #expect(FocusedFieldLocator.secrecy(.attributeUnsupported, subrole: nil) == .open)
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
