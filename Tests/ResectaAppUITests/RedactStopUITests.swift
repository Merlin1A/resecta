import XCTest

// The stop at Redact on the simulator: a document whose pages a search did
// not read, with a box drawn by hand. The stop shows once; Redact Anyway
// starts the run; back in the editor a second Redact runs without it.
// nonisolated: an XCUITest drives a separate process (SE-0466).
nonisolated final class RedactStopUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--loadTestDocument",
                               "--seedHandBoxAt=0.1,0.1,0.3,0.05", "--seedPagesNotRead"]
        app.launch()
    }

    func testTheStopShowsOnceAndRedactAnywayRuns() {
        let redact = app.buttons["redactButton"]
        XCTAssertTrue(redact.waitForExistence(timeout: 30), "The editor never appeared.")
        redact.tap()
        let sheet = app.descendants(matching: .any)["beforeYouRedactSheet"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "Redact did not stop at the pages not read.")
        app.buttons["beforeYouRedactRedactAnyway"].tap()
        // The run starts and reaches its results.
        let keepEditing = app.buttons["keepEditingAction"]
        XCTAssertTrue(keepEditing.waitForExistence(timeout: 180), "Redact Anyway did not start the run.")
        XCTAssertFalse(sheet.exists, "the stop showed again")
        keepEditing.tap()
        XCTAssertTrue(redact.waitForExistence(timeout: 30), "Keep Editing did not return to the editor.")
        // The answer stands while the document is open: the second Redact runs without the stop.
        redact.tap()
        XCTAssertTrue(keepEditing.waitForExistence(timeout: 180), "The second Redact did not run.")
        XCTAssertFalse(sheet.exists, "the stop showed on the second Redact")
    }
}
