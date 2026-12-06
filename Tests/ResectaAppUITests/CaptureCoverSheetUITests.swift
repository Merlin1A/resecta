import XCTest

/// The sheets and pages that show the document's text or the person's own
/// lists carry the screen-capture cover. A sheet already open when a
/// capture begins is replaced by the cover; a list page opened during a
/// capture shows only the cover; Settings' own page stays readable. The
/// cover over an open sheet is raised by the DEBUG timed capture hook,
/// counted in seconds from launch, so each route has to end before it.
// nonisolated: XCUITest driving a separate process, no @MainActor app state.
nonisolated final class CaptureCoverSheetUITests: XCTestCase {

    /// The second after launch at which the cover goes up over the share
    /// confirm: twice the slowest of three timed routes, rounded up to 5 s.
    /// Measured on a simulator: 8.0, 8.1 and 8.5 s.
    private static let shareConfirmCoverAfter = 20
    /// The same for a row's Match rationale, reached through a scan.
    /// Measured: 16.0, 16.2 and 17.3 s.
    private static let rowRationaleCoverAfter = 35

    private static let coverLabel = "Document hidden because screen capture or mirroring was detected."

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

    private var shield: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "privacyShield").firstMatch
    }

    private func keepPicture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func wait(until deadline: Date, for condition: () -> Bool) -> Bool {
        while !condition() {
            if Date() >= deadline { return false }
            usleep(200_000)
        }
        return true
    }

    /// The cover is on screen with its spoken label.
    private func assertCovered(_ place: String) {
        XCTAssertTrue(shield.waitForExistence(timeout: 10), "\(place): no cover")
        XCTAssertEqual(shield.label, Self.coverLabel, "\(place): the cover's label")
    }

    /// The route ended before the hook raises the cover, or the run shows
    /// nothing and fails.
    private func assertRouteBeforeCover(_ name: String, launchedAt: Date, coverAfter: Int) {
        let routeSeconds = Date().timeIntervalSince(launchedAt)
        print(String(format: "CAPTURE-COVER-ROUTE %@ %.1f", name, routeSeconds))
        XCTContext.runActivity(named: String(format: "route ended %.1f s after launch", routeSeconds)) { _ in }
        XCTAssertLessThan(
            routeSeconds, Double(coverAfter),
            "the route took longer than the hook's delay: this run shows nothing; raise the constant")
    }

    func testShareConfirmIsCoveredWhenCaptureBegins() {
        app.launchArguments = [
            "--uitesting", "--seedVerifiedReport=secureSkippedOff", "--seedOutput",
            "--simulateCaptureAfter=\(Self.shareConfirmCoverAfter)",
        ]
        let launchedAt = Date()
        app.launch()

        let share = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Share Document'")).firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 30), "Share card not found on the seeded results.")
        share.tap()
        let title = app.staticTexts["Share without verification?"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "The skipped confirm never presented.")
        XCTAssertTrue(app.buttons.matching(identifier: "shareRiskConfirmGoBack").element.waitForExistence(timeout: 5), "Go back never appeared.")
        assertRouteBeforeCover("share-confirm", launchedAt: launchedAt, coverAfter: Self.shareConfirmCoverAfter)
        keepPicture("the confirm before the cover")

        let goneBy = launchedAt.addingTimeInterval(Double(Self.shareConfirmCoverAfter + 15))
        XCTAssertTrue(wait(until: goneBy) { !title.exists }, "the confirm's title stayed after the capture began")
        assertCovered("share confirm")
        XCTAssertFalse(app.buttons.matching(identifier: "shareRiskConfirmGoBack").element.exists, "Go back is on screen under the cover")
        XCTAssertFalse(
            app.descendants(matching: .any).matching(identifier: "shareSkippedConfirm").firstMatch.exists,
            "the confirm's slide is on screen under the cover")
        keepPicture("the confirm under the cover")
    }

    func testRowRationaleIsCoveredWhenCaptureBegins() {
        app.launchArguments = [
            "--uitesting", "--loadTestDocument", "--multipageDoc",
            "--simulateCaptureAfter=\(Self.rowRationaleCoverAfter)",
        ]
        let launchedAt = Date()
        app.launch()

        let scan = app.buttons.matching(identifier: "autoDetect").element
        XCTAssertTrue(scan.waitForExistence(timeout: 30), "Editor Scan button not found.")
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: scan)
        XCTAssertEqual(XCTWaiter().wait(for: [enabled], timeout: 30), .completed, "Editor Scan button never enabled.")
        scan.tap()
        let chevron = app.buttons.matching(identifier: "rationaleDisclosureButton").firstMatch
        XCTAssertTrue(chevron.waitForExistence(timeout: 90), "No context row rendered.")
        chevron.tap()
        let expanded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'Show less'"), object: chevron)
        XCTAssertEqual(XCTWaiter().wait(for: [expanded], timeout: 5), .completed, "The row did not expand.")
        // The Details button's spoken label.
        let details = app.buttons["View full rationale"].firstMatch
        XCTAssertTrue(details.waitForExistence(timeout: 5), "Expanding the row did not reveal its Details button.")
        details.tap()
        // The bar by its identifier, which UIKit takes from the sheet's title.
        let bar = app.navigationBars.matching(identifier: "Match rationale").element
        XCTAssertTrue(bar.waitForExistence(timeout: 10), "The Match rationale sheet never presented.")
        let matched = app.cells.firstMatch.staticTexts.firstMatch
        XCTAssertTrue(matched.waitForExistence(timeout: 5), "The sheet's first row shows no text.")
        let matchedText = matched.label
        XCTAssertFalse(matchedText.isEmpty, "The sheet's first row shows no matched text.")
        assertRouteBeforeCover("row-rationale", launchedAt: launchedAt, coverAfter: Self.rowRationaleCoverAfter)
        keepPicture("the rationale before the cover")

        let goneBy = launchedAt.addingTimeInterval(Double(Self.rowRationaleCoverAfter + 15))
        XCTAssertTrue(bar.waitForNonExistence(timeout: max(0, goneBy.timeIntervalSinceNow)),
                      "the rationale's bar stayed after the capture began")
        assertCovered("row rationale")
        XCTAssertFalse(app.staticTexts[matchedText].exists, "the matched text is on screen under the cover")
        keepPicture("the rationale under the cover")
        sleep(2)
        let covers = app.descendants(matching: .any).matching(identifier: "privacyShield").count
        XCTContext.runActivity(named: "covers on screen two seconds later: \(covers)") { _ in }
        print("CAPTURE-COVER-COUNT row-rationale \(covers)")
    }

    func testSettingsStaysReadableAndItsListsAreCoveredUnderCapture() {
        // Nothing is typed: `--uitesting` does not clear the person's terms.
        app.launchArguments = ["--uitesting", "--simulateCapture", "--openSettings", "--settingsScrollToWorkflow"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "settingsView").element.waitForExistence(timeout: 15),
                      "Settings never presented under --openSettings.")
        let customTerms = app.buttons["Custom Terms"]
        XCTAssertTrue(customTerms.waitForExistence(timeout: 10), "Settings' page is not readable under capture")
        XCTAssertFalse(shield.exists, "Settings' own page is covered")
        sleep(1)
        customTerms.tap()
        assertCovered("Custom Terms")
        XCTAssertFalse(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Always-flag terms are added'")).firstMatch.exists,
            "Custom Terms' text is on screen under the cover")
        XCTAssertFalse(app.textFields["always-flag term input"].exists, "the term field is on screen under the cover")
        keepPicture("Custom Terms under the cover")

        app.terminate()
        app.launch()
        let savedRegexes = app.buttons["Saved Regexes"]
        XCTAssertTrue(savedRegexes.waitForExistence(timeout: 15), "Settings' page is not readable under capture")
        sleep(1)
        savedRegexes.tap()
        assertCovered("Saved Regexes")
        XCTAssertFalse(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Saved regexes are available'")).firstMatch.exists,
            "Saved Regexes' text is on screen under the cover")
        keepPicture("Saved Regexes under the cover")
    }
}
