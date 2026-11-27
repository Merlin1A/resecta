import XCTest

/// A staged term chip in Multi-term mode: its text is read as the term
/// and its match count; its remove control is its own
/// button, read as "Remove ‹term›"; a tap on the chip's text removes
/// nothing; one removal leaves the other terms; and at the largest text
/// size the remove button is still hittable. Terms are staged as a user
/// stages them: typed into the term field, each ended with Return.
///
/// nonisolated for the same reason as `SearchDetentLayoutUITests`: an
/// XCUITest drives a separate process and touches no @MainActor state.
nonisolated final class SearchChipNameUITests: XCTestCase {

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

    private static let terms = ["Amount", "Total"]

    private func launch(largestSize: Bool = false, detent: String = "large") {
        app.launchArguments = [
            "--uitesting", "--loadTestDocument", "--multipageDoc",
            "--openSearchSheet", "--searchMode=multiTerm", "--searchDetent=\(detent)",
        ] + (largestSize ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : [])
        app.launch()
    }

    private func removeButton(_ term: String) -> XCUIElement {
        app.buttons["Remove \(term)"]
    }

    /// Types each term into the term field and waits for its chip's
    /// remove button to be there and enabled (it is off while a search runs).
    private func stage(_ terms: [String], file: StaticString = #filePath, line: UInt = #line) {
        let field = app.textFields["Search term input"]
        XCTAssertTrue(field.waitForExistence(timeout: 30), "The term field is missing in Multi-term mode.", file: file, line: line)
        for term in terms {
            field.tap()
            field.typeText("\(term)\n")
            XCTAssertTrue(removeButton(term).waitForExistence(timeout: 15),
                          "No button reads \"Remove \(term)\" after the term was staged.", file: file, line: line)
        }
        for term in terms { waitUntilEnabled(removeButton(term), file: file, line: line) }
    }

    private func waitUntilEnabled(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [enabled], timeout: 30), .completed,
                       "\"\(element.label)\" did not become enabled.", file: file, line: line)
    }

    /// Every label on screen that names the term, in order: the chip's
    /// text and count as they are read.
    private func labels(naming term: String) -> [String] {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", term))
            .allElementsBoundByIndex.map { $0.label }.sorted()
    }

    func testRemoveButtonSpokenNameIsRemoveTerm() {
        launch()
        stage(Self.terms)
        for term in Self.terms {
            let button = removeButton(term)
            XCTAssertEqual(button.label, "Remove \(term)", "The remove button for \(term) reads \"\(button.label)\".")
        }
        attachScreenshot(named: "chip-remove-names")
    }

    func testChipTextSpokenNameIsTermAndCount() {
        launch()
        stage(Self.terms)
        for term in Self.terms {
            let name = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "^\\Q\(term)\\E, [0-9]+ match(es)?$")).firstMatch
            XCTAssertTrue(name.waitForExistence(timeout: 5),
                          "No text reads \"\(term), N matches\"; the labels naming \(term) are \(labels(naming: term)).")
        }
    }

    func testChipTapRemovesNothing() {
        launch()
        stage(["Amount"])
        let before = labels(naming: "Amount")
        // The chip's text sits to the left of its remove button.
        removeButton("Amount").coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            .withOffset(CGVector(dx: -24, dy: 0)).tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertTrue(removeButton("Amount").exists, "A tap on the chip's text removed the term.")
        XCTAssertEqual(labels(naming: "Amount"), before, "A tap on the chip's text changed the term or its count.")
    }

    func testRemoveButtonRemovesOnlyItsTerm() {
        launch()
        stage(Self.terms)
        removeButton("Amount").tap()
        XCTAssertTrue(removeButton("Amount").waitForNonExistence(timeout: 10), "Remove Amount left the Amount chip.")
        XCTAssertTrue(removeButton("Total").exists, "Remove Amount also removed the Total chip.")
    }

    func testLargestSize_removeButtonHittable() {
        launch(largestSize: true)
        stage(["Amount"])
        attachScreenshot(named: "chip-largest-size")
        // The top area scrolls the new chip into view, and keeps it there
        // as the search ends and the area settles; the scroll is animated.
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: removeButton("Amount"))
        XCTAssertEqual(XCTWaiter().wait(for: [hittable], timeout: 5), .completed,
                       "At the largest text size the remove button is not hittable.")
        attachScreenshot(named: "chip-largest-size-settled")
        // A capture at the medium detent after a chip is added, for the look.
        launch(largestSize: true, detent: "medium")
        stage(["Amount"])
        attachScreenshot(named: "chip-largest-size-medium-detent")
    }
}
