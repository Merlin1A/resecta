import XCTest

/// Search at the first accessibility text size (Accessibility 1), where
/// the top area is held to a third of the results area. On today's phones
/// the area is taller than that cap in every state, so it is held at the
/// cap and scrolls inside itself: Options opens with one tap and stays
/// open there, and a term just added keeps its chip in view there.
///
/// The term field leads the scrolling area, so a chip kept in view can
/// scroll it out above. The case then drags down in the area until the
/// field is hittable, bounded so a field that cannot be brought back
/// still fails: it stops when a drag no longer moves the area's content
/// (its end), or after the area's content height over one drag's step
/// (half its visible height), plus 2.
///
/// nonisolated for the same reason as `SearchDetentLayoutUITests`: an
/// XCUITest drives a separate process and touches no @MainActor state.
nonisolated final class SearchTopAreaCapUITests: XCTestCase {

    private var app: XCUIApplication!
    /// The bounded drags' record when the term field did not come back
    /// into view: the area's place and the field's top before and after each.
    private var lastTrace = ""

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
    /// Drags down in the top area until the element is hittable: at most
    /// the area's content height over one drag's step, plus 2, and no
    /// further once a drag no longer moves it (the area's end). The content
    /// height is the span of the area's elements' frames, which an element
    /// scrolled out of view keeps.
    @MainActor
    private func bringIntoView(_ element: XCUIElement) -> Bool {
        // The centre inside the area before asking: an element scrolled out
        // keeps a frame with no point to tap, and asking it whether it is
        // hittable then fails the test instead of answering no.
        func shows() -> Bool {
            let f = element.frame
            return !f.isEmpty && topArea.frame.contains(CGPoint(x: f.midX, y: f.midY)) && element.isHittable
        }
        if shows() { return true }
        let bound = topAreaSwipeBound(topArea)
        var trace: [String] = ["area \(topArea.frame.minY)+\(topArea.frame.height) bound \(bound)"]
        attachScreenshot(named: "first-accessibility-size-field-out-of-view")
        for _ in 0..<bound {
            let before = element.frame.minY
            swipeTopArea(topArea, up: false)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            if shows() { return true }
            if trace.count == 1 { attachScreenshot(named: "first-accessibility-size-after-one-drag-down") }
            trace.append("\(before)->\(element.frame.minY) (area at \(topArea.frame.minY))")
            if abs(element.frame.minY - before) < 0.5 { break }
        }
        lastTrace = trace.joined(separator: " ")
        return false
    }

    private func insideTopArea(_ element: XCUIElement) -> Bool {
        element.exists && !element.frame.isEmpty && topArea.frame.contains(element.frame)
    }

    /// The cap, bounded from above by the screen: a third of the span from
    /// the top area's top to the keyboard's top while a keyboard is up on
    /// screen, else to the window's foot. The sheet measures the list and
    /// footer together, and the list carries the top area in its inset, so
    /// its span starts at the area's top too and ends inside this one.
    private func capFromScreen() -> CGFloat {
        let keyboard = app.keyboards.firstMatch
        let window = app.windows.firstMatch.frame
        let keyboardUp = keyboard.exists && !keyboard.frame.isEmpty && keyboard.frame.minY < window.maxY - 100
        let foot = keyboardUp ? keyboard.frame.minY : window.maxY
        return (foot - topArea.frame.minY) / 3
    }

    /// Rounding in the frames read from the screen.
    private static let capSlack: CGFloat = 2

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

    private func assertHeldToTheCap(_ when: String, file: StaticString = #filePath, line: UInt = #line) {
        let height = topArea.frame.height
        let cap = capFromScreen()
        XCTAssertLessThanOrEqual(height, cap + Self.capSlack,
                                 "\(when) the top area is \(height) pt tall; a third of the area below it is at most \(cap) pt.",
                                 file: file, line: line)
    }

    /// Next result stands below the scrolling part where it can be tapped,
    /// and the area with it is still held to the cap.
    private func assertNextShownAndHeld(_ when: String, file: StaticString = #filePath, line: UInt = #line) {
        let next = app.buttons["resultNavNext"]
        XCTAssertTrue(next.exists && !next.frame.isEmpty && next.isHittable,
                      "\(when) Next result cannot be tapped without a scroll.", file: file, line: line)
        XCTAssertGreaterThanOrEqual(next.frame.minY, topArea.frame.maxY - Self.capSlack,
                                    "\(when) Next result is inside the scrolling part of the top area.", file: file, line: line)
        let height = next.frame.maxY - topArea.frame.minY
        let cap = capFromScreen()
        XCTAssertLessThanOrEqual(height, cap + Self.capSlack,
                                 "\(when) the top area with its chevron row is \(height) pt tall; the cap is \(cap) pt.",
                                 file: file, line: line)
    }

    func testFirstAccessibilitySize_optionsOpenAtTheCap() {
        launch(["--searchQuery=Amount"])
        let options = element(labelled: "Options")
        XCTAssertTrue(options.waitForExistence(timeout: 30), "No Options control on the sheet.")
        XCTAssertTrue(topArea.waitForExistence(timeout: 10), "No top area at the first accessibility size.")
        assertSteady(topArea, "top area")
        assertHeldToTheCap("Before Options opens")
        assertNextShownAndHeld("Before Options opens")
        attachScreenshot(named: "first-accessibility-size-before-options")
        options.tap()
        let firstOption = element(labelled: "Case sensitive search")
        XCTAssertTrue(firstOption.waitForExistence(timeout: 5), "One tap on Options did not open it.")
        assertSteady(topArea, "top area")
        attachScreenshot(named: "first-accessibility-size-options-open")
        // One tap opened Options, and it stayed open as the area settled.
        XCTAssertTrue(firstOption.exists, "Options opened, then closed as the top area settled.")
        let last = element(labelled: "Match regardless of accents")
        XCTAssertTrue(last.exists, "Options opened without its last option.")
        XCTAssertFalse(insideTopArea(last),
                       "With Options open the top area holds all of it, so it is not held to the cap.")
        assertHeldToTheCap("With Options open")
        assertNextShownAndHeld("With Options open")
    }

    @MainActor
    func testFirstAccessibilitySize_chipAddedAtTheCapKeptInView() {
        launch(["--searchMode=multiTerm"])
        let field = app.textFields["Search term input"]
        XCTAssertTrue(field.waitForExistence(timeout: 30), "The term field is missing in Multi-term mode.")
        XCTAssertTrue(topArea.waitForExistence(timeout: 10), "No top area at the first accessibility size.")
        assertSteady(topArea, "top area")
        for term in ["Amount", "Total", "Date", "Invoice", "Account", "Name", "Page", "Signed"] {
            XCTAssertTrue(bringIntoView(field), "The term field cannot be brought back into the top area's view to add \(term): \(lastTrace)")
            field.tap()
            field.typeText("\(term)\n")
            let remove = app.buttons["Remove \(term)"]
            XCTAssertTrue(remove.waitForExistence(timeout: 15), "No button reads \"Remove \(term)\" after the term was staged.")
            let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: remove)
            XCTAssertEqual(XCTWaiter().wait(for: [enabled], timeout: 30), .completed, "The search for \(term) did not end.")
            assertSteady(remove, "chip for \(term)")
            XCTAssertTrue(insideTopArea(remove) && remove.isHittable,
                          "The chip for \(term), just added, is not in view in the top area.")
            assertHeldToTheCap("With \(term) added")
        }
        attachScreenshot(named: "first-accessibility-size-eight-chips")
    }
}
