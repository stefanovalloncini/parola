import XCTest

/// The iPad app by its keys. Skipped on an iPhone.
@MainActor
final class KeyboardTests: XCTestCase {
    private var app: XCUIApplication!

    private func launchOnMeeting() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "The keys are the iPad's.")
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["PAROLA_UITEST"] = "1"
        if app.state != .notRunning {
            app.terminate()
            if app.wait(for: .runningBackground, timeout: 3) { app.terminate() }
        }
        app.launch()
        let meeting = app.cells.containing(NSPredicate(format: "label BEGINSWITH %@", "Weekly sync")).firstMatch
        XCTAssertTrue(meeting.waitForExistence(timeout: 15))
        meeting.tap()
        XCTAssertTrue(app.buttons["Play"].firstMatch.waitForExistence(timeout: 10))
        // The first press only attaches the simulator's keyboard, and no app hears it.
        app.typeKey("1", modifierFlags: .control)
    }

    func testSpacePlaysAndTypes() throws {
        try launchOnMeeting()
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(app.buttons["Pause"].firstMatch.waitForExistence(timeout: 5))
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(app.buttons["Play"].firstMatch.waitForExistence(timeout: 5))

        app.typeKey("f", modifierFlags: .command)
        let find = app.textFields["Find in transcript"]
        XCTAssertTrue(find.waitForExistence(timeout: 5))
        for letter in ["i", "s", " ", "f"] { app.typeKey(letter, modifierFlags: []) }
        XCTAssertTrue(app.staticTexts["1 of 1"].waitForExistence(timeout: 5))
        XCTAssertEqual(find.value as? String, "is f")
        XCTAssertFalse(app.buttons["Pause"].exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(find.waitForNonExistence(timeout: 5))
    }

    /// The first ⌘Z takes back the correction, and not what was typed for it.
    func testFirstUndoTakesTheCorrectionBack() throws {
        try launchOnMeeting()
        line("The budget is fine").rightClick()
        app.buttons["Edit Text…"].tap()
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 5))
        app.typeText(" Corrected.\n")
        let corrected = app.descendants(matching: .any).matching(NSPredicate(format: "label ENDSWITH %@", "Corrected.")).firstMatch
        XCTAssertTrue(corrected.waitForExistence(timeout: 5))
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(corrected.waitForNonExistence(timeout: 5))
    }

    private func line(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }
}
