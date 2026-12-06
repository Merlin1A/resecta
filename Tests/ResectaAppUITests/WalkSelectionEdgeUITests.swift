import XCTest

/// The walk's selected box at two places the mend-as-you-go tests leave
/// out, read on screenshots as `MendUnderCardUITests` reads them (the ring
/// and a selected box's line are the only teal in the canvas band on the
/// multipage fixture's black text on white; a selected box has white
/// handles ringed in teal at its corners).
///
/// - A step across a page edge. Result 28 is page 1's last "Amount" row,
///   121 points above the page's foot (Scripts/generate_uitest_multipage.py:
///   rows from 472 down 13 a row), and result 29 is page 2's first. The
///   page-change notice keeps only the selected boxes on the page in view,
///   so a step whose centring settles on the neighbouring page would drop
///   the box the step selected. Each step across the edge must leave the
///   current result's box selected.
/// - Another box selected beside the walk's ring. With the ring on an
///   unapplied result and a box of another result tapped, the screen shows
///   the tapped box selected and the ring where it was: the walk's own
///   result is not drawn as the selected box.
///
/// nonisolated for the same reason as `SearchDetentLayoutUITests`: an
/// XCUITest drives a separate process and touches no @MainActor state.
nonisolated final class WalkSelectionEdgeUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "--uitesting", "--loadTestDocument", "--multipageDoc",
            "--openSearchSheet", "--searchQuery=Amount", "--searchDetent=medium",
        ]
    }

    override func tearDown() {
        app = nil
        super.tearDown()
    }

    func testAStepAcrossThePageEdgeKeepsTheBoxSelected() throws {
        app.launch()
        let next = app.buttons["resultNavNext"]
        let previous = app.buttons["resultNavPrevious"]
        XCTAssertTrue(next.waitForExistence(timeout: 30), "The seeded query returned nothing or the sheet never presented.")
        next.tap()
        XCTAssertTrue(RingCentre.compactStrip(app).waitForExistence(timeout: 10), "The first chevron tap did not park the sheet.")
        for _ in 2...28 {
            next.tap()
            usleep(400_000)
        }
        try waitForResult(28)

        // Page 1's last row: the ring, then the card's Apply selects its box.
        let r28 = try ringResult("28, page 1's last row")
        keep("edge-1-ring-28")
        try apply()
        try expectSelected(around: r28, "28 after its Apply")
        keep("edge-2-applied-28")

        // Across the edge to page 2's first row (not applied): its ring, nothing selected.
        next.tap()
        try waitForResult(29)
        let r29 = try ringResult("29, page 2's first row")
        try expectNoHandles(around: r29, "29 before its Apply")
        keep("edge-3-ring-29")

        // Back across the edge from nothing selected: 28's box is selected again.
        previous.tap()
        try waitForResult(28)
        try expectSelected(around: r28, "28 after a step back across the edge")
        keep("edge-4-back-28")

        // 29 applied, then a step each way across the edge with a box selected on each side.
        next.tap()
        try waitForResult(29)
        try apply()
        try expectSelected(around: r29, "29 after its Apply")
        previous.tap()
        try waitForResult(28)
        try expectSelected(around: r28, "28 after a step back from 29's box")
        keep("edge-5-back-28-from-box")
        next.tap()
        try waitForResult(29)
        try expectSelected(around: r29, "29 after a step forward across the edge")
        keep("edge-6-forward-29")
    }

    func testAnotherBoxSelectedBesideTheRingIsNotTheWalksResult() throws {
        app.launch()
        let next = app.buttons["resultNavNext"]
        let previous = app.buttons["resultNavPrevious"]
        XCTAssertTrue(next.waitForExistence(timeout: 30), "The seeded query returned nothing or the sheet never presented.")
        next.tap()
        XCTAssertTrue(RingCentre.compactStrip(app).waitForExistence(timeout: 10), "The first chevron tap did not park the sheet.")
        try waitForResult(1)
        let r1 = try ringResult("1")

        // Result 2 applied, then back to result 1 (not applied): the ring on 1, nothing selected.
        next.tap()
        try waitForResult(2)
        try apply()
        previous.tap()
        try waitForResult(1)
        // The band now holds the ring on 1 and result 2's box line one row
        // below it, both teal: read the ring where the first step put it, and
        // the box as the teal below the ring.
        let ring = r1
        let back = try probe()
        let ringBack = Self.ringShare(of: back, along: ring)
        XCTAssertGreaterThanOrEqual(ringBack, 0.8, "the step back centres result 1 where the first step did (\(ring)): \(ringBack) of the top samples teal")
        // Result 2's box sits a few points under the ring, inside the
        // 16-point window round the ring's bottom corners: "not selected" is
        // read at the corners away from the other: the ring's top, the box's foot.
        XCTAssertTrue(Self.handles(in: back, around: ring, at: [.topLeft, .topRight]).isEmpty, "step 1 with the ring: no box selected")
        let below = CGRect(x: ring.minX - 20, y: ring.maxY + 6, width: ring.width + 40, height: ring.height * 3)
        let box = try XCTUnwrap(back.tintBounds(.teal, in: below), "result 2's box line below the ring, in \(below)")
        let r2 = box.insetBy(dx: 1.5, dy: 1.5)
        print("walk edge: beside: ring \(ring), result 2's box line \(box)")
        XCTAssertTrue(Self.handles(in: back, around: r2, at: [.bottomLeft, .bottomRight]).isEmpty, "result 2's box is not selected before the tap")
        point(CGPoint(x: r2.midX, y: r2.midY)).tap()
        sleep(1)
        let shot = try probe()
        keep("beside-1-another-box-selected-with-the-ring")
        let found = MendUnderCardUITests.handles(in: shot, around: r2)
        XCTAssertGreaterThanOrEqual(found.count, 3, "the tapped box (result 2, \(r2)) is selected: handles at \(found.count) corners \(found)")
        XCTAssertTrue(Self.handles(in: shot, around: ring, at: [.topLeft, .topRight]).isEmpty,
                      "the walk's own result (\(ring)) is not drawn as the selected box")
        let share = Self.ringShare(of: shot, along: ring)
        XCTAssertGreaterThanOrEqual(share, 0.8, "the ring stays on the walk's result \(ring): \(share) of the top samples teal")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Result 1 of ")).firstMatch.exists,
                      "the tap left the walk on result 1")
    }

    // MARK: - Steps and reads

    private func waitForResult(_ k: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        let counter = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Result \(k) of ")).firstMatch
        XCTAssertTrue(counter.waitForExistence(timeout: 10), "the walk never reached result \(k)", file: file, line: line)
        sleep(2)
    }

    private func apply(file: StaticString = #filePath, line: UInt = #line) throws {
        let apply = app.buttons["applyCurrentResultButton"]
        XCTAssertTrue(apply.waitForExistence(timeout: 5), "The card's Apply is missing.", file: file, line: line)
        apply.tap()
        usleep(500_000)
        sleep(1)
    }

    /// The current result's rectangle from its ring (the only teal in the
    /// band), checked as a ring: its bounds less 4 points, at least 80 % of
    /// the samples along it teal.
    private func ringResult(_ step: String, file: StaticString = #filePath, line: UInt = #line) throws -> CGRect {
        let shot = try probe()
        let bounds = try XCTUnwrap(shot.tintBounds(.teal, in: bandRect()), "step \(step): no ring in the canvas band", file: file, line: line)
        let result = bounds.insetBy(dx: 4, dy: 4)
        let share = MendUnderCardUITests.share(of: shot, along: result)
        XCTAssertGreaterThanOrEqual(share, 0.8, "step \(step): the ring round \(result): \(share) of the samples teal", file: file, line: line)
        print("walk edge: step \(step): ring \(bounds), result \(result), share \(share)")
        return result
    }

    /// The box over `result` is selected: handles at three or more of its
    /// corners and no ring along it.
    private func expectSelected(around result: CGRect, _ step: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let shot = try probe()
        let found = MendUnderCardUITests.handles(in: shot, around: result)
        XCTAssertGreaterThanOrEqual(found.count, 3, "step \(step): handles at \(found.count) of the result's corners (\(result)): \(found)",
                                    file: file, line: line)
        let share = MendUnderCardUITests.share(of: shot, along: result)
        XCTAssertLessThanOrEqual(share, 0.1, "step \(step): no ring once the box is selected: \(share) of the samples teal", file: file, line: line)
    }

    private func expectNoHandles(around result: CGRect, _ step: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let found = MendUnderCardUITests.handles(in: try probe(), around: result)
        XCTAssertTrue(found.isEmpty, "step \(step): no box selected, yet handles at \(found)", file: file, line: line)
    }

    /// The handles found at `corners` of `result` only.
    static func handles(in probe: CanvasPixelProbe, around result: CGRect,
                        at corners: Set<MendUnderCardUITests.Corner>) -> [MendUnderCardUITests.Corner: CGPoint] {
        MendUnderCardUITests.handles(in: probe, around: result).filter { corners.contains($0.key) }
    }

    /// The ring's share along the top side only, 3 points above `result`
    /// (the bottom side runs beside the selected box one row down).
    static func ringShare(of probe: CanvasPixelProbe, along result: CGRect) -> Double {
        var hits = 0, total = 0
        var x = result.minX + 10
        while x <= result.maxX - 10 {
            if abs(x - result.midX) > 10 {
                total += 1
                if MendUnderCardUITests.grid(around: CGPoint(x: x, y: result.minY - 3))
                    .contains(where: { MendUnderCardUITests.isTeal(probe, $0) }) { hits += 1 }
            }
            x += 1
        }
        return total == 0 ? 0 : Double(hits) / Double(total)
    }

    private var window: XCUIElement { app.windows.firstMatch }

    private func bandRect() -> CGRect {
        let band = RingCentre.canvasBand(app)
        return CGRect(x: 0, y: band.lowerBound, width: window.frame.width, height: band.upperBound - band.lowerBound)
    }

    private func probe() throws -> CanvasPixelProbe {
        try XCTUnwrap(CanvasPixelProbe(XCUIScreen.main.screenshot(), windowSize: window.frame.size))
    }

    private func point(_ p: CGPoint) -> XCUICoordinate {
        window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x, dy: p.y))
    }

    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
