import XCTest

/// The update page, shown once to a person who had an earlier version: the
/// route from 1.3.1 (the update page, the first-run page, Home, and neither
/// again), a swipe down, the app closed with the page up, the largest text
/// size, and the two routes that never meet it (a new install, and a plain
/// test launch). `--undecidedUpdatePage` clears the page's stored state and
/// the first-run page's version, so the launch decides as the first launch of
/// a build with the page does, on the agreement the other arguments leave.
/// The relaunches that check what was stored pass no argument, so no hook
/// writes over it.
// nonisolated: XCUITest driving a separate process, no @MainActor app state.
nonisolated final class UpdatePageUITests: XCTestCase {
    private var app: XCUIApplication!

    /// A person coming from 1.3.1: the agreement accepted, nothing else stored.
    static let from131 = ["--uitesting", "--undecidedUpdatePage"]
    /// A new install: no agreement key accepted and no superseded one.
    static let newInstall = ["--resetEULA", "--undecidedUpdatePage"]

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    override func tearDown() {
        app = nil
        super.tearDown()
    }

    // MARK: - Routes

    func testS1_from131_theUpdatePageThenTheFirstRunPageThenHome_andARelaunchShowsNeither() {
        launch(Self.from131)
        XCTAssertTrue(updateContinue.waitForExistence(timeout: 30), "The update page was not up at launch.")
        XCTAssertTrue(app.scrollViews["updatePage"].exists, "The update page's root is not found by its identifier.")
        XCTAssertTrue(title.exists, "The update page has no title.")
        XCTAssertFalse(noticeContinue.exists, "The first-run page showed with the update page.")
        attachScreenshot(named: "update-page-default")
        updateContinue.tap()
        XCTAssertTrue(noticeContinue.waitForExistence(timeout: 10), "Continue did not lead to the first-run page.")
        XCTAssertFalse(updateContinue.exists, "The update page stayed up after Continue.")
        noticeContinue.tap()
        XCTAssertTrue(home.waitForExistence(timeout: 10), "The first-run page's Continue did not lead to Home.")
        app.terminate()
        launch([])
        XCTAssertTrue(home.waitForExistence(timeout: 30), "A relaunch did not open on Home.")
        XCTAssertFalse(updateContinue.exists, "The update page showed again on a relaunch.")
        XCTAssertFalse(noticeContinue.exists, "The first-run page showed again on a relaunch.")
    }

    func testS5_newInstall_agreementThenTheFirstRunPageThenHome_neverTheUpdatePage() {
        launch(Self.newInstall)
        let accept = app.buttons["eulaAccept"]
        XCTAssertTrue(accept.waitForExistence(timeout: 30), "The agreement did not show first.")
        XCTAssertFalse(updateContinue.exists, "The update page showed before the agreement.")
        accept.tap()
        XCTAssertTrue(noticeContinue.waitForExistence(timeout: 10), "The first-run page did not follow the agreement.")
        XCTAssertFalse(updateContinue.exists, "A new install met the update page.")
        app.terminate()
        // Closed on the first-run page, after Agree wrote the agreement key.
        launch([])
        XCTAssertTrue(noticeContinue.waitForExistence(timeout: 30), "The first-run page did not come back.")
        XCTAssertFalse(updateContinue.exists, "A new install was taken for an updater after it agreed.")
        noticeContinue.tap()
        XCTAssertTrue(home.waitForExistence(timeout: 10), "Continue did not lead to Home.")
        app.terminate()
        launch([])
        XCTAssertTrue(home.waitForExistence(timeout: 30), "A relaunch did not open on Home.")
        XCTAssertFalse(updateContinue.exists, "A new install met the update page on a relaunch.")
    }

    func testS6_aPlainTestLaunchShowsNoUpdatePage_evenAfterOneLeftItOwed() {
        launch(Self.from131)
        XCTAssertTrue(updateContinue.waitForExistence(timeout: 30), "The update page was not up for a person coming from 1.3.1.")
        app.terminate()   // the page is left owed on the simulator
        launch(["--uitesting"])
        XCTAssertTrue(home.waitForExistence(timeout: 30), "A plain test launch did not open on Home.")
        XCTAssertFalse(updateContinue.exists, "A plain test launch met the update page.")
    }

    // MARK: - The page

    func testS2_aSwipeDownLeavesThePageUp() {
        launch(Self.from131)
        XCTAssertTrue(updateContinue.waitForExistence(timeout: 30))
        title.swipeDown()
        sleep(2)
        XCTAssertTrue(updateContinue.exists && updateContinue.isHittable, "A swipe down took the update page away.")
    }

    func testS3_theAppClosedWithThePageUpShowsItAgain() {
        launch(Self.from131)
        XCTAssertTrue(updateContinue.waitForExistence(timeout: 30))
        app.terminate()
        launch([])
        XCTAssertTrue(updateContinue.waitForExistence(timeout: 30), "The update page did not come back after the app was closed.")
        updateContinue.tap()
        XCTAssertTrue(noticeContinue.waitForExistence(timeout: 10), "Continue did not lead to the first-run page.")
    }

    func testS4_largestSize_theWordsScrollUnderContinue_andContinueWorks() {
        launch(Self.from131 + ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(updateContinue.waitForExistence(timeout: 30))
        XCTAssertTrue(updateContinue.isHittable, "Continue is not reachable at the largest size.")
        let last = app.staticTexts["updatePageParagraph\(lastParagraph)"]
        var swipes = 0
        while !(last.exists && last.isHittable && last.frame.maxY <= updateContinue.frame.minY) && swipes < 12 {
            app.scrollViews.firstMatch.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(last.exists && last.isHittable && last.frame.maxY <= updateContinue.frame.minY,
                      "The last paragraph is not reached by scrolling at the largest size.")
        print("update page, largest size: the last paragraph reached after \(swipes) swipes")
        attachScreenshot(named: "update-page-largest")
        updateContinue.tap()
        XCTAssertTrue(noticeContinue.waitForExistence(timeout: 10), "Continue did not work at the largest size.")
    }

    // MARK: - Helpers

    private var title: XCUIElement { app.staticTexts["updatePageTitle"] }
    private var updateContinue: XCUIElement { app.buttons["updatePageContinue"] }
    private var noticeContinue: XCUIElement { app.buttons["boxWidthNoticeContinue"] }
    private var home: XCUIElement { app.buttons["homeOpenDocument"] }

    /// The index of the page's last paragraph: the highest that exists.
    private var lastParagraph: Int {
        var index = 0
        while app.staticTexts["updatePageParagraph\(index + 1)"].exists { index += 1 }
        return index
    }

    private func launch(_ arguments: [String]) {
        app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
    }
}
