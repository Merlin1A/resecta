import XCTest

/// The run's account in the notice place as a user meets it: every reason
/// at once folds into one row that opens the details, where each line
/// stands whole with the small-pictures line last; small pictures alone are
/// a quiet line above the list. `--uitestNoticeSeed=` (a DEBUG launch hook)
/// adds the lines once a run has ended.
///
/// nonisolated for the same reason as `SearchDetentLayoutUITests`: an
/// XCUITest drives a separate process and touches no @MainActor state.
nonisolated final class SearchNoticeAccountUITests: XCTestCase {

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

    private func labelled(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func launch(_ seed: String) {
        app.launchArguments = [
            "--uitesting", "--loadTestDocument", "--multipageDoc", "--openSearchSheet", "--searchQuery=Amount",
            "--searchDetent=large", "--uitestNoticeSeed=\(seed)",
        ]
        app.launch()
    }

    func testEveryReason_foldsIntoOneRow_andTheDetailsListEachLine() {
        // Not read: 3, 5, 9, 12, 14 and 21 to 23 (8); in part: 6 and the stop page 20 (2).
        launch("unopened:11;failed:13;recognitionOff:2,4,8;picturesFailed:5;limit:20/23;quiet:3")
        let row = element("notSearchedSummary")
        XCTAssertTrue(row.waitForExistence(timeout: 30), "The folded row never came up.")
        XCTAssertEqual(row.label, "8 pages were not searched; 2 only in part.")
        XCTAssertEqual(row.elementType, .button, "The folded row opens the details.")
        XCTAssertFalse(element("unopenedNotice").exists, "A second line never stacks.")
        XCTAssertFalse(element("smallPicturesLine").exists, "With a notice up, small pictures wait in the details.")
        attachScreenshot(named: "account-folded-row")
        row.tap()
        XCTAssertTrue(element("noticeDetailsSheet").waitForExistence(timeout: 10), "The details never opened.")
        XCTAssertTrue(app.staticTexts["Not Searched"].exists)
        for sentence in [
            "Page 12 could not be opened, so it was not searched.",
            "Text recognition could not read page 14, so it was not searched.",
            "Pages 3, 5, and 9 have little or no typed text and were not searched, because Include OCR Pages was off.",
            "Text recognition could not read the pictures on page 6, so they were not searched.",
            "Search stopped at page 20 of 23, which it searched in part.",
            "Small pictures on 3 pages, such as logos and stamps, were not searched.",
        ] {
            XCTAssertTrue(labelled(sentence).exists, "The details lack: \(sentence)")
        }
        attachScreenshot(named: "account-details")
    }

    func testSmallPicturesAlone_standQuietlyAboveTheList() {
        launch("quiet:3")
        let quiet = element("smallPicturesLine")
        XCTAssertTrue(quiet.waitForExistence(timeout: 30), "The quiet line never came up.")
        XCTAssertTrue(quiet.label.contains("Small pictures on 3 pages, such as logos and stamps, were not searched."),
                      "It reads \"\(quiet.label)\".")
        XCTAssertNotEqual(quiet.elementType, .button, "The quiet line has no action.")
        XCTAssertFalse(element("notSearchedSummary").exists)
        let firstRow = app.cells.firstMatch
        XCTAssertTrue(firstRow.waitForExistence(timeout: 10))
        XCTAssertLessThan(quiet.frame.minY, firstRow.frame.minY, "The quiet line stands above the results.")
        attachScreenshot(named: "account-quiet-alone")
    }
}
