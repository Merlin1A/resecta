import XCTest

/// A found box's first edit, on the screen. Search places a box over a word
/// of the page's text; once the page's read is held, the box's fill reaches
/// past its line. The first move or resize starts from that fill, so the box
/// the edit leaves has its line where the fill's edge was: the fill does not
/// fall back to the line when the finger first moves the box. Read from the
/// screen (`CanvasPixelProbe`), with the box at rest (not selected): the line
/// is the box's page-teal pixels, and the fill's edge is read outward from
/// the line, across each side, up to the page's white.
///
/// The box: "Document" on the bundled single-page fixture, 24 points tall at
/// x = 160 of the 612-point page, 53.5 points below its top.
///
/// nonisolated: an XCUITest drives a separate process and touches no
/// @MainActor state.
nonisolated final class FirstEditOnScreenUITests: XCTestCase {

    private var app: XCUIApplication!
    private var page = CGRect.zero

    /// How near an edited box's line comes to where the fill's edge was: one
    /// point, 3 pixels at 3x. A line that started from the old line instead
    /// stands short of it by the fill's reach past the line, which the placed
    /// box must show (more than this on the left and the top, more than twice
    /// this across each axis) for the tests to have teeth.
    private let near: CGFloat = 1

    /// The found box at rest: its line's bounds, and its fill's edge.
    private struct Drawn {
        let line: CGRect
        let fill: CGRect
    }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDown() {
        app = nil
        super.tearDown()
    }

    /// A first move keeps the fill's size: the moved box is as wide and as
    /// tall as its fill was, not as its line was.
    func testAFoundBoxsFirstMoveKeepsItsFill() throws {
        let before = try placeTheFoundBox()
        // The middle of the box is its body (past every handle's reach), so
        // the press moves the box rather than one of its edges.
        let grab = CGPoint(x: before.line.midX, y: before.line.midY)
        tap(grab)
        sleep(1)
        drag(from: grab, to: CGPoint(x: grab.x + 24, y: grab.y + 60))
        sleep(1)
        let after = try XCTUnwrap(try atRest(near: before.fill.offsetBy(dx: 24, dy: 60))?.line, "the moved box at rest")
        keepScreenshot("moved")
        print("first move: line \(before.line), fill \(before.fill), to line \(after)")
        XCTAssertGreaterThan(after.minY - before.line.minY, 30, "the box moved: \(before.line) to \(after)")
        XCTAssertEqual(after.width, before.fill.width, accuracy: near, "as wide as the fill was: \(before.fill) to \(after)")
        XCTAssertEqual(after.height, before.fill.height, accuracy: near, "as tall as the fill was: \(before.fill) to \(after)")
    }

    /// A first resize from the bottom-right handle moves only the edge the
    /// finger moves: the left, the top and the bottom stand where the fill's
    /// were.
    func testAFoundBoxsFirstResizeKeepsItsOtherEdges() throws {
        let before = try placeTheFoundBox()
        tap(CGPoint(x: before.line.midX, y: before.line.midY))
        sleep(1)
        // The box's corner is the middle of the line's corner. On a box this
        // short the bottom-right handle steps below the corner (by at most 6.5
        // points); 3 points below it is inside that handle's 22-point core and
        // outside the box, so the press takes the handle.
        let corner = CGPoint(x: before.line.maxX - 0.7, y: before.line.maxY - 0.7 + 3)
        drag(from: corner, to: CGPoint(x: corner.x + 30, y: corner.y))
        sleep(1)
        let after = try XCTUnwrap(try atRest(near: before.fill.insetBy(dx: -40, dy: -10))?.line, "the resized box at rest")
        keepScreenshot("resized")
        print("first resize: line \(before.line), fill \(before.fill), to line \(after)")
        XCTAssertGreaterThan(after.maxX - before.line.maxX, 15, "the right edge moved: \(before.line) to \(after)")
        XCTAssertEqual(after.minX, before.fill.minX, accuracy: near, "the left edge stands where the fill's was: \(before.fill) to \(after)")
        XCTAssertEqual(after.minY, before.fill.minY, accuracy: near, "the top stands where the fill's was: \(before.fill) to \(after)")
        XCTAssertEqual(after.maxY, before.fill.maxY, accuracy: near, "the bottom stands where the fill's was: \(before.fill) to \(after)")
    }

    // MARK: - Helpers

    /// Search "Document", Select All, Apply, Dismiss; then the found box at
    /// the fit zoom, at rest, with its fill reaching past its line.
    private func placeTheFoundBox() throws -> Drawn {
        app.launchArguments = ["--uitesting", "--loadTestDocument",
                               "--openSearchSheet", "--searchQuery=Document", "--searchDetent=medium"]
        app.launch()
        let selectAll = app.buttons["footerSelectAllButton"]
        XCTAssertTrue(selectAll.waitForExistence(timeout: 40), "the seeded search never listed its results")
        selectAll.tap()
        let apply = app.buttons["searchApplyButton"]
        XCTAssertTrue(apply.waitForExistence(timeout: 10))
        _ = XCTWaiter.wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: apply)], timeout: 10)
        apply.tap()
        let dismiss = app.buttons["searchDismissButton"]
        if dismiss.waitForExistence(timeout: 10) { dismiss.tap() }
        _ = dismiss.waitForNonExistence(timeout: 10)
        let toast = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Text layer detected'")).firstMatch
        if toast.waitForExistence(timeout: 4) { _ = toast.waitForNonExistence(timeout: 20) }
        // The page is drawn again once its read is held.
        sleep(2)
        page = try XCTUnwrap(try probe().fitPage(), "the page at fit is measurable")
        let s = page.width / 612
        let word = CGRect(x: page.minX + 160 * s, y: page.minY + 53.5 * s, width: 109.4 * s, height: 24 * s)
        let rest = try XCTUnwrap(try atRest(near: word), "the found box at rest")
        let fill = try XCTUnwrap(fillEdge(around: rest.line, in: rest.shot), "the fill's edge round the line \(rest.line)")
        keepScreenshot("placed")
        print("placed: line \(rest.line), fill \(fill)")
        XCTAssertLessThan(fill.minX, rest.line.minX - near, "the fill reaches past the line on the left: \(rest.line), \(fill)")
        XCTAssertLessThan(fill.minY, rest.line.minY - near, "the fill reaches past the line at the top: \(rest.line), \(fill)")
        XCTAssertGreaterThan(fill.width - rest.line.width, 2 * near, "the fill is wider than the line: \(rest.line), \(fill)")
        XCTAssertGreaterThan(fill.height - rest.line.height, 2 * near, "the fill is taller than the line: \(rest.line), \(fill)")
        return Drawn(line: rest.line, fill: fill)
    }

    /// Clears the selection with a tap on the page's empty lower half, then
    /// reads the line of the box drawn near `rect`: the bounds of the
    /// page-teal pixels within 20 points of it. Only teal is read; the page's
    /// letters have grey edges as light as the fill.
    private func atRest(near rect: CGRect) throws -> (line: CGRect, shot: CanvasPixelProbe)? {
        tap(CGPoint(x: page.midX, y: page.minY + page.height * 0.75))
        sleep(1)
        let shot = try probe()
        return shot.tintPixelBounds(.teal, in: rect.insetBy(dx: -20, dy: -20)).map { ($0, shot) }
    }

    /// The fill's edge round `line`: from the line's outer edge outward, one
    /// pixel at a time while the pixel is not the page's white, at most 6
    /// points. The top and the bottom are read three quarters along the box
    /// (clear of the result tag at its top left), the sides half way down.
    /// Nil when a side runs on past 6 points.
    private func fillEdge(around line: CGRect, in shot: CanvasPixelProbe) -> CGRect? {
        let px = shot.pixel
        func reach(from start: CGPoint, _ dx: CGFloat, _ dy: CGFloat) -> CGFloat? {
            var d: CGFloat = 0
            while d < 6 {
                let (r, g, b) = shot.rgb(start.x + dx * (d + px / 2), start.y + dy * (d + px / 2))
                if r >= 250 && g >= 250 && b >= 250 { return d }
                d += px
            }
            return nil
        }
        let along = line.minX + line.width * 0.75
        guard let left = reach(from: CGPoint(x: line.minX, y: line.midY), -1, 0),
              let right = reach(from: CGPoint(x: line.maxX, y: line.midY), 1, 0),
              let top = reach(from: CGPoint(x: along, y: line.minY), 0, -1),
              let bottom = reach(from: CGPoint(x: along, y: line.maxY), 0, 1)
        else { return nil }
        return CGRect(x: line.minX - left, y: line.minY - top,
                      width: line.width + left + right, height: line.height + top + bottom)
    }

    private var window: XCUIElement { app.windows.firstMatch }

    private func probe() throws -> CanvasPixelProbe {
        try XCTUnwrap(CanvasPixelProbe(XCUIScreen.main.screenshot(), windowSize: window.frame.size))
    }

    private func point(_ p: CGPoint) -> XCUICoordinate {
        window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x, dy: p.y))
    }

    private func tap(_ p: CGPoint) { point(p).tap() }

    /// A drag as the canvas's other drag tests make it: held a fifth of a
    /// second before it moves, moved slowly, and held a fifth of a second
    /// at the end before the lift. A press of a twentieth of a second
    /// dragged at once left the box as it was on a handle.
    private func drag(from a: CGPoint, to b: CGPoint) {
        point(a).press(forDuration: 0.2, thenDragTo: point(b), withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    private func keepScreenshot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
