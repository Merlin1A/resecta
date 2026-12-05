import XCTest

/// The box card on a screen: the walk through twelve seeded hand boxes (six
/// on each of the multipage fixture's first two pages, the sixth at the
/// page's foot), started at launch. The tools end it; Home and Settings end
/// it and Settings never presents over it; Done and a swipe down end it and
/// bring the page bar back; each step frames its box in the visible canvas;
/// a message raised in the walk is drawn above the card and outlives Done;
/// the count is one line under the row; the selection bar steps aside while
/// the card is up; the card's Delete removes the box with a notice and Undo;
/// and the walk follows a tapped box.
///
/// nonisolated: an XCUITest drives a separate process and touches no
/// @MainActor state.
nonisolated final class BoxWalkUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "--uitesting", "--loadTestDocument", "--multipageDoc", "--seedEditorBoxes", "--startBoxWalk",
        ]
    }

    override func tearDown() {
        app = nil
        super.tearDown()
    }

    // MARK: - Lookups

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private var card: XCUIElement { element("boxWalkCard") }
    private var counter: XCUIElement { element("boxWalkCounter") }
    private var pageBar: XCUIElement { element("pageNav") }
    private var selectionBar: XCUIElement { element("selectionBar") }
    private var delete: XCUIElement { app.buttons["boxWalkDelete"] }

    private func launchWalking() {
        app.launch()
        XCTAssertTrue(card.waitForExistence(timeout: 30), "The walk never started: no box card.")
        XCTAssertTrue(waitForLabel(counter, "Box 1 of 12, page 1"), "The walk did not start at box 1 of 12: \(counter.label)")
    }

    private func waitForLabel(_ element: XCUIElement, _ label: String, timeout: TimeInterval = 10) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    private func waitEnabled(_ element: XCUIElement, _ enabled: Bool, timeout: TimeInterval = 10) -> Bool {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isEnabled == %@", NSNumber(value: enabled)), object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    private func waitGone(_ element: XCUIElement, _ message: String) {
        XCTAssertTrue(element.waitForNonExistence(timeout: 10), message)
    }

    private func step(_ identifier: String, times: Int) {
        for _ in 0..<times { app.buttons[identifier].tap() }
    }

    /// Open the … menu and tap an item: by its label first, as the editor's
    /// other screen tests do (the system's menu, where the bar folds its
    /// items, serves no identifiers), by its identifier second.
    private func openOverflowAndTap(label: String, identifier: String) {
        let overflow = app.editorOverflowButton
        XCTAssertTrue(overflow.waitForExistence(timeout: 10), "The … menu button is missing.")
        overflow.tap()
        let byLabel = app.buttons[label].firstMatch
        if byLabel.waitForExistence(timeout: 5) {
            byLabel.tap()
            return
        }
        let byIdentifier = app.buttons[identifier].firstMatch
        XCTAssertTrue(byIdentifier.waitForExistence(timeout: 5),
                      "\(label) is missing: the … menu has neither its label nor \(identifier).")
        byIdentifier.tap()
    }

    /// Back out of the close dialog without closing: its Cancel row where it
    /// has one; on a phone it is a popover with none, so a tap outside it,
    /// well above its sheet. The dialog must then be gone.
    private func backOutOfCloseDialog(title: XCUIElement) {
        let cancel = app.buttons["Cancel"].firstMatch
        if cancel.waitForExistence(timeout: 2) {
            cancel.tap()
        } else {
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        }
        XCTAssertTrue(title.waitForNonExistence(timeout: 5), "Backing out must dismiss the close dialog.")
    }

    // MARK: - D2: a tool turned on ends the walk

    func testRectangleToolEndsTheWalk() {
        launchWalking()
        let draw = app.buttons["drawTool"].firstMatch
        XCTAssertTrue(draw.waitForExistence(timeout: 10), "The Rectangle tool is missing.")
        draw.tap()
        waitGone(card, "Turning the Rectangle tool on must end the walk and take the card down.")
    }

    func testAddToSelectionEndsTheWalk() {
        launchWalking()
        openOverflowAndTap(label: "Add to Selection", identifier: "selectMoreToggle")
        waitGone(card, "Turning Add to Selection on must end the walk and take the card down.")
    }

    // MARK: - D3: Home and Settings

    func testHomeEndsTheWalk() {
        launchWalking()
        openOverflowAndTap(label: "Home", identifier: "editorHomeButton")
        waitGone(card, "Home must end the walk.")
        let closeTitle = app.staticTexts["Close this document?"]
        XCTAssertTrue(closeTitle.waitForExistence(timeout: 10), "With hand boxes, Home asks before it closes.")
        backOutOfCloseDialog(title: closeTitle)
        XCTAssertFalse(card.waitForExistence(timeout: 3), "A walk is not parked: Cancel does not bring it back.")
    }

    func testSettingsEndsTheWalkAndNeverPresentsOverTheCard() {
        launchWalking()
        openOverflowAndTap(label: "Settings", identifier: "settings-button")
        XCTAssertTrue(element("settingsView").waitForExistence(timeout: 10), "Settings did not open.")
        XCTAssertFalse(card.exists, "Settings presented over the box card.")
        attachScreenshot(named: "box-walk-settings")
    }

    // MARK: - D5: Done and a swipe down

    func testDoneEndsTheWalkAndThePageBarReturns() {
        launchWalking()
        XCTAssertFalse(pageBar.exists, "The page bar must step aside while the card is up.")
        app.buttons["boxWalkDone"].tap()
        waitGone(card, "Done must end the walk.")
        XCTAssertTrue(pageBar.waitForExistence(timeout: 10), "The page bar must return after Done.")
    }

    func testSwipeDownEndsTheWalkAndThePageBarReturns() {
        launchWalking()
        let window = app.windows.firstMatch
        let top = card.frame.minY + 4
        window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: window.frame.midX, dy: top))
            .press(forDuration: 0.1, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.0)))
        waitGone(card, "A swipe down must end the walk.")
        XCTAssertTrue(pageBar.waitForExistence(timeout: 10), "The page bar must return after a swipe down.")
    }

    // MARK: - D8: each step frames its box in the visible canvas

    /// The visible canvas: from the navigation bar's foot to the card's top.
    private var band: CGRect {
        let navBar = app.navigationBars.firstMatch
        let top: CGFloat = navBar.exists ? navBar.frame.maxY : 116
        let window = app.windows.firstMatch.frame
        return CGRect(x: 0, y: top, width: window.width, height: card.frame.minY - top)
    }

    /// The element of box `n` of its page (the boxes were added in reading
    /// order), the one inside the visible canvas.
    private func box(_ n: Int) -> XCUIElement? {
        let matches = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Redaction box \(n)"))
        return matches.allElementsBoundByIndex.first { band.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
    }

    private func assertFramed(_ n: Int, centred: Bool, _ step: String, file: StaticString = #filePath, line: UInt = #line) {
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { [weak self] _, _ in self?.box(n) != nil }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [settled], timeout: 10), .completed,
                       "\(step): box \(n) is not in the visible canvas.", file: file, line: line)
        guard let framed = box(n) else { return }
        XCTAssertTrue(band.contains(framed.frame), "\(step): box \(n) at \(framed.frame) is not wholly in \(band).",
                      file: file, line: line)
        if centred {
            XCTAssertLessThanOrEqual(abs(framed.frame.midX - band.midX), 12, "\(step): off centre across.", file: file, line: line)
            XCTAssertLessThanOrEqual(abs(framed.frame.midY - band.midY), 12, "\(step): off centre down.", file: file, line: line)
        }
        // The selection bar steps aside during the walk: the card's Delete is
        // live exactly when one box is selected.
        XCTAssertTrue(waitEnabled(delete, true, timeout: 5), "\(step): the box is not selected.",
                      file: file, line: line)
    }

    func testEachStepFramesItsBox() {
        launchWalking()
        // Boxes 1 to 4 sit near the page's top and box 6 at its foot: the
        // framing stops at the page's edge for them. Box 5 is mid-page.
        assertFramed(1, centred: false, "the start")
        step("boxWalkNext", times: 4)
        XCTAssertTrue(waitForLabel(counter, "Box 5 of 12, page 1"))
        assertFramed(5, centred: true, "box 5")
        step("boxWalkNext", times: 1)
        XCTAssertTrue(waitForLabel(counter, "Box 6 of 12, page 1"))
        assertFramed(6, centred: false, "the box at the page's foot")
        step("boxWalkNext", times: 1)
        XCTAssertTrue(waitForLabel(counter, "Box 7 of 12, page 2"))
        assertFramed(1, centred: false, "the step across a page")
        step("boxWalkNext", times: 4)
        XCTAssertTrue(waitForLabel(counter, "Box 11 of 12, page 2"))
        assertFramed(5, centred: true, "box 5 of page 2")
        attachScreenshot(named: "box-walk-page-2")
    }

    // MARK: - D12, D13 (i): a message in the walk, and Done

    func testAMessageInTheWalkIsDrawnAboveTheCardAndOutlivesDone() {
        launchWalking()
        guard let first = box(1) else { return XCTFail("Box 1 is not in the visible canvas.") }
        first.press(forDuration: 1.0)
        let selectAll = app.buttons["Select All on Page"].firstMatch
        XCTAssertTrue(selectAll.waitForExistence(timeout: 5), "The long-press menu has no Select All on Page.")
        selectAll.tap()
        guard let again = box(1) else { return XCTFail("Box 1 left the visible canvas.") }
        again.press(forDuration: 1.0)
        let delete = app.buttons["Delete 6 Boxes"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "The long-press menu has no Delete 6 Boxes.")
        delete.tap()
        let notice = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Deleted 6 boxes.'")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 5), "Deleting six must show the message.")
        XCTAssertTrue(card.exists, "The walk ended with boxes left on page 2.")
        XCTAssertLessThanOrEqual(notice.frame.maxY, card.frame.minY,
                                 "The message at \(notice.frame) is not above the card at \(card.frame).")
        attachScreenshot(named: "box-walk-message-above-card")

        app.buttons["boxWalkDone"].tap()
        waitGone(card, "Done must end the walk.")
        XCTAssertTrue(notice.exists, "Done ended the message the root was drawing.")
        let undo = app.buttons["Undo action"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "The message must still offer Undo after Done.")
        undo.tap()
        let pageCount = element("pageNavCounter")
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "6 boxes"), object: pageCount)
        XCTAssertEqual(XCTWaiter().wait(for: [restored], timeout: 10), .completed,
                       "The message's Undo must put the six boxes back: \(pageCount.label)")
    }

    // MARK: - D14: the count is one line under the row

    func testTheCountIsOneLineUnderTheRow() {
        launchWalking()
        let buttons = ["boxWalkPrevious", "boxWalkNext", "boxWalkDone"].map { app.buttons[$0] }
        for button in buttons { XCTAssertTrue(button.exists, "\(button) is missing.") }
        let rowFoot = buttons.map { $0.frame.maxY }.max() ?? 0
        XCTAssertGreaterThanOrEqual(counter.frame.minY, rowFoot, "The line at \(counter.frame) is not under the row's buttons.")
        XCTAssertLessThanOrEqual(counter.frame.maxY, card.frame.maxY, "The line at \(counter.frame) leaves the card at \(card.frame).")
        XCTAssertLessThanOrEqual(abs(counter.frame.midX - card.frame.midX), 0.5, "The line is not centred across the card.")
        attachScreenshot(named: "box-walk-card-at-rest")
    }

    // MARK: - Delete on the card; the bar steps aside; the walk follows

    func testTheSelectionBarStepsAsideDuringTheWalk() {
        launchWalking()
        XCTAssertTrue(waitEnabled(delete, true), "The card's Delete is not live with the first box selected.")
        XCTAssertFalse(selectionBar.exists, "The selection bar must step aside at the first box.")
        step("boxWalkNext", times: 2)
        XCTAssertTrue(waitForLabel(counter, "Box 3 of 12, page 1"))
        XCTAssertTrue(waitEnabled(delete, true), "The card's Delete is not live at the third box.")
        XCTAssertFalse(selectionBar.exists, "The selection bar must step aside at the third box.")
    }

    func testTheCardsDeleteRemovesTheBoxWithANoticeAndUndo() {
        launchWalking()
        step("boxWalkNext", times: 2)
        XCTAssertTrue(waitForLabel(counter, "Box 3 of 12, page 1"))
        XCTAssertTrue(waitEnabled(delete, true))
        delete.tap()
        XCTAssertTrue(waitForLabel(counter, "Box 3 of 11, page 1"), "Delete did not move on to the next box: \(counter.label)")
        XCTAssertTrue(waitEnabled(delete, true), "The next box is not selected after Delete.")
        let notice = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Deleted 1 box.'")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 5), "Delete on the card must show the notice for one box.")
        XCTAssertTrue(app.buttons["Undo action"].firstMatch.waitForExistence(timeout: 5), "The notice must offer Undo.")
        attachScreenshot(named: "box-walk-delete-notice")
        app.buttons["undoButton"].firstMatch.tap()
        XCTAssertTrue(waitForLabel(counter, "Box 4 of 12, page 1"), "After Undo the walk is not on its box: \(counter.label)")
        XCTAssertTrue(waitEnabled(delete, false), "Two boxes are selected after Undo: Delete must be dimmed.")
    }

    func testTheWalkFollowsATappedBox() {
        launchWalking()
        // The pinch is made on the canvas: a pinch out made on the window
        // does not reach the canvas's zoom.
        let canvas = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Document editor'")).firstMatch
        canvas.pinch(withScale: 0.5, velocity: -1)
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { [weak self] _, _ in self?.box(5) != nil }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [settled], timeout: 10), .completed, "Box 5 is not on the screen.")
        guard let fifth = box(5) else { return }
        fifth.tap()
        XCTAssertTrue(waitForLabel(counter, "Box 5 of 12, page 1"), "The walk did not follow the tap: \(counter.label)")
        step("boxWalkNext", times: 1)
        XCTAssertTrue(waitForLabel(counter, "Box 6 of 12, page 1"), "The next arrow did not step on from it: \(counter.label)")
        assertFramed(6, centred: false, "the box after the followed one")
    }

    func testAfterDoneTheSelectionBarAndItsSilentDeleteReturn() {
        launchWalking()
        app.buttons["boxWalkDone"].tap()
        waitGone(card, "Done must end the walk.")
        // The card is gone, so the box is found on its own, not inside the band.
        let first = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Redaction box 1")).allElementsBoundByIndex
            .first { $0.isHittable }
        guard let first else { return XCTFail("Box 1 is not on the screen.") }
        first.tap()
        XCTAssertTrue(selectionBar.waitForExistence(timeout: 5), "The selection bar must return outside a walk.")
        let barDelete = app.buttons["selectionBarDelete"].firstMatch
        XCTAssertTrue(barDelete.exists, "The bar has no Delete.")
        barDelete.tap()
        let notice = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Deleted'")).firstMatch
        XCTAssertFalse(notice.waitForExistence(timeout: 3), "The bar's Delete of one box must post no notice.")
    }
}
