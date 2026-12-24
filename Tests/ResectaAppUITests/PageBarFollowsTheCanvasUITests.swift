import XCTest

/// The page bar names the page the canvas shows, after each tap on Next and
/// Previous, and Mark Whole Page then marks that page.
///
/// The steps are those that left the bar one page behind the canvas on iOS
/// 27: the multi-page document opens with page 1's boxes widened and the
/// search sheet up; the walk's Next parks the sheet; the sheet is raised,
/// every result applied and the sheet put away. Then Next, Previous and Next
/// on the page bar. After each tap the bar's counter ("Page k of N, ...")
/// and the canvas's label ("Document editor, page k of N") must name the
/// same page, the one the tap went to, within 3 seconds; a bar left behind
/// stays behind, so the wait cannot hide it. The fault came in about 3
/// launches in 10, so this test watches for it; the unit test
/// `PageIndexObservationTests` is the one that goes red every time.
///
/// nonisolated: an XCUITest drives a separate process and touches no
/// @MainActor state.
nonisolated final class PageBarFollowsTheCanvasUITests: XCTestCase {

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

    func testThePageBarNamesTheCanvasPage_afterNextPreviousAndNext_andMarkWholePageMarksThatPage() throws {
        app.launchArguments = [
            "--uitesting", "--loadTestDocument", "--multipageDoc",
            "--openSearchSheet", "--searchQuery=Amount", "--searchDetent=medium",
            "--uitestWidenPage=0",
        ]
        app.launch()
        XCTAssertTrue(element("widenedBoxBanner").waitForExistence(timeout: 30), "page 1's widened-box banner")
        app.buttons["resultNavNext"].tap()
        XCTAssertTrue(element("compactFloatStrip").waitForExistence(timeout: 10), "the search sheet parked")
        raiseApplyAndDismiss()
        XCTAssertTrue(waitForNotice(timeout: 10), "page 1's notice after the apply")

        tap("pageNavNext", expecting: 2)
        tap("pageNavPrevious", expecting: 1)
        tap("pageNavNext", expecting: 2)

        let before = boxCount()
        XCTAssertGreaterThanOrEqual(before, 0, "the page bar's counter")
        app.toggleWholePageFromTheMenu()
        XCTAssertTrue(wait(timeout: 8) { self.boxCount() == before + 1 },
                      "Mark Whole Page added one box to page 2: the bar reads \(element("pageNavCounter").label)")
        let after = pages()
        XCTAssertEqual(after.bar, 2, "the bar after Mark Whole Page")
        XCTAssertEqual(after.canvas, 2, "the canvas after Mark Whole Page")
        // Each page's first row names it ("Item 31" on page 2): the picture
        // shows which page is drawn.
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "page-bar-after-whole-page"
        shot.lifetime = .keepAlways
        add(shot)
    }

    // MARK: - Steps

    /// Taps a page bar arrow, then waits up to 3 s for the bar and the canvas
    /// to name `page`, and fails naming both readings when they do not.
    private func tap(_ identifier: String, expecting page: Int) {
        let button = app.buttons[identifier]
        XCTAssertTrue(button.waitForExistence(timeout: 5), identifier)
        button.tap()
        _ = wait(timeout: 3) {
            let now = self.pages()
            return now.bar == page && now.canvas == page
        }
        let now = pages()
        XCTAssertEqual(now.bar, page, "after \(identifier), the bar reads \(element("pageNavCounter").label)")
        XCTAssertEqual(now.canvas, page, "after \(identifier), the canvas reads \(canvas.label)")
    }

    /// Raises the parked sheet, Selects All, applies and puts the sheet away,
    /// then waits out the apply's own notice.
    private func raiseApplyAndDismiss() {
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95))
            .press(forDuration: 0.1, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
        let selectAll = app.buttons["footerSelectAllButton"].firstMatch
        XCTAssertTrue(selectAll.waitForExistence(timeout: 10), "Select All on the raised sheet")
        selectAll.tap()
        let apply = app.buttons["searchApplyButton"]
        XCTAssertTrue(apply.waitForExistence(timeout: 10), "the Apply button")
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: apply)
        XCTAssertEqual(XCTWaiter().wait(for: [enabled], timeout: 10), .completed, "Apply enabled")
        apply.tap()
        let dismiss = app.buttons["searchDismissButton"]
        XCTAssertTrue(dismiss.waitForExistence(timeout: 10), "the sheet's dismiss button")
        dismiss.tap()
        XCTAssertTrue(dismiss.waitForNonExistence(timeout: 10), "the sheet put away")
        let marked = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Marked'")).firstMatch
        XCTAssertTrue(marked.waitForNonExistence(timeout: 20), "the apply's notice gone")
    }

    // MARK: - Reads

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// The canvas: the PDF view, labelled "Document editor, page N of M".
    private var canvas: XCUIElement {
        app.otherElements.matching(NSPredicate(format: "label BEGINSWITH 'Document editor'")).firstMatch
    }

    /// Page 1's notice about its widened boxes, in each form it is drawn:
    /// open, folded to its mark, or the capsule over the page.
    private func waitForNotice(timeout: TimeInterval) -> Bool {
        let folded = app.descendants(matching: .any).matching(identifier: "noticeFoldedMark")
            .matching(NSPredicate(format: "label CONTAINS 'could not be fitted to the printed words'")).firstMatch
        return wait(timeout: timeout) {
            self.element("fitNotice").exists || folded.exists || self.element("widenedBoxCapsule").exists
        }
    }

    /// The page the bar names and the page the canvas names; nil where one
    /// cannot be read.
    private func pages() -> (bar: Int?, canvas: Int?) {
        let counter = element("pageNavCounter")
        return (counter.exists ? Self.number(after: "Page ", in: counter.label) : nil,
                canvas.exists ? Self.number(after: "Document editor, page ", in: canvas.label) : nil)
    }

    /// The boxes the bar counts on its page; -1 when the counter is absent.
    private func boxCount() -> Int {
        let counter = element("pageNavCounter")
        guard counter.exists else { return -1 }
        let label = counter.label
        guard let match = label.range(of: #"(\d+) (?:box|boxes)"#, options: .regularExpression) else { return 0 }
        return Int(label[match].split(separator: " ").first ?? "") ?? -1
    }

    private static func number(after marker: String, in text: String) -> Int? {
        guard let range = text.range(of: marker) else { return nil }
        return Int(text[range.upperBound...].prefix(while: { $0.isNumber }))
    }

    /// Polls every 0.25 s up to `timeout` until `done` reads true.
    private func wait(timeout: TimeInterval, until done: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if done() { return true }
            usleep(250_000)
        }
        return done()
    }
}
