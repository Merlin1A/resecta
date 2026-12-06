import XCTest

/// Mend as you go, on screen: on the multipage fixture with the seeded
/// "Amount" query, the first chevron parks the card on result 1. Before
/// Apply the walk's teal ring stands 3 points outside the result; after the
/// card's Apply the new box is selected under the card (handles at its
/// corners, the selection bar away, no ring); a drag of its bottom-right
/// handle grows it; two Undos take back the resize, then the Apply, and the
/// ring is back. Read in the canvas band on screenshots: the ring and the
/// box line are the only teal there (black text on white).
///
/// nonisolated for the same reason as `SearchDetentLayoutUITests`: an
/// XCUITest drives a separate process and touches no @MainActor state.
nonisolated final class MendUnderCardUITests: XCTestCase {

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

    func testApplySelectsUnderTheCard() throws {
        app.launch()
        let next = app.buttons["resultNavNext"]
        XCTAssertTrue(next.waitForExistence(timeout: 30), "The seeded query returned nothing or the sheet never presented.")
        next.tap()
        XCTAssertTrue(RingCentre.compactStrip(app).waitForExistence(timeout: 10), "The first chevron tap did not park the sheet.")
        sleep(2)

        // Before Apply: the ring is the only teal in the band. Its bounds less
        // 4 points (3 out, 2 wide) are the result's rectangle.
        let band = bandRect()
        let control = try probe()
        let ringBounds = try XCTUnwrap(control.tintBounds(.teal, in: band), "no ring in the canvas band \(band)")
        let result = ringBounds.insetBy(dx: 4, dy: 4)
        keep("mend-1-ring")
        let ringShare = Self.share(of: control, along: result)
        XCTAssertGreaterThanOrEqual(ringShare, 0.8, "the ring 3 points outside result \(result): \(ringShare) of the samples teal")

        // Apply from the card: the new box selected, the bar away, no ring.
        let apply = app.buttons["applyCurrentResultButton"]
        XCTAssertTrue(apply.waitForExistence(timeout: 5), "The card's Apply is missing.")
        apply.tap()
        usleep(500_000)
        sleep(1)
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "selectionBar").firstMatch.exists,
                       "the selection bar stays away during the walk")
        let applied = try probe()
        keep("mend-2-applied")
        let handles = Self.handles(in: applied, around: result)
        XCTAssertGreaterThanOrEqual(handles.count, 3, "handles at \(handles.count) of the result's corners (\(result)): \(handles)")
        let afterShare = Self.share(of: applied, along: result)
        XCTAssertLessThanOrEqual(afterShare, 0.1, "no ring once the box is selected: \(afterShare) of the samples teal")
        let grown = result.insetBy(dx: -40, dy: -40)
        let boxBounds = try XCTUnwrap(applied.tintBounds(.teal, in: grown), "the selected box's teal near \(result)")

        // Drag the bottom-right handle 20 points right and down.
        let corner = try XCTUnwrap(handles[.bottomRight], "no handle at the bottom-right corner to drag: \(handles)")
        point(corner).press(forDuration: 0.3, thenDragTo: point(CGPoint(x: corner.x + 20, y: corner.y + 20)))
        sleep(1)
        let resized = try probe()
        keep("mend-3-resized")
        let resizedBounds = try XCTUnwrap(resized.tintBounds(.teal, in: grown), "the box's teal after the drag")
        XCTAssertGreaterThanOrEqual(resizedBounds.maxX - boxBounds.maxX, 15, "the right edge grew: \(boxBounds) -> \(resizedBounds)")
        XCTAssertGreaterThanOrEqual(resizedBounds.maxY - boxBounds.maxY, 15, "the bottom edge grew: \(boxBounds) -> \(resizedBounds)")
        XCTAssertLessThanOrEqual(abs(resizedBounds.minX - boxBounds.minX), 8, "the left edge held: \(boxBounds) -> \(resizedBounds)")
        XCTAssertLessThanOrEqual(abs(resizedBounds.minY - boxBounds.minY), 8, "the top edge held: \(boxBounds) -> \(resizedBounds)")

        // Undo the resize, then the Apply.
        let undo = app.buttons["undoButton"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "Undo is missing under the parked card.")
        undo.tap()
        sleep(1)
        let once = try probe()
        keep("mend-4-undo-resize")
        let onceBounds = try XCTUnwrap(once.tintBounds(.teal, in: grown), "the box's teal after the first Undo")
        for (name, a, b) in [("minX", onceBounds.minX, boxBounds.minX), ("minY", onceBounds.minY, boxBounds.minY),
                             ("maxX", onceBounds.maxX, boxBounds.maxX), ("maxY", onceBounds.maxY, boxBounds.maxY)] {
            XCTAssertLessThanOrEqual(abs(a - b), 2, "the first Undo puts \(name) back: \(onceBounds) vs \(boxBounds)")
        }
        undo.tap()
        sleep(1)
        let twice = try probe()
        keep("mend-5-undo-apply")
        XCTAssertTrue(Self.handles(in: twice, around: result).isEmpty, "no handle once the Apply is undone")
        let backShare = Self.share(of: twice, along: result)
        XCTAssertGreaterThanOrEqual(backShare, 0.8, "the ring is back: \(backShare) of the samples teal")
    }

    // MARK: - Reading the canvas

    enum Corner: CaseIterable { case topLeft, topRight, bottomLeft, bottomRight }

    /// The canvas band across the window's width.
    private func bandRect() -> CGRect {
        let band = RingCentre.canvasBand(app)
        return CGRect(x: 0, y: band.lowerBound, width: window.frame.width, height: band.upperBound - band.lowerBound)
    }

    /// The share of teal along the top and bottom sides, 3 points outside
    /// `result`, every point, skipping 10 points round each corner and the
    /// middle.
    static func share(of probe: CanvasPixelProbe, along result: CGRect) -> Double {
        var hits = 0, total = 0
        for y in [result.minY - 3, result.maxY + 3] {
            var x = result.minX + 10
            while x <= result.maxX - 10 {
                if abs(x - result.midX) > 10 {
                    total += 1
                    if grid(around: CGPoint(x: x, y: y)).contains(where: { isTeal(probe, $0) }) { hits += 1 }
                }
                x += 1
            }
        }
        return total == 0 ? 0 : Double(hits) / Double(total)
    }

    /// The handles found round the result's corners: in a 16 x 16 point
    /// window round each corner, a point whose every channel is at least 235
    /// with four teal points at radius 4.5 round it (the selected box's handle, as `CanvasGeometryUITests` reads it).
    static func handles(in probe: CanvasPixelProbe, around result: CGRect) -> [Corner: CGPoint] {
        var found: [Corner: CGPoint] = [:]
        for corner in Corner.allCases {
            let c: CGPoint
            switch corner {
            case .topLeft: c = CGPoint(x: result.minX, y: result.minY)
            case .topRight: c = CGPoint(x: result.maxX, y: result.minY)
            case .bottomLeft: c = CGPoint(x: result.minX, y: result.maxY)
            case .bottomRight: c = CGPoint(x: result.maxX, y: result.maxY)
            }
            search: for dy in stride(from: -8.0, through: 8.0, by: 0.5) {
                for dx in stride(from: -8.0, through: 8.0, by: 0.5) {
                    let p = CGPoint(x: c.x + dx, y: c.y + dy)
                    let (r, g, b) = probe.rgb(p.x, p.y)
                    guard r >= 235, g >= 235, b >= 235 else { continue }
                    let ring = [CGPoint(x: p.x, y: p.y - 4.5), CGPoint(x: p.x, y: p.y + 4.5),
                                CGPoint(x: p.x - 4.5, y: p.y), CGPoint(x: p.x + 4.5, y: p.y)]
                    if ring.allSatisfy({ isTeal(probe, $0) }) {
                        found[corner] = p
                        break search
                    }
                }
            }
        }
        return found
    }

    static func isTeal(_ probe: CanvasPixelProbe, _ p: CGPoint) -> Bool {
        let (r, g, b) = probe.rgb(p.x, p.y)
        return CanvasPixelProbe.Tint.teal.matches(r, g, b)
    }

    /// Nine points a third of a point apart round `p`.
    static func grid(around p: CGPoint) -> [CGPoint] {
        [-1, 0, 1].flatMap { dy in [-1, 0, 1].map { dx in CGPoint(x: p.x + CGFloat(dx) / 3, y: p.y + CGFloat(dy) / 3) } }
    }

    private var window: XCUIElement { app.windows.firstMatch }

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
