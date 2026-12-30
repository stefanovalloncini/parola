import XCTest

/// The iPad app by its keys. Skipped on an iPhone.
@MainActor
final class KeyboardTests: XCTestCase {
    private var app: XCUIApplication!

    private func launchOnMeeting() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "The keys are the iPad's.")
        continueAfterFailure = false
        // Upright the library steps aside for the recording, and with it its buttons.
        XCUIDevice.shared.orientation = .landscapeLeft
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
        app.buttons["Done"].tap()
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

    /// What is typed in a line is in the text before the page changes that line.
    func testTypedLineIsSavedBeforeAJoinAndAReplace() throws {
        try launchOnMeeting()
        correct("The budget is fine", adding: " Typed first.")
        hideKeyboard()
        line("Then we ask a second printer").rightClick()
        app.buttons["Join with Line Above"].tap()
        XCTAssertTrue(line("came in high. Typed first. Then we ask").waitForExistence(timeout: 5))

        correct("send the request", adding: " Soon.")
        app.typeKey("f", modifierFlags: .command)
        let find = app.textFields["Find in transcript"]
        XCTAssertTrue(find.waitForExistence(timeout: 5))
        find.typeText("request")
        XCTAssertTrue(app.staticTexts["1 of 1"].waitForExistence(timeout: 5))
        app.buttons["Find options"].tap()
        app.buttons["Replace"].tap()
        let replacement = app.textFields["Replace with"]
        XCTAssertTrue(replacement.waitForExistence(timeout: 5))
        replacement.typeText("mail")
        app.buttons["Replace All"].tap()
        XCTAssertTrue(line("send the mail today. Soon.").waitForExistence(timeout: 5))
    }

    /// It would lie over the next line. By its place: on a turned iPad the test is told where the key would be on an upright one.
    private func hideKeyboard() {
        guard app.keyboards.firstMatch.exists else { return }
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard"), size = home.frame.size
        home.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: max(size.width, size.height) - 72, dy: min(size.width, size.height) - 63)).tap()
        _ = app.keyboards.firstMatch.waitForNonExistence(timeout: 3)
    }

    private func correct(_ words: String, adding more: String) {
        line(words).rightClick()
        app.buttons["Edit Text…"].tap()
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 5))
        app.typeText(more)
    }

    /// The page stays with whoever corrects a line on it when a recording that was put aside is saved.
    func testSavedRecordingLeavesACorrectionAlone() throws {
        try launchOnMeeting()
        app.buttons["Record"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Testing the recorder from the smoke test."].waitForExistence(timeout: 10))
        app.buttons["Close This Page and Keep Recording"].tap()
        let aside = app.buttons["Show the Recording"].firstMatch
        XCTAssertTrue(aside.waitForExistence(timeout: 5))
        line("The budget is fine").rightClick()
        app.buttons["Edit Text…"].tap()
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 5))
        app.typeText(" Half")
        app.buttons.matching(NSPredicate(format: "label == %@", "Stop and transcribe")).allElementsBoundByIndex.first(where: \.isHittable)?.tap()
        XCTAssertTrue(aside.waitForNonExistence(timeout: 10))
        // The recording is in the library by then, and its page would have come.
        _ = app.buttons["Save"].waitForNonExistence(timeout: 3)
        app.typeText(" done.\n")
        XCTAssertTrue(line("came in high. Half done.").waitForExistence(timeout: 5))
    }

    private func line(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }
}
