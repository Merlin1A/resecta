import XCTest

/// The notice place above the results as a user meets it: one notice,
/// whole or folded to its first sentence by the room it has, an arrow to
/// the details when a second notice holds, a page chip there that parks the
/// sheet on its page, the notice held in place while a new search runs, and
/// the parked strip's caution mark. `--uitestNoticeSeed=` (a DEBUG launch
/// hook) adds the facts once a run has ended; `--uitestWidenPage=` marks a
/// page's results widened.
///
/// nonisolated for the same reason as `SearchDetentLayoutUITests`: an
/// XCUITest drives a separate process and touches no @MainActor state.
nonisolated final class SearchNoticePlaceUITests: XCTestCase {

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

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func launch(_ extra: [String], query: String = "Amount") {
        app.launchArguments = [
            "--uitesting", "--loadTestDocument", "--multipageDoc", "--openSearchSheet", "--searchQuery=\(query)",
        ] + extra
        app.launch()
    }

    /// Raise a parked sheet until its Dismiss can be tapped, as the editor
    /// chrome tests do.
    private func raiseSheetToDismiss() -> XCUIElement? {
        let window = app.windows.firstMatch
        let dismiss = app.buttons.matching(identifier: "searchDismissButton").firstMatch
        for _ in 0..<3 {
            let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95))
            let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            start.press(forDuration: 0.1, thenDragTo: end)
            if dismiss.waitForExistence(timeout: 3), dismiss.isHittable { return dismiss }
        }
        return nil
    }

    private static let tooLarge7 = "Page 7 was too large to scan for text \u{2014} image content there was not searched."

    /// Whether a run is going: its progress line shows.
    private var isSearching: Bool {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Scanning page'")).firstMatch.exists
    }

    /// A condition read from the elements, checked every tenth of a second.
    /// (A predicate on a frame's parts never matches: an element's frame is
    /// not read by key path.)
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return false }
            usleep(100_000)
        }
        return true
    }

    /// Some simulators never bring the software keyboard on screen; there
    /// the keyboard tests skip and say why (a skip is not a pass). The
    /// sheet's field can hold focus from launch, where a tap brings no
    /// keyboard; one typed letter brings it, and starts a new run.
    private func requireKeyboard(typingInto field: XCUIElement) throws {
        let keyboard = app.keyboards.firstMatch
        if !keyboard.waitForExistence(timeout: 4) {
            field.typeText("s")
            _ = keyboard.waitForExistence(timeout: 8)
        }
        let onScreen = keyboard.exists && keyboard.frame.minY < app.windows.firstMatch.frame.maxY - 100
        #if targetEnvironment(simulator)
        try XCTSkipUnless(onScreen, "No software keyboard on this simulator, so the notice cannot be judged with the keyboard up.")
        #else
        XCTAssertTrue(onScreen, "Software keyboard is not on screen.")
        #endif
    }

    func testOneNotice_showsWholeAboveTheResults() {
        launch(["--searchDetent=large", "--uitestNoticeSeed=tooLarge:6"])
        let notice = element("ocrSkipBanner")
        XCTAssertTrue(notice.waitForExistence(timeout: 30), "The notice never came up.")
        XCTAssertEqual(notice.label, Self.tooLarge7)
        XCTAssertNotEqual(notice.elementType, .button, "Alone and within its room, the notice has no control.")
        let firstRow = app.cells.firstMatch
        XCTAssertTrue(firstRow.waitForExistence(timeout: 10))
        XCTAssertLessThan(notice.frame.minY, firstRow.frame.minY, "The notice stands above the results.")
        attachScreenshot(named: "notice-one")
    }

    func testTwoNotices_theArrowOpensTheList_andAPageChipParksOnThatPage() {
        launch(["--searchDetent=large", "--uitestNoticeSeed=tooLarge:6", "--uitestWidenPage=0"])
        let notice = element("ocrSkipBanner")
        XCTAssertTrue(notice.waitForExistence(timeout: 30))
        XCTAssertEqual(notice.elementType, .button, "With a second notice the first opens the details.")
        XCTAssertFalse(element("widenedBoxBanner").exists, "A second notice never stacks.")
        notice.tap()
        let details = element("noticeDetailsSheet")
        XCTAssertTrue(details.waitForExistence(timeout: 10), "The details never opened.")
        XCTAssertTrue(app.staticTexts["Not Searched"].exists)
        XCTAssertTrue(app.staticTexts[Self.tooLarge7].exists || element(Self.tooLarge7).exists
                      || app.descendants(matching: .any)
                        .matching(NSPredicate(format: "label CONTAINS 'too large to scan'")).firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'drawn larger than their words'")).firstMatch.exists)
        attachScreenshot(named: "notice-details")
        app.buttons["Go to page 7"].firstMatch.tap()
        XCTAssertTrue(details.waitForNonExistence(timeout: 10), "The chip did not close the details.")
        XCTAssertTrue(element("compactFloatStrip").waitForExistence(timeout: 10), "The chip did not park the sheet.")
        // The page bar steps aside while the sheet is parked; it comes back,
        // on the page shown, once the sheet is dismissed.
        let dismiss = raiseSheetToDismiss()
        XCTAssertNotNil(dismiss, "The sheet's Dismiss never appeared after the raise.")
        dismiss?.tap()
        let onPage7 = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label BEGINSWITH 'Page 7 of'"), object: element("pageNavCounter"))
        XCTAssertEqual(XCTWaiter().wait(for: [onPage7], timeout: 10), .completed, "Page 7 is not the page shown.")
    }

    func testKeyboardUp_theLimitShowsItsFirstSentence() throws {
        launch(["--searchDetent=large", "--uitestNoticeSeed=limit:20/23"])
        let notice = element("resultLimitNotice")
        XCTAssertTrue(notice.waitForExistence(timeout: 30))
        XCTAssertTrue(notice.label.hasPrefix("Showing first 1,000 results. Search stopped at page 20 of 23"),
                      "The notice reads \"\(notice.label)\".")
        let restHeight = notice.frame.height
        let field = app.textFields["Search text"]
        field.tap()
        try requireKeyboard(typingInto: field)
        XCTAssertTrue(notice.waitForExistence(timeout: 30))
        XCTAssertTrue(waitUntil(timeout: 30) { !self.isSearching }, "The run did not end.")
        XCTAssertLessThanOrEqual(notice.frame.height, restHeight - 20, "With the keyboard up the notice takes one line.")
        XCTAssertEqual(notice.elementType, .button, "A cut notice opens the details.")
        attachScreenshot(named: "notice-limit-keyboard")
        app.keyboards.buttons["Return"].firstMatch.tap()
        XCTAssertTrue(waitUntil(timeout: 10) { notice.frame.height >= restHeight - 1 }, "The notice is whole again.")
    }

    func testNothingFound_theNoticeStaysAboveTheEmptyState() {
        launch(["--searchDetent=large", "--uitestNoticeSeed=tooLarge:6"], query: "Zqx")
        let notice = element("ocrSkipBanner")
        XCTAssertTrue(notice.waitForExistence(timeout: 30))
        let empty = app.staticTexts["No matches"]
        XCTAssertTrue(empty.waitForExistence(timeout: 10))
        XCTAssertLessThan(notice.frame.minY, empty.frame.minY)
    }

    // On the main actor: a screen snapshot is read there.
    @MainActor
    func testANewRun_keepsTheNoticeInPlace() {
        launch(["--searchDetent=large", "--uitestNoticeSeed=tooLarge:6"])
        let notice = element("ocrSkipBanner")
        XCTAssertTrue(notice.waitForExistence(timeout: 30))
        // The keyboard first, where the simulator shows one, and the run its
        // letter starts brought to its end: then the place is read, and a
        // second letter's run must leave it where it is.
        let field = app.textFields["Search text"]
        field.tap()
        field.typeText("s")
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 5)
        XCTAssertTrue(waitUntil(timeout: 30) { !self.isSearching }, "The first run did not end.")
        sleep(1)
        let top = notice.frame.minY
        field.typeText("s")
        // The toolbar's searching row stands above the place while a run is in
        // progress, so the place itself comes down by that row and goes back
        // when the run ends. The notice must not move within its place: under
        // the row it keeps one distance from the row's foot, and with no run
        // it stands where it stood. Each sample is one snapshot of the screen.
        var underRow: CGFloat?
        var sawTheRun = false
        let deadline = Date().addingTimeInterval(2)
        repeat {
            guard let screen = try? app.snapshot() else { continue }
            guard let shown = Self.first(in: screen, where: { $0.identifier == "ocrSkipBanner" }) else {
                XCTFail("The notice left while the new search ran."); return
            }
            if let row = Self.first(in: screen, where: { $0.elementType == .staticText && $0.label.hasPrefix("Scanning page") }) {
                sawTheRun = true
                let gap = shown.frame.minY - row.frame.maxY
                XCTAssertGreaterThanOrEqual(gap, 0, "The notice stood over the searching row.")
                if let underRow {
                    XCTAssertEqual(gap, underRow, accuracy: 1, "The notice moved in its place while the new search ran.")
                } else {
                    underRow = gap
                }
            } else {
                XCTAssertEqual(shown.frame.minY, top, accuracy: 1, "The notice moved while no search ran.")
            }
            usleep(50_000)
        } while Date() < deadline
        XCTAssertTrue(sawTheRun, "No sample caught the new search running.")
    }

    private static func first(in node: XCUIElementSnapshot, where match: (XCUIElementSnapshot) -> Bool) -> XCUIElementSnapshot? {
        if match(node) { return node }
        for child in node.children {
            if let found = first(in: child, where: match) { return found }
        }
        return nil
    }

    func testParkedStrip_carriesTheMark_besideTheArrows() {
        launch(["--searchDetent=compact", "--uitestNoticeSeed=tooLarge:6"])
        let mark = element("parkedStripNoticeMark")
        XCTAssertTrue(mark.waitForExistence(timeout: 30), "The parked strip has no mark.")
        XCTAssertEqual(mark.label, Self.tooLarge7)
        let previous = app.buttons.matching(identifier: "resultNavPrevious").element
        XCTAssertTrue(previous.waitForExistence(timeout: 10))
        XCTAssertLessThanOrEqual(mark.frame.maxX, previous.frame.minX + 1, "The mark stands before the arrows.")
        for other in app.buttons.allElementsBoundByIndex where other.identifier != "parkedStripNoticeMark" && other.isHittable {
            XCTAssertFalse(mark.frame.insetBy(dx: 1, dy: 1).intersects(other.frame) && other.frame.width < 200,
                           "The mark meets \(other.identifier).")
        }
        attachScreenshot(named: "notice-strip-mark")
        mark.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "searchDismissButton").element.waitForExistence(timeout: 10), "The mark did not raise the sheet.")
        XCTAssertTrue(element("ocrSkipBanner").waitForExistence(timeout: 10))
    }

    func testParkedStrip_carriesTheMark_whenNothingWasFound() {
        launch(["--searchDetent=compact", "--uitestNoticeSeed=tooLarge:6"], query: "Zqx")
        let mark = element("parkedStripNoticeMark")
        XCTAssertTrue(mark.waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons.matching(identifier: "resultNavNext").element.exists)
        let title = app.staticTexts["Search"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        let withMark = title.frame
        app.terminate()
        launch(["--searchDetent=compact"], query: "Zqx")
        let plain = app.staticTexts["Search"].firstMatch
        XCTAssertTrue(plain.waitForExistence(timeout: 30))
        XCTAssertFalse(element("parkedStripNoticeMark").exists)
        // The mark is an overlay before the title, centred on it and taller
        // than it, and the title's element may report a frame that takes the
        // overlay in; where the words stand is read from the edge the mark is
        // not on, and from the middle the overlay shares with them.
        print("strip title with the mark \(withMark), without \(plain.frame)")
        XCTAssertEqual(plain.frame.maxX, withMark.maxX, accuracy: 1, "The mark moved the title.")
        XCTAssertEqual(plain.frame.midY, withMark.midY, accuracy: 1, "The mark moved the title.")
    }

    func testScan_theDegradedNoticeStandsAboveTheList() {
        launch(["--searchMode=piiScan", "--searchDetent=large", "--uitestNoticeSeed=degraded"])
        let notice = element("degradedDetectionBanner")
        XCTAssertTrue(notice.waitForExistence(timeout: 30), "The degraded-detection notice never came up in Scan.")
        XCTAssertTrue(notice.label.contains("is degraded for this session"), "It reads \"\(notice.label)\".")
        attachScreenshot(named: "notice-scan-degraded")
    }

    func testWithANotice_oneSwipeStillScrollsAndResizes() {
        // A search that lists nothing: results arriving at half height raise
        // the sheet by themselves, which would leave the drag nothing to do.
        launch(["--searchDetent=medium", "--uitestNoticeSeed=tooLarge:6"], query: "Zqx")
        XCTAssertTrue(element("ocrSkipBanner").waitForExistence(timeout: 30))
        let window = app.windows.firstMatch
        let dismiss = app.buttons.matching(identifier: "searchDismissButton").element
        XCTAssertTrue(dismiss.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(dismiss.frame.minY, window.frame.height * 0.3, "The sheet did not start at half height.")
        // The drag the detent tests make: from the half-height grabber to the top.
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.50))
            .press(forDuration: 0.1, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.03)))
        let raisedLine = window.frame.height * 0.2
        XCTAssertTrue(waitUntil(timeout: 10) { dismiss.frame.minY < raisedLine }, "One swipe did not raise the sheet.")
    }

    func testTyping_withANotice_keepsTheFieldFocused() throws {
        launch(["--searchDetent=large", "--uitestNoticeSeed=tooLarge:6"])
        XCTAssertTrue(element("ocrSkipBanner").waitForExistence(timeout: 30))
        let field = app.textFields["Search text"]
        field.tap()
        try requireKeyboard(typingInto: field)
        field.typeText("ss")
        sleep(2)
        XCTAssertTrue((field.value(forKey: "hasKeyboardFocus") as? Bool) ?? false, "The field lost focus.")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "The keyboard closed.")
    }
}
