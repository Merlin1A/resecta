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
        guard let first = settledBox(1) else { return XCTFail("Box 1 is not in the visible canvas.") }
        first.press(forDuration: 1.0)
        let selectAll = app.buttons["Select All on Page"].firstMatch
        XCTAssertTrue(selectAll.waitForExistence(timeout: 5), "The long-press menu has no Select All on Page.")
        selectAll.tap()
        guard let again = settledBox(1) else { return XCTFail("Box 1 left the visible canvas.") }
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
        // Started from the … menu, as a person starts it: the walk is framed
        // on a canvas that already has its size.
        launchAtRest()
        reviewFromTheMenu()
        waitStarted("Box 1 of 12, page 1", "Review Boxes did not start the walk")
        guard let framed = settledBox(1) else { return XCTFail("Box 1 is not framed in the visible canvas.") }
        let framedWidth = framed.frame.width
        // The pinch is made on the canvas: a pinch out made on the window
        // does not reach the canvas's zoom.
        let canvas = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Document editor'")).firstMatch
        canvas.pinch(withScale: 0.5, velocity: -1)
        // The first pinch out zooms out: box 1 shows narrower than it was framed.
        let zoomedOut = XCTNSPredicateExpectation(predicate: NSPredicate { [weak self] _, _ in
            guard let first = self?.box(1) ?? self?.restingBox(1) else { return false }
            return first.frame.width < framedWidth * 0.8
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [zoomedOut], timeout: 10), .completed,
                       "The first pinch out did not zoom out: box 1 is \((box(1) ?? restingBox(1))?.frame.width ?? -1) pt wide, "
                           + "framed it was \(framedWidth) pt.")
        guard let fifth = settledBox(5) else { return XCTFail("Box 5 is not on the screen.") }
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
        let first = settledRestingBox(1)
        guard let first else { return XCTFail("Box 1 is not on the screen.") }
        first.tap()
        XCTAssertTrue(selectionBar.waitForExistence(timeout: 5), "The selection bar must return outside a walk.")
        let barDelete = app.buttons["selectionBarDelete"].firstMatch
        XCTAssertTrue(barDelete.exists, "The bar has no Delete.")
        barDelete.tap()
        let notice = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Deleted'")).firstMatch
        XCTAssertFalse(notice.waitForExistence(timeout: 3), "The bar's Delete of one box must post no notice.")
    }

    // MARK: - Where the walk starts, and where Done returns

    private var positionCounter: XCUIElement { element("pageNavCounter") }
    private var reviewCount: XCUIElement { app.buttons["pageNavReviewBoxes"] }

    /// The editor at rest: the seeded boxes (or none), no walk started.
    private func launchAtRest(boxes: Bool = true, extra: [String] = []) {
        app.launchArguments = ["--uitesting", "--loadTestDocument", "--multipageDoc"]
            + (boxes ? ["--seedEditorBoxes"] : []) + extra
        app.launch()
        XCTAssertTrue(positionCounter.waitForExistence(timeout: 30), "The editor never showed its page bar.")
    }

    /// Box `n` of the page shown, found on its own (no card to bound the canvas).
    private func restingBox(_ n: Int) -> XCUIElement? {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Redaction box \(n)"))
            .allElementsBoundByIndex.first { $0.isHittable }
    }

    /// The element `locate` gives once it is still: there, and its frame the
    /// same across two reads half a second apart. nil when none comes within
    /// `timeout`, so the caller fails as it always did.
    private func settled(timeout: TimeInterval = 10, _ locate: () -> XCUIElement?) -> XCUIElement? {
        let end = Date().addingTimeInterval(timeout)
        var last: CGRect?
        while Date() < end {
            if let element = locate() {
                let frame = element.frame
                if frame == last { return element }
                last = frame
            } else {
                last = nil
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        return nil
    }

    /// Box `n` of the page shown, found on its own, once it is hittable and still.
    private func settledRestingBox(_ n: Int, timeout: TimeInterval = 10) -> XCUIElement? {
        settled(timeout: timeout) { restingBox(n) }
    }

    /// Box `n` inside the visible canvas, once it is still.
    private func settledBox(_ n: Int, timeout: TimeInterval = 10) -> XCUIElement? {
        settled(timeout: timeout) { box(n) }
    }

    /// Waits, up to `timeout`, until the elements' frames are the same across
    /// two reads half a second apart; the checks after it read them as before.
    private func waitStill(_ elements: [XCUIElement], timeout: TimeInterval = 10) {
        let end = Date().addingTimeInterval(timeout)
        var last: [CGRect] = []
        while Date() < end {
            let frames = elements.map { $0.frame }
            if frames == last { return }
            last = frames
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
    }

    private func waitStarted(_ label: String, _ message: String) {
        XCTAssertTrue(card.waitForExistence(timeout: 10), "\(message): no box card.")
        XCTAssertTrue(waitForLabel(counter, label), "\(message): \(counter.label)")
    }

    /// The … menu's Review Boxes row: by its identifier where the editor's
    /// own menu serves it, by its label in the system's menu, where the bar
    /// folds its items and serves no identifiers; never the page bar's
    /// control of the same name.
    private var reviewBoxesRow: XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ OR (label == %@ AND identifier != %@)",
                                         "reviewBoxesMenuItem", "Review Boxes", "pageNavReviewBoxes")).firstMatch
    }

    private func reviewFromTheMenu() {
        let overflow = app.editorOverflowButton
        XCTAssertTrue(overflow.waitForExistence(timeout: 10), "The … button never appeared.")
        overflow.tap()
        let row = reviewBoxesRow
        XCTAssertTrue(row.waitForExistence(timeout: 5), "The … menu has no Review Boxes.")
        row.tap()
    }

    private func swipeTheCardDown() {
        let window = app.windows.firstMatch
        let top = card.frame.minY + 4
        window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: window.frame.midX, dy: top))
            .press(forDuration: 0.1, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.0)))
    }

    private func assertAtFit(_ before: CGRect, _ step: String, file: StaticString = #filePath, line: UInt = #line) {
        let back = XCTNSPredicateExpectation(predicate: NSPredicate { [weak self] _, _ in
            guard let box = self?.restingBox(1) else { return false }
            return abs(box.frame.minX - before.minX) <= 2 && abs(box.frame.minY - before.minY) <= 2
                && abs(box.frame.width - before.width) <= 2
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [back], timeout: 10), .completed,
                       "\(step): box 1 at \(restingBox(1)?.frame ?? .null), at fit it was \(before).", file: file, line: line)
    }

    func testTheCountStartsTheWalk() {
        launchAtRest()
        XCTAssertEqual(positionCounter.label, "Page 1 of 23, 6 boxes")
        reviewCount.tap()
        waitStarted("Box 1 of 12, page 1", "The count did not start the walk")
    }

    func testThePositionStillOpensThePageMenu() {
        launchAtRest()
        positionCounter.tap()
        XCTAssertTrue(app.buttons["Go to Page…"].firstMatch.waitForExistence(timeout: 5), "The page menu did not open.")
        XCTAssertFalse(card.exists, "The position started a walk.")
    }

    func testReviewBoxesLeadsTheMenuAndStartsTheWalk() {
        launchAtRest()
        let overflow = app.editorOverflowButton
        XCTAssertTrue(overflow.waitForExistence(timeout: 10))
        overflow.tap()
        let row = reviewBoxesRow
        XCTAssertTrue(row.waitForExistence(timeout: 5), "The … menu has no Review Boxes.")
        let select = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Select'")).firstMatch
        if select.exists {
            XCTAssertLessThan(row.frame.minY, select.frame.minY, "Review Boxes is not the first row.")
        }
        row.tap()
        waitStarted("Box 1 of 12, page 1", "The menu did not start the walk")
    }

    func testAStartTurnsTheToolAndTheModeOff() {
        launchAtRest()
        let tool = app.buttons["drawTool"]
        XCTAssertTrue(tool.waitForExistence(timeout: 10))
        tool.tap()
        reviewFromTheMenu()
        waitStarted("Box 1 of 12, page 1", "The menu did not start the walk with the tool on")
        XCTAssertFalse((tool.value as? String) == "Drawing mode active" || tool.label.contains("Drawing mode active"),
                       "The tool is still on: \(tool.label) \(tool.value as? String ?? "")")
        app.buttons["boxWalkDone"].tap()
        waitGone(card, "Done must end the walk.")

        openOverflowAndTap(label: "Add to Selection", identifier: "selectMoreToggle")
        XCTAssertTrue(element("addModeCapsule").waitForExistence(timeout: 5), "Add to Selection did not turn on.")
        reviewCount.tap()
        waitStarted("Box 1 of 12, page 1", "The count did not start the walk with Add to Selection on")
        XCTAssertFalse(element("addModeCapsule").exists, "Add to Selection is still on.")
    }

    func testAnUndoPostedBeforeTheWalkSurvivesItsStart() {
        launchAtRest()
        guard let first = settledRestingBox(1) else { return XCTFail("Box 1 is not on the screen.") }
        first.press(forDuration: 1.0)
        let selectAll = app.buttons["Select All on Page"].firstMatch
        XCTAssertTrue(selectAll.waitForExistence(timeout: 5))
        selectAll.tap()
        guard let again = settledRestingBox(1) else { return XCTFail("Box 1 left the screen.") }
        again.press(forDuration: 1.0)
        let delete = app.buttons["Delete 6 Boxes"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        let notice = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Deleted 6 boxes.'")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        reviewCount.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 10), "The walk did not start from page 1's count.")
        XCTAssertTrue(notice.exists, "The walk's start ended the notice.")
        let undo = app.buttons["Undo action"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
        // The walk's order was fixed at its start, without the six deleted
        // before it: the notice's Undo puts them back and the walk keeps its
        // own count and box.
        XCTAssertTrue(waitForLabel(counter, "Box 1 of 6, page 2"), "The walk's count moved with the Undo: \(counter.label)")
        app.buttons["boxWalkDone"].tap()
        waitGone(card, "Done must end the walk.")
        XCTAssertTrue(waitForLabel(positionCounter, "Page 1 of 23, 6 boxes"),
                      "The notice's Undo did not put the six boxes back on page 1: \(positionCounter.label)")
    }

    func testDoneReturnsToTheStartPageAtFit() {
        launchAtRest()
        guard let atFit = settledRestingBox(1)?.frame else { return XCTFail("Box 1 is not on the screen.") }
        reviewCount.tap()
        waitStarted("Box 1 of 12, page 1", "The count did not start the walk")
        step("boxWalkNext", times: 6)
        XCTAssertTrue(waitForLabel(counter, "Box 7 of 12, page 2"))
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        app.buttons["boxWalkDone"].tap()
        waitGone(card, "Done must end the walk.")
        XCTAssertTrue(waitForLabel(positionCounter, "Page 1 of 23, 6 boxes"), "Done did not return to page 1: \(positionCounter.label)")
        assertAtFit(atFit, "after Done")
        XCTAssertFalse(selectionBar.exists, "A box is still selected after Done.")
        XCTAssertTrue(pageBar.exists, "The page bar did not return.")
    }

    func testASwipeStraightAfterAStepReturnsAtFit() {
        launchAtRest()
        app.buttons["pageNavNext"].tap()
        XCTAssertTrue(waitForLabel(positionCounter, "Page 2 of 23, 6 boxes"))
        guard let atFit = settledRestingBox(1)?.frame else { return XCTFail("Box 1 of page 2 is not on the screen.") }
        app.windows.firstMatch.pinch(withScale: 3, velocity: 1)
        reviewFromTheMenu()
        waitStarted("Box 7 of 12, page 2", "The menu did not start the walk on page 2")
        step("boxWalkNext", times: 2)
        swipeTheCardDown()
        waitGone(card, "A swipe down must end the walk.")
        XCTAssertTrue(waitForLabel(positionCounter, "Page 2 of 23, 6 boxes"), "The swipe did not return to page 2: \(positionCounter.label)")
        assertAtFit(atFit, "after the swipe")
        XCTAssertFalse(selectionBar.exists, "A box is still selected after the swipe.")
    }

    func testWithNoBoxNeitherWayInIsLive() {
        launchAtRest(boxes: false)
        XCTAssertTrue(reviewCount.exists, "The count is not a control.")
        XCTAssertFalse(reviewCount.isEnabled, "The count is live with no box.")
        app.editorOverflowButton.tap()
        let row = reviewBoxesRow
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Review Boxes is hidden with no box: the rows would move.")
        XCTAssertFalse(row.isEnabled, "Review Boxes is live with no box.")
    }

    func testTheBarsOrder() {
        launchAtRest()
        let order = ["pageNavMarkWholePage", "pageNavPrevious", "pageNavCounter", "pageNavReviewBoxes", "pageNavNext"]
            .map { element($0) }
        for item in order { XCTAssertTrue(item.exists, "\(item) is missing.") }
        waitStill(order)
        let xs = order.map { $0.frame.midX }
        XCTAssertEqual(xs, xs.sorted(), "The bar's order: the whole-page control, Previous, the position, Review Boxes, Next.")
        XCTAssertEqual(reviewCount.label, "Review Boxes")
    }

    func testFromAPageWithNoBoxTheWalkGoesRoundAndDoneReturnsThere() {
        launchAtRest()
        app.buttons["pageNavNext"].tap()
        app.buttons["pageNavNext"].tap()
        XCTAssertTrue(waitForLabel(positionCounter, "Page 3 of 23, 0 boxes"))
        XCTAssertTrue(reviewCount.isEnabled, "The count is not live on a page with no box.")
        reviewCount.tap()
        waitStarted("Box 1 of 12, page 1", "The walk did not go round to the first box")
        app.buttons["boxWalkDone"].tap()
        waitGone(card, "Done must end the walk.")
        XCTAssertTrue(waitForLabel(positionCounter, "Page 3 of 23, 0 boxes"), "Done did not return to page 3: \(positionCounter.label)")
        XCTAssertFalse(selectionBar.exists, "A box is still selected after Done.")
    }

    func testAtTheAccessibilitySizesTheTwoHalvesStackAndKeepTheirTargets() {
        var heights: [String] = []
        for (name, category) in [("AX1", "UICTContentSizeCategoryAccessibilityM"),
                                 ("AX3", "UICTContentSizeCategoryAccessibilityXL"),
                                 ("AX5", "UICTContentSizeCategoryAccessibilityXXXL")] {
            app.terminate()
            launchAtRest(extra: ["-UIPreferredContentSizeCategoryName", category])
            waitStill([positionCounter, reviewCount])
            let position = positionCounter.frame, count = reviewCount.frame
            XCTAssertGreaterThanOrEqual(position.height, 45.5, "\(name): the position is \(position)")
            XCTAssertGreaterThanOrEqual(position.width, 45.5, "\(name): the position is \(position)")
            XCTAssertGreaterThanOrEqual(count.height, 45.5, "\(name): the count is \(count)")
            XCTAssertGreaterThanOrEqual(count.width, 45.5, "\(name): the count is \(count)")
            XCTAssertGreaterThanOrEqual(count.minY, position.maxY - 0.5, "\(name): not stacked, or overlapping")
            heights.append("\(name) bar \(pageBar.frame.height) position \(position.height) count \(count.height)")
            attachScreenshot(named: "page-bar-\(name)")
        }
        let record = XCTAttachment(string: heights.joined(separator: "\n"))
        record.name = "page-bar-heights"
        record.lifetime = .keepAlways
        add(record)
    }
}
