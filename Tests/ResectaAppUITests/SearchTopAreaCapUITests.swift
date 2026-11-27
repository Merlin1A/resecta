import XCTest

/// Search at the first accessibility text size (Accessibility 1), where
/// the top area is held to a third of the results area: the area starts
/// under that cap and crosses it as the sheet is used, and what the area
/// held stays as it was across the crossing. Opening Options once opens
/// it, and a term just added keeps its chip in view. Those cases also
/// measure the area against the cap. While the area fits, a vertical drag
/// on the chip row still moves the sheet.
///
/// Whether the area fits is read by height: under the cap it is as tall
/// as its content, at the cap it is the cap's height, so it fits when it
/// is shorter than the cap measured from the screen, less that measure's
/// slack.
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

    private func launch(_ arguments: [String], detent: String = "large") {
        app.launchArguments = [
            "--uitesting", "--loadTestDocument", "--multipageDoc",
            "--openSearchSheet", "--searchDetent=\(detent)",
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

    /// The cap, measured from the screen: a third of the span from the top
    /// area's top to the keyboard's top while a keyboard is up, else to the
    /// window's foot. The sheet measures the list and footer together, and
    /// the list carries the top area in its inset, so its span starts at
    /// the area's top too; it stops at the bottom safe area, which this
    /// span holds, so this is the cap or a little over.
    private func capFromScreen() -> CGFloat {
        let keyboard = app.keyboards.firstMatch
        let foot = keyboard.exists && !keyboard.frame.isEmpty ? keyboard.frame.minY : app.windows.firstMatch.frame.maxY
        return (foot - topArea.frame.minY) / 3
    }

    /// The measure's slack: what the bottom safe area adds to a third of the span.
    private static let capSlack: CGFloat = 2

    /// Whether the top area is under the cap, drawn whole.
    private func areaFits() -> Bool {
        topArea.frame.height < capFromScreen() - Self.capSlack
    }

    private func assertFits(_ when: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(areaFits(),
                      "\(when) the top area is \(topArea.frame.height) pt tall and the cap about \(capFromScreen()) pt, so it does not start under the cap.",
                      file: file, line: line)
    }

    /// Waits until the element's frame holds still for half a second (at
    /// most ten seconds), so a frame read after an animation is the settled
    /// one. Returns whether it held still in time.
    private func waitForSteadyFrame(_ element: XCUIElement) -> Bool {
        var last = element.frame
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            let now = element.frame
            if now == last { return true }
            last = now
        }
        return false
    }

    private func assertSteady(_ element: XCUIElement, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(waitForSteadyFrame(element), "The \(name) did not hold still within ten seconds.", file: file, line: line)
    }

    private func assertHeldToTheCap(file: StaticString = #filePath, line: UInt = #line) {
        let height = topArea.frame.height
        let cap = capFromScreen()
        XCTAssertLessThanOrEqual(height, cap + Self.capSlack,
                                 "The top area is \(height) pt tall; a third of the area below it is \(cap) pt.",
                                 file: file, line: line)
    }

    func testFirstAccessibilitySize_optionsOpenAcrossTheCap() {
        launch(["--searchQuery=Amount"])
        let options = element(labelled: "Options")
        XCTAssertTrue(options.waitForExistence(timeout: 30), "No Options control on the sheet.")
        XCTAssertTrue(topArea.waitForExistence(timeout: 10), "No top area at the first accessibility size.")
        // Before: the area is drawn whole, under the cap.
        assertSteady(topArea, "top area")
        assertFits("Before Options opens")
        attachScreenshot(named: "first-accessibility-size-before-options")
        options.tap()
        let firstOption = element(labelled: "Case sensitive search")
        XCTAssertTrue(firstOption.waitForExistence(timeout: 5), "One tap on Options did not open it.")
        assertSteady(topArea, "top area")
        attachScreenshot(named: "first-accessibility-size-options-open")
        // One tap opened Options, and it stayed open as the area passed the cap.
        XCTAssertTrue(firstOption.exists, "Options opened, then closed as the top area passed the cap.")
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
        assertSteady(topArea, "top area")
        assertFits("Before a term is added")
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
            assertSteady(remove, "chip for \(term)")
            crossed = !areaFits()
            if crossed { attachScreenshot(named: "first-accessibility-size-chip-across-the-cap") }
            XCTAssertTrue(insideTopArea(remove) && remove.isHittable,
                          "The chip for \(term), just added, is not in view in the top area\(crossed ? ", which this term took past the cap" : "").")
        }
        XCTAssertTrue(crossed, "Eight terms never took the top area past the cap.")
        assertHeldToTheCap()
    }

    /// At the large detent: the chip row is there only once results are,
    /// and results arriving raise the sheet to large, where the cap is also
    /// the tallest, so the area fits there if anywhere. The drag goes down,
    /// slowly, and the sheet goes to medium.
    func testFirstAccessibilitySize_dragOnChipRowMovesTheSheet() {
        launch(["--searchQuery=Amount"])
        let strip = app.descendants(matching: .any).matching(identifier: "chipRowSubstrate").firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 30), "No chip row on the sheet.")
        XCTAssertTrue(topArea.waitForExistence(timeout: 10), "No top area at the first accessibility size.")
        let close = app.buttons["searchDismissButton"]
        assertSteady(close, "close button")
        let window = app.windows.firstMatch
        let before = close.frame.minY
        XCTAssertLessThan(before, window.frame.height * 0.2,
                          "The sheet is not at the large detent after results arrived (close button at \(before) of \(window.frame.height)).")
        assertFits("At the large detent with results")
        XCTAssertTrue(insideTopArea(strip), "The chip row is not drawn whole in the top area.")
        // From the row's empty trailing space, as the default-size case does.
        strip.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.6)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        assertSteady(close, "close button")
        attachScreenshot(named: "first-accessibility-size-chip-row-drag")
        XCTAssertTrue(close.exists, "The drag on the chip row closed the sheet.")
        XCTAssertGreaterThan(close.frame.minY, window.frame.height * 0.35,
                             "A vertical drag on the chip row did not move the sheet (close button from \(before) to \(close.frame.minY)).")
    }
}
