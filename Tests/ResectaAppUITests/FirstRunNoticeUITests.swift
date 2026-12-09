import XCTest

/// The first-run page after the agreement: the route a new install takes
/// (the agreement, the page, Home) and the one an update takes (the page,
/// then Home), at the default text size and the largest. `--uitesting`
/// records the page as seen and `--resetNotice` clears that afterwards, so
/// the page shows. Settings persist on a simulator, so every test leaves the
/// switch off.
// nonisolated: XCUITest driving a separate process, no @MainActor app state.
nonisolated final class FirstRunNoticeUITests: XCTestCase {
    private var app: XCUIApplication!
    private var switchTouched = false

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    override func tearDown() {
        if switchTouched { leaveTheSwitchOff() }
        app = nil
        super.tearDown()
    }

    // MARK: - Routes

    func testNewInstall_agreementThenThePageThenHome_andARelaunchOpensHome() {
        launch(["--resetEULA", "--resetNotice"])
        let accept = app.buttons["eulaAccept"]
        XCTAssertTrue(accept.waitForExistence(timeout: 30), "The agreement did not show first.")
        accept.tap()
        XCTAssertTrue(continueButton.waitForExistence(timeout: 10), "The first-run page did not follow the agreement.")
        XCTAssertEqual(theSwitch.value as? String, "0", "The switch is not off on the first-run page.")
        switchTouched = true   // a Continue that sets the switch is put right in tearDown
        continueButton.tap()
        XCTAssertTrue(app.buttons["homeOpenDocument"].waitForExistence(timeout: 10), "Continue did not lead to Home.")
        app.terminate()
        launch([])
        XCTAssertTrue(app.buttons["homeOpenDocument"].waitForExistence(timeout: 30), "A relaunch did not open on Home.")
        XCTAssertFalse(continueButton.exists, "The first-run page showed again on a relaunch.")
    }

    // MARK: - The page (default size)

    /// With today's words the page is taller than an iPhone 17's first screen at the default size, so it
    /// takes the designed fallback: Continue is pinned under the page and live at launch, and the switch is
    /// reached by scrolling while Continue stays where it was.
    func testDefaultSize_continuePinnedAndLive_andTheSwitchByScrolling() {
        launch(["--uitesting", "--resetNotice"])
        XCTAssertTrue(continueButton.waitForExistence(timeout: 30))
        XCTAssertTrue(continueButton.isHittable, "Continue is not reachable at launch at the default size.")
        XCTAssertTrue(continueButton.isEnabled, "Continue is not enabled at launch at the default size.")
        let pinned = continueButton.frame
        let screen = app.windows.firstMatch.frame
        XCTAssertTrue(screen.contains(pinned), "Continue is not wholly on the first screen at the default size.")
        XCTAssertEqual(theSwitch.value as? String, "0")
        var swipes = 0
        while !(theSwitch.isHittable && theSwitch.frame.maxY <= continueButton.frame.minY) && swipes < 8 {
            app.scrollViews.firstMatch.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(theSwitch.isHittable && theSwitch.frame.maxY <= continueButton.frame.minY,
                      "The switch is not reachable by scrolling at the default size.")
        // The page is taller than the first screen, so a swipe always scrolls it; Continue must not move.
        app.scrollViews.firstMatch.swipeUp()
        XCTAssertTrue(continueButton.isHittable && continueButton.isEnabled, "Continue went away while the page scrolled.")
        XCTAssertEqual(continueButton.frame.minY, pinned.minY, accuracy: 0.5, "Continue moved while the page scrolled.")
        XCTAssertEqual(continueButton.frame.height, pinned.height, accuracy: 0.5, "Continue changed size while the page scrolled.")
        print("first-run page, default size: Continue at \(pinned) on a \(screen) screen, the switch reached after \(swipes) swipes, then one more")
        attachScreenshot(named: "first-run-page-default")
    }

    func testTheOffNoteGoesWhileTheSwitchIsOn() {
        launch(["--uitesting", "--resetNotice"])
        XCTAssertTrue(theSwitch.waitForExistence(timeout: 30))
        flip(theSwitch)
        XCTAssertEqual(theSwitch.value as? String, "1")
        XCTAssertTrue(waitForDisappearance(of: app.staticTexts["boxWidthNoticeOffNote"]), "The off note stayed while the switch is on.")
        flip(theSwitch)
        XCTAssertEqual(theSwitch.value as? String, "0")
        XCTAssertTrue(app.staticTexts["boxWidthNoticeOffNote"].waitForExistence(timeout: 5), "The off note did not come back.")
    }

    /// VoiceOver meets the switch as one element, read as its name and then its tag; the tag is no stop of its own.
    /// The test tree lists the texts drawn inside a switch under it, the name's as well as the tag's, so the
    /// tag is checked to be there, once, and nowhere else: a tag drawn beside the switch would be an element of its own.
    func testTheSwitchReadsAsItsNameAndItsTag() {
        launch(["--uitesting", "--resetNotice"])
        XCTAssertTrue(theSwitch.waitForExistence(timeout: 30))
        XCTAssertEqual(theSwitch.label, "Cover Other Words, Beta")
        let everywhere = app.staticTexts.matching(NSPredicate(format: "label == %@", "Beta")).count
        let inTheSwitch = theSwitch.staticTexts.matching(NSPredicate(format: "label == %@", "Beta")).count
        XCTAssertEqual(inTheSwitch, 1, "The tag is not drawn once inside the switch on the first-run page.")
        XCTAssertEqual(everywhere, inTheSwitch, "The tag is an element of its own on the first-run page.")
    }

    func testContinueOpensHome_andLeavesTheSwitchAsItWas() {
        launch(["--uitesting", "--resetNotice"])
        XCTAssertTrue(continueButton.waitForExistence(timeout: 30))
        XCTAssertEqual(theSwitch.value as? String, "0")
        switchTouched = true   // a Continue that sets the switch is put right in tearDown
        continueButton.tap()
        XCTAssertTrue(app.buttons["homeOpenDocument"].waitForExistence(timeout: 10), "Continue did not lead to Home.")
        app.terminate()
        launch(["--uitesting", "--resetNotice"])
        XCTAssertTrue(theSwitch.waitForExistence(timeout: 30))
        XCTAssertEqual(theSwitch.value as? String, "0", "Continue changed the switch.")
    }

    func testTheRowToTheFullPageOpensWhatBoxesCanShow() {
        launch(["--uitesting", "--resetNotice"])
        XCTAssertTrue(continueButton.waitForExistence(timeout: 30))
        let row = app.buttons["boxWidthNoticeFullPage"]
        var swipes = 0
        while !(row.exists && row.isHittable && row.frame.maxY <= continueButton.frame.minY) && swipes < 8 {
            app.scrollViews.firstMatch.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(row.exists && row.isHittable, "The first-run page has no row to What Boxes Can Show.")
        XCTAssertEqual(row.label, "What Boxes Can Show")
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["legalDocumentView"].waitForExistence(timeout: 10), "The row opened no page.")
        XCTAssertTrue(app.navigationBars["What Boxes Can Show"].exists, "The page opened is not What Boxes Can Show.")
        app.buttons["legalDocumentDone"].tap()
        XCTAssertTrue(continueButton.waitForExistence(timeout: 10), "Done did not lead back to the first-run page.")
    }

    func testASwipeDownLeavesThePageUp() {
        launch(["--uitesting", "--resetNotice"])
        XCTAssertTrue(continueButton.waitForExistence(timeout: 30))
        app.staticTexts.firstMatch.swipeDown()
        sleep(2)
        XCTAssertTrue(continueButton.exists && continueButton.isHittable, "A swipe down took the first-run page away.")
    }

    // MARK: - The page (largest size)

    func testLargestSize_continueAtLaunch_andTheSwitchByScrolling() {
        launch(["--uitesting", "--resetNotice",
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(continueButton.waitForExistence(timeout: 30))
        XCTAssertTrue(continueButton.isHittable, "Continue is not reachable at launch at the largest size.")
        var swipes = 0
        while !(theSwitch.isHittable && theSwitch.frame.maxY <= continueButton.frame.minY) && swipes < 8 {
            app.scrollViews.firstMatch.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(theSwitch.isHittable, "The switch is not reachable by scrolling at the largest size.")
        flip(theSwitch)
        XCTAssertEqual(theSwitch.value as? String, "1")
        flip(theSwitch)
        XCTAssertEqual(theSwitch.value as? String, "0")
        attachScreenshot(named: "first-run-page-largest")
    }

    // MARK: - Helpers

    private var continueButton: XCUIElement { app.buttons["boxWidthNoticeContinue"] }
    private var theSwitch: XCUIElement { app.switches["boxWidthNoticeSwitch"] }

    private func launch(_ arguments: [String]) {
        app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
    }

    /// A tap on the switch's own control, at the row's trailing end.
    private func flip(_ toggle: XCUIElement) {
        switchTouched = true
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
    }

    /// Settings persist on a simulator: put the switch back off through the page.
    private func leaveTheSwitchOff() {
        app?.terminate()
        launch(["--uitesting", "--resetNotice"])
        guard theSwitch.waitForExistence(timeout: 30) else { return }
        if theSwitch.value as? String == "1" {
            theSwitch.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        app.terminate()
    }

    private func waitForDisappearance(of element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
}
