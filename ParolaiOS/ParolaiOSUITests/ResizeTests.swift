import XCTest

/// An iPad window made narrow and wide again: nothing typed is lost, and nothing goes blank. Skipped on an iPhone.
@MainActor
final class ResizeTests: XCTestCase {
    private var app: XCUIApplication!
    private let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    private func launch() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "An iPhone's window has one size.")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        app.launchEnvironment["PAROLA_UITEST"] = "1"
        if app.state != .notRunning {
            app.terminate()
            if app.wait(for: .runningBackground, timeout: 3) { app.terminate() }
        }
        app.launch()
        XCTAssertTrue(row("Grocery list").waitForExistence(timeout: 15))
        if window.width < screen.width - 1 { drag(to: screen) }
    }

    func testTypedWordsStay() throws {
        try launch()
        row("Weekly sync").tap()
        let line = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "The budget is fine")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        line.press(forDuration: 1)
        app.buttons["Edit Text…"].tap()
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 5))
        app.typeText(" Typed before the change.")

        try narrow()
        XCTAssertTrue(typed("Typed before the change.").exists)
        try widen()
        XCTAssertTrue(typed("Typed before the change.").exists)
        app.buttons["Save"].tap()
        let saved = app.descendants(matching: .any).matching(NSPredicate(format: "label ENDSWITH %@", "Typed before the change.")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
    }

    func testLibraryIsDrawnAfterNarrowing() throws {
        try launch()
        row("Weekly sync").tap()
        XCTAssertTrue(app.buttons["Play"].firstMatch.waitForExistence(timeout: 10))
        try narrow()
        app.navigationBars.buttons["Library"].firstMatch.tap()
        XCTAssertTrue(row("Grocery list").waitForExistence(timeout: 5))
        XCTAssertTrue(app.searchFields.firstMatch.exists)
        // A row can be there for the test and still be white for the eye.
        let drawn = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in MainActor.assumeIsolated { shades(of: row("Grocery list")) > 40 } }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [drawn], timeout: 5), .completed)
        try widen()
        XCTAssertTrue(row("Grocery list").isHittable)
    }

    /// A name typed beside the text goes on in the sheet of a narrow window, and one cancelled there is gone.
    func testTypedNameGoesAlong() throws {
        try launch()
        row("Weekly sync").tap()
        XCTAssertTrue(app.buttons["Play"].firstMatch.waitForExistence(timeout: 10))
        app.buttons.matching(NSPredicate(format: "label == %@", "More")).allElementsBoundByIndex.max { $0.frame.maxX < $1.frame.maxX }?.tap()
        app.buttons["Speakers"].firstMatch.tap()
        app.buttons["Names…"].tap()
        let name = app.textFields["Name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(" Verdi")

        try narrow()
        XCTAssertTrue(typed("Verdi").waitForExistence(timeout: 5))
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        try widen()
        XCTAssertFalse(name.waitForExistence(timeout: 2))
    }

    func testLibraryIsThereWhenStartedUpright() throws {
        try launch()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launch()
        XCTAssertTrue(row("Grocery list").waitForExistence(timeout: 15))
        XCTAssertTrue(row("Grocery list").isHittable)
    }

    private var window: CGRect { app.windows.firstMatch.frame }
    private var screen: CGSize {
        let size = home.frame.size
        return CGSize(width: max(size.width, size.height), height: min(size.width, size.height))
    }

    private func narrow() throws {
        drag(to: CGSize(width: screen.width * 0.32, height: screen.height * 0.92))
        try XCTSkipUnless(window.width < 500, "This iPad shows apps in full screen only.")
    }

    private func widen() throws {
        drag(to: screen)
        XCTAssertGreaterThan(window.width, 700)
    }

    /// By the window's lower right corner. The keyboard would lie over it.
    private func drag(to size: CGSize) {
        let zero = home.coordinate(withNormalizedOffset: .zero), now = window
        if app.keyboards.firstMatch.exists {
            // By its place: on a turned iPad the test is told where the key would be on an upright one.
            zero.withOffset(CGVector(dx: screen.width - 72, dy: screen.height - 63)).tap()
            _ = app.keyboards.firstMatch.waitForNonExistence(timeout: 3)
        }
        zero.withOffset(CGVector(dx: now.maxX - 8, dy: now.maxY - 8)).press(
            forDuration: 0.15, thenDragTo: zero.withOffset(CGVector(dx: size.width - 2, dy: size.height - 2)), withVelocity: .slow, thenHoldForDuration: 0.4
        )
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in MainActor.assumeIsolated { abs(window.width - now.width) > 50 } }, object: nil)
        _ = XCTWaiter.wait(for: [settled], timeout: 5)
    }

    private func typed(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS %@", words)).firstMatch
    }

    private func row(_ title: String) -> XCUIElement {
        app.cells.containing(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    /// How far the lightest and the darkest point of an element are apart.
    private func shades(of element: XCUIElement) -> Int {
        guard element.exists, let image = element.screenshot().image.cgImage else { return 0 }
        let side = 40
        var points = [UInt8](repeating: 0, count: side * side)
        guard let context = CGContext(
            data: &points, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return 0 }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return Int(points.max() ?? 0) - Int(points.min() ?? 0)
    }
}
