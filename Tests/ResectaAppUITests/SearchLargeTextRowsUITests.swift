import XCTest

/// Search at the largest text size (Accessibility XXXL): the results list
/// keeps at least two hittable rows at the large detent and one at the
/// medium, every control stays reachable from the sheet as it opens
/// (hittable, or hittable after one swipe up in the list or in the top
/// area; the mode tabs are one menu at this size, and it opens to every mode), and the sheet's text is not clipped. The route is
/// the widened-box notice's, without the widen hook: the multi-page test
/// document with the seeded "Amount" query.
///
/// nonisolated for the same reason as `SearchDetentLayoutUITests`: an
/// XCUITest drives a separate process and touches no @MainActor state.
nonisolated final class SearchLargeTextRowsUITests: XCTestCase {

    private var app: XCUIApplication!
    private var detent = "large"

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
        self.detent = detent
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

    /// The mode control at these sizes: from Accessibility 4 up the three
    /// tabs fold into one menu, `Picker("Mode")` in the menu style
    /// (`SearchModeContainer.menuFallbackThreshold`), so there are no tabs
    /// to reach. It is one button read as "Mode, Search mode": the
    /// picker's title, then the container's `accessibilityLabel`, as the
    /// element tree at this size reads it.
    private var modeMenu: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", "Mode, Search mode")).firstMatch
    }

    /// The mode menu opens to the other two modes. Opening it leaves the
    /// sheet changed, so `fresh` is cleared.
    private func modeMenuOffersEveryMode(fresh: inout Bool) -> Bool {
        let menu = modeMenu
        guard reachable(menu, inTopArea: true, fresh: &fresh) else {
            // What the top area holds, so a name that differs shows in the run.
            let tree = XCTAttachment(string: topArea.exists ? topArea.debugDescription : app.debugDescription)
            tree.name = "largest-size-top-area-tree"
            tree.lifetime = .keepAlways
            add(tree)
            return false
        }
        menu.tap()
        fresh = false
        let option = { (title: String) in
            self.app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", title)).firstMatch
        }
        let offered = option("Regex").waitForExistence(timeout: 5) && option("Multi-term").exists
        if !offered { attachScreenshot(named: "largest-size-mode-menu") }
        return offered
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
        if detent == "medium" { drawBackToMedium(file: file, line: line) }
    }

    /// The medium cases launch at the medium detent, but the sheet rises
    /// to large when the first results arrive
    /// (`shouldRaiseDetentForArrivedResults`), so without this they read
    /// the large detent. Once the results are in (the rise fires only on
    /// their arrival) the sheet is drawn down by its grabber to the
    /// medium detent, and the Dismiss button's place, in the window's
    /// middle band, says it stands there.
    private func drawBackToMedium(file: StaticString = #filePath, line: UInt = #line) {
        let window = app.windows.firstMatch
        let dismiss = app.buttons["searchDismissButton"].firstMatch
        XCTAssertTrue(dismiss.waitForExistence(timeout: 10), "No Dismiss button on the sheet.", file: file, line: line)
        let atMedium = {
            dismiss.frame.minY > window.frame.height * 0.3 && dismiss.frame.minY < window.frame.height * 0.7
        }
        for _ in 0..<2 where !atMedium() {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08))
                .press(forDuration: 0.1, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)))
            RunLoop.current.run(until: Date().addingTimeInterval(2))
        }
        if !atMedium() { attachScreenshot(named: "largest-size-not-at-medium") }
        XCTAssertTrue(atMedium(),
                      "The sheet is not at the medium detent: Dismiss at \(dismiss.frame.minY) of \(window.frame.height).",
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

    /// Whether the element shows where it can be tapped: its centre inside
    /// what clips it (the top area's view for a control that lives there,
    /// else the window), and hittable. A control scrolled out of the top
    /// area keeps a frame with no point to tap, and asking XCUITest whether
    /// it is hittable then fails the test instead of answering no.
    private func shows(_ element: XCUIElement, inTopArea: Bool) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        guard !frame.isEmpty else { return false }
        let clip = inTopArea && topArea.exists ? topArea.frame : app.windows.firstMatch.frame
        return clip.contains(CGPoint(x: frame.midX, y: frame.midY)) && element.isHittable
    }

    /// The sheet as it opens, again: a fresh launch at this case's detent.
    private func reopen() {
        launch(detent: detent)
        waitForResults()
    }

    /// Reachable from the sheet as it opens: hittable at once, or after one
    /// swipe up in the list, or after one swipe up in the top area. Each
    /// swipe starts from a fresh sheet, so no swipe builds on another. No
    /// swipe goes down: at the list's top that shrinks or closes the sheet
    /// and brings nothing into view. Returns whether the sheet was left as
    /// it opened.
    private func reachable(_ element: XCUIElement, inTopArea: Bool, fresh: inout Bool) -> Bool {
        if !fresh { reopen(); fresh = true }
        if shows(element, inTopArea: inTopArea) { return true }
        let swipes: [() -> Void] = [
            { self.dragInList(from: 0.7, to: 0.2) },
            { self.dragInTopArea(from: 0.8, to: 0.2) },
        ]
        for swipe in swipes {
            if !fresh { reopen() }
            swipe()
            fresh = false
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            if shows(element, inTopArea: inTopArea) { return true }
        }
        return false
    }

    /// The controls a user needs on the sheet, by the names they are
    /// read by: the search field, Previous and Next result, the first
    /// row (its selection circle sits inside the row's merged element),
    /// Apply and the sheet's close; then the mode menu, which must open
    /// to Multi-term and Regex.
    private func assertEveryControlReachable(file: StaticString = #filePath, line: UInt = #line) {
        let controls: [(String, XCUIElement, inTopArea: Bool)] = [
            ("search field", app.textFields["Search text"], true),
            ("Previous result", app.buttons["resultNavPrevious"], false),
            ("Next result", app.buttons["resultNavNext"], false),
            ("first row's selection", rows.firstMatch, false),
            ("Apply", app.buttons["searchApplyButton"], true),
            ("close", app.buttons["searchDismissButton"], true),
        ]
        var missed: [String] = []
        var fresh = true
        for (name, element, inTopArea) in controls
        where !reachable(element, inTopArea: inTopArea, fresh: &fresh) {
            missed.append(name)
        }
        if !modeMenuOffersEveryMode(fresh: &fresh) { missed.append("mode menu (Multi-term, Regex)") }
        if !missed.isEmpty { attachScreenshot(named: "largest-size-unreachable") }
        XCTAssertTrue(missed.isEmpty, "Not reachable at the largest text size: \(missed.joined(separator: ", ")).",
                      file: file, line: line)
    }

    /// Previous and Next show where they can be tapped as the sheet
    /// opens, with no swipe: they stand below the scrolling part of the
    /// top area.
    private func assertResultChevronsShowWithoutAScroll(file: StaticString = #filePath, line: UInt = #line) {
        for (name, id) in [("Previous", "resultNavPrevious"), ("Next", "resultNavNext")] {
            XCTAssertTrue(shows(app.buttons[id], inTopArea: false),
                          "\(name) result cannot be tapped as the sheet opens, without a scroll.", file: file, line: line)
        }
    }

    /// Two result rows drawn whole as the sheet opens at the large detent
    /// (the page header is left out at this size, so it does not push the
    /// second row under the footer): each starts at or below the foot of the result chevrons (the top
    /// area's lowest control) and ends at or above the list's foot (the
    /// footer sits below the list). The frames read are attached and
    /// logged, so a run shows the numbers.
    private func assertTwoRowsDrawnWhole(file: StaticString = #filePath, line: UInt = #line) {
        let next = app.buttons["resultNavNext"]
        let list = searchResultsList
        XCTAssertTrue(next.exists && list.exists, "No Next result or no list to measure.", file: file, line: line)
        let firstTwo = rows.allElementsBoundByIndex.prefix(2).map { $0.frame }
        XCTAssertEqual(firstTwo.count, 2, "Fewer than two result rows on the sheet.", file: file, line: line)
        let top = max(topArea.exists ? topArea.frame.maxY : 0, next.frame.maxY)
        let foot = list.frame.maxY
        let report = "AX5 large detent: window \(app.windows.firstMatch.frame); top area \(topArea.frame); "
            + "Next \(next.frame); list \(list.frame); rows "
            + firstTwo.map { "y \($0.minY)-\($0.maxY)" }.joined(separator: ", ")
        print("LARGEST SIZE ROWS MEASURED \(report)")
        let attachment = XCTAttachment(string: report)
        attachment.name = "largest-size-large-detent-rows"
        attachment.lifetime = .keepAlways
        add(attachment)
        for (i, frame) in firstTwo.enumerated() {
            XCTAssertGreaterThanOrEqual(frame.minY, top - 1,
                                        "Row \(i + 1) starts at \(frame.minY), above the chevrons' foot at \(top).", file: file, line: line)
            XCTAssertLessThanOrEqual(frame.maxY, foot + 1,
                                     "Row \(i + 1) ends at \(frame.maxY), below the list's foot at \(foot).", file: file, line: line)
        }
    }

    /// The page header left out at this size leaves nothing for
    /// VoiceOver to stop on: no "Page N" text in the list, and the list's
    /// first element starts where the first result row starts, so no
    /// empty header element stands above it.
    private func assertNoPageHeaderElement(file: StaticString = #filePath, line: UInt = #line) {
        let list = searchResultsList
        let names = list.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Page '")).count
        let children = list.children(matching: .any).allElementsBoundByIndex
        let report = children.prefix(4).map { "\($0.elementType.rawValue) '\($0.identifier)' '\($0.label)' y \($0.frame.minY)" }
            .joined(separator: "; ")
        print("LARGEST SIZE LIST CHILDREN \(report)")
        XCTAssertEqual(names, 0, "The list names \(names) pages at this size, where the header is left out.", file: file, line: line)
        let firstRow = rows.firstMatch
        XCTAssertTrue(firstRow.exists && !children.isEmpty, "No result row or no list element to compare.", file: file, line: line)
        let firstTop = children.first?.frame.minY ?? 0
        XCTAssertLessThanOrEqual(abs(firstTop - firstRow.frame.minY), 1,
                                 "The list's first element starts at \(firstTop), not at the first row (\(firstRow.frame.minY)): \(report).",
                                 file: file, line: line)
    }

    private func assertNoClippedText() throws {
        try app.performAccessibilityAudit(for: .textClipped)
    }

    func testLargestSize_largeDetent_twoResultRowsHittable() {
        launch(detent: "large")
        waitForResults()
        let hittable = hittableRowCount()
        attachScreenshot(named: "largest-size-large-detent")
        XCTAssertGreaterThanOrEqual(hittable, 2, "At the large detent \(hittable) result rows are hittable; two are needed.")
        assertResultChevronsShowWithoutAScroll()
        assertTwoRowsDrawnWhole()
        assertNoPageHeaderElement()
    }

    func testLargestSize_mediumDetent_oneResultRowHittable() {
        launch(detent: "medium")
        waitForResults()
        let hittable = hittableRowCount()
        attachScreenshot(named: "largest-size-medium-detent")
        XCTAssertGreaterThanOrEqual(hittable, 1, "At the medium detent no result row is hittable.")
        assertResultChevronsShowWithoutAScroll()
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
