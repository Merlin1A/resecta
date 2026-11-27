import XCTest

/// Search at the first accessibility text size (Accessibility 1), where
/// the top area is held to a third of the results area: the area starts
/// under that cap and crosses it as the sheet is used, and what the area
/// held stays as it was across the crossing. Opening Options once opens
/// it, and a term just added keeps its chip in view. Each case also
/// measures the area against the cap.
///
/// nonisolated for the same reason as `SearchDetentLayoutUITests`: an
/// XCUITest drives a separate process and touches no @MainActor state.
nonisolated final class SearchTopAreaCapUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDown() {
        app = nil
        super.tearDown()
    }

    private static let firstAccessibilitySize = "UICTContentSizeCategoryAccessibilityM"

    private func launch(_ arguments: [String]) {
        app.launchArguments = [
            "--uitesting", "--loadTestDocument", "--multipageDoc",
            "--openSearchSheet", "--searchDetent=large",
            "-UIPreferredContentSizeCategoryName", Self.firstAccessibilitySize,
        ] + arguments
        app.launch()
    }

    private var topArea: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "searchTopArea").firstMatch
    }

    private func element(labelled label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// Whether the element is drawn whole inside the top area.
    private func insideTopArea(_ element: XCUIElement) -> Bool {
        element.exists && !element.frame.isEmpty && topArea.frame.contains(element.frame)
    }

    /// The cap, measured from the screen: a third of what lies below the
    /// top area. That span also holds the bottom safe area, which the
    /// sheet's own measure leaves out, so this is the cap or a little over.
    private func capFromScreen() -> CGFloat {
        (app.windows.firstMatch.frame.maxY - topArea.frame.maxY) / 3
    }

    private func assertHeldToTheCap(file: StaticString = #filePath, line: UInt = #line) {
        let height = topArea.frame.height
        let cap = capFromScreen()
        XCTAssertLessThanOrEqual(height, cap + 1,
                                 "The top area is \(height) pt tall; a third of the area below it is \(cap) pt.",
                                 file: file, line: line)
    }

    func testFirstAccessibilitySize_optionsOpenAcrossTheCap() {
        launch(["--searchQuery=Amount"])
        let options = element(labelled: "Options")
        XCTAssertTrue(options.waitForExistence(timeout: 30), "No Options control on the sheet.")
        XCTAssertTrue(topArea.waitForExistence(timeout: 10), "No top area at the first accessibility size.")
        // Before: the area is drawn whole, under the cap.
        let close = app.buttons["searchDismissButton"]
        XCTAssertTrue(insideTopArea(close) && insideTopArea(options),
                      "Before Options opens the top area (\(topArea.frame.height) pt, cap about \(capFromScreen()) pt) does not hold the close button and Options whole, so it does not start under the cap.")
        attachScreenshot(named: "first-accessibility-size-before-options")
        options.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        attachScreenshot(named: "first-accessibility-size-options-open")
        // One tap opened Options, and it stayed open as the area passed the cap.
        XCTAssertTrue(element(labelled: "Case sensitive search").exists, "One tap on Options did not leave it open.")
        let last = element(labelled: "Match regardless of accents")
        XCTAssertTrue(last.exists, "Options opened without its last option.")
        XCTAssertFalse(insideTopArea(last),
                       "With Options open the top area still holds all of it, so it never passed the cap.")
        assertHeldToTheCap()
    }

    func testFirstAccessibilitySize_chipAddedAcrossTheCapKeptInView() {
        launch(["--searchMode=multiTerm"])
        let field = app.textFields["Search term input"]
        XCTAssertTrue(field.waitForExistence(timeout: 30), "The term field is missing in Multi-term mode.")
        XCTAssertTrue(topArea.waitForExistence(timeout: 10), "No top area at the first accessibility size.")
        let close = app.buttons["searchDismissButton"]
        XCTAssertTrue(insideTopArea(close), "The top area does not start under the cap: the close button is not drawn whole in it.")
        var crossed = false
        for term in ["Amount", "Total", "Date", "Invoice", "Account", "Name", "Page", "Signed"] where !crossed {
            if !field.isHittable {
                topArea.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
                    .press(forDuration: 0.1, thenDragTo: topArea.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
            }
            field.tap()
            field.typeText("\(term)\n")
            let remove = app.buttons["Remove \(term)"]
            XCTAssertTrue(remove.waitForExistence(timeout: 15), "No button reads \"Remove \(term)\" after the term was staged.")
            let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: remove)
            XCTAssertEqual(XCTWaiter().wait(for: [enabled], timeout: 30), .completed, "The search for \(term) did not end.")
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            crossed = !insideTopArea(close)
            if crossed { attachScreenshot(named: "first-accessibility-size-chip-across-the-cap") }
            XCTAssertTrue(insideTopArea(remove) && remove.isHittable,
                          "The chip for \(term), just added, is not in view in the top area\(crossed ? ", which this term took past the cap" : "").")
        }
        XCTAssertTrue(crossed, "Eight terms never took the top area past the cap.")
        assertHeldToTheCap()
    }
}
