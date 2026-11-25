import XCTest

/// Search at the largest text size (Accessibility XXXL): the results list
/// keeps at least three hittable rows at the large detent and one at the
/// medium, every control stays reachable (hittable, or hittable after one
/// swipe in the list), and the sheet's text is not clipped. The route is
/// the widened-box notice's, without the widen hook: the multi-page test
/// document with the seeded "Amount" query.
///
/// nonisolated for the same reason as `SearchDetentLayoutUITests`: an
/// XCUITest drives a separate process and touches no @MainActor state.
nonisolated final class SearchLargeTextRowsUITests: XCTestCase {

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

    private static let largestTextSize = "UICTContentSizeCategoryAccessibilityXXXL"

    private func launch(detent: String) {
        app.launchArguments = [
            "--uitesting", "--loadTestDocument", "--multipageDoc",
            "--openSearchSheet", "--searchQuery=Amount", "--searchDetent=\(detent)",
            "-UIPreferredContentSizeCategoryName", Self.largestTextSize,
        ]
        app.launch()
    }

    /// One merged element per result row, named by the result's id.
    private var rows: XCUIElementQuery {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'searchResultRow-'"))
    }

    private var searchResultsList: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "searchResultsList").firstMatch
    }

    /// The mode tab by its title, across the element types a segmented
    /// control renders as (the same query as `SearchDetentLayoutUITests`).
    /// "Text" is not unique on this surface, so the tabs read are
    /// Multi-term and Regex.
    private func segment(_ title: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@ AND (elementType == 9 OR elementType == 42 OR elementType == 13)", title))
            .firstMatch
    }

    /// Waits for the seeded query's results by the footer's count, and
    /// stops the test unless the fixture gives at least three of them.
    /// The count is read from the footer, not from a row: the list loads
    /// only the rows in view, and whether any is in view is what the
    /// row cases measure.
    private func waitForResults(file: StaticString = #filePath, line: UInt = #line) {
        let footer = app.staticTexts.matching(NSPredicate(format: "label MATCHES '^[0-9]+ of [0-9]+ selected$'")).firstMatch
        XCTAssertTrue(footer.waitForExistence(timeout: 30), "The seeded query showed no footer count.", file: file, line: line)
        let total = Int(footer.label.split(separator: " ")[2]) ?? 0
        XCTAssertGreaterThanOrEqual(total, 3,
                                    "The fixture gives \(total) results for \"Amount\"; these cases need three.",
                                    file: file, line: line)
    }

    private func hittableRowCount() -> Int {
        rows.allElementsBoundByIndex.filter { $0.exists && $0.isHittable }.count
    }

    private func dragInList(from: CGFloat, to: CGFloat) {
        let list = searchResultsList
        list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
            .press(forDuration: 0.1, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)))
    }

    /// The top area, which scrolls inside itself at these sizes when it
    /// is taller than a third of the sheet.
    private var topArea: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "searchTopArea").firstMatch
    }

    private func dragInTopArea(from: CGFloat, to: CGFloat) {
        guard topArea.exists else { return }
        topArea.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
            .press(forDuration: 0.1, thenDragTo: topArea.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)))
    }

    /// Hittable as the sheet opens, or after one swipe in the list (up
    /// first, then from where that left the list back down), or after
    /// one swipe in the top area, in the same two directions.
    private func reachable(_ element: XCUIElement) -> Bool {
        if element.exists && element.isHittable { return true }
        let swipes: [() -> Void] = [
            { self.dragInList(from: 0.7, to: 0.2) }, { self.dragInList(from: 0.2, to: 0.7) },
            { self.dragInTopArea(from: 0.8, to: 0.2) }, { self.dragInTopArea(from: 0.2, to: 0.8) },
        ]
        for swipe in swipes {
            swipe()
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            if element.exists && element.isHittable { return true }
        }
        return false
    }

    /// The controls a user needs on the sheet, by the names they are
    /// read by: the search field, two mode tabs, Previous and Next
    /// result, the first row (its selection circle sits inside the
    /// row's merged element), Apply and the sheet's close.
    private func assertEveryControlReachable(file: StaticString = #filePath, line: UInt = #line) {
        let controls: [(String, XCUIElement)] = [
            ("search field", app.textFields["Search text"]),
            ("Multi-term tab", segment("Multi-term")),
            ("Regex tab", segment("Regex")),
            ("Previous result", app.buttons["resultNavPrevious"]),
            ("Next result", app.buttons["resultNavNext"]),
            ("first row's selection", rows.firstMatch),
            ("Apply", app.buttons["searchApplyButton"]),
            ("close", app.buttons["searchDismissButton"]),
        ]
        var missed: [String] = []
        for (name, element) in controls where !reachable(element) {
            missed.append(name)
        }
        if !missed.isEmpty { attachScreenshot(named: "largest-size-unreachable") }
        XCTAssertTrue(missed.isEmpty, "Not reachable at the largest text size: \(missed.joined(separator: ", ")).",
                      file: file, line: line)
    }

    private func assertNoClippedText() throws {
        try app.performAccessibilityAudit(for: .textClipped)
    }

    func testLargestSize_largeDetent_threeResultRowsHittable() {
        launch(detent: "large")
        waitForResults()
        let hittable = hittableRowCount()
        attachScreenshot(named: "largest-size-large-detent")
        XCTAssertGreaterThanOrEqual(hittable, 3, "At the large detent \(hittable) result rows are hittable; three are needed.")
    }

    func testLargestSize_mediumDetent_oneResultRowHittable() {
        launch(detent: "medium")
        waitForResults()
        let hittable = hittableRowCount()
        attachScreenshot(named: "largest-size-medium-detent")
        XCTAssertGreaterThanOrEqual(hittable, 1, "At the medium detent no result row is hittable.")
    }

    func testLargestSize_largeDetent_everyControlReachable() {
        launch(detent: "large")
        waitForResults()
        assertEveryControlReachable()
    }

    func testLargestSize_mediumDetent_everyControlReachable() {
        launch(detent: "medium")
        waitForResults()
        assertEveryControlReachable()
    }

    /// A measurement kept as a case: at the medium detent a swipe up in
    /// the list still grows the sheet, so the top area, which scrolls on
    /// its own at these sizes, has not taken the sheet's scroll-to-resize
    /// from the list.
    func testLargestSize_mediumDetent_listSwipeUpGrowsTheSheet() {
        launch(detent: "medium")
        waitForResults()
        let row = rows.firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "No result row in view at the medium detent.")
        let before = row.frame.minY
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)))
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        let window = app.windows.firstMatch.frame
        let sheetTop = searchResultsList.frame.minY
        attachScreenshot(named: "largest-size-after-list-swipe-up")
        XCTAssertLessThan(sheetTop, window.height * 0.25,
                          "After a swipe up in the list the sheet's top is at \(sheetTop) of \(window.height) (the first row was at \(before)): the sheet did not grow from the list.")
    }

    func testLargestSize_largeDetent_noClippedText() throws {
        launch(detent: "large")
        waitForResults()
        try assertNoClippedText()
    }

    func testLargestSize_mediumDetent_noClippedText() throws {
        launch(detent: "medium")
        waitForResults()
        try assertNoClippedText()
    }
}
