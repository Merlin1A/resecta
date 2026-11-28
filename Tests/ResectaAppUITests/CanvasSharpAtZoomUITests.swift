import XCTest

/// A box at rest stays sharp at a deep zoom. The committed boxes are layers
/// the screen draws at its own resolution, so at 4 x fit the step from the
/// paper to the box is as sharp as at fit: along a row and a column through
/// the box's middle, the outermost mark that is not paper on each side moves
/// by at most one device pixel when the scan's threshold goes from 8 to 40.
/// A bitmap drawn at fit and scaled up spreads each side over several.
///
/// The box is drawn by hand on white paper at the window's middle across,
/// on the 23-page fixture, and the zoom is read from the canvas's read-out
/// (`--canvasReadOut`) or, when the read-out is not found, from the box's
/// drawn width against its width at fit.
///
/// nonisolated: an XCUITest drives a separate process and touches no
/// @MainActor state.
nonisolated final class CanvasSharpAtZoomUITests: XCTestCase {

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

    func testABoxAtRestIsSharpAtFourTimesFit() throws {
        app.launchArguments = ["--uitesting", "--loadTestDocument", "--multipageDoc", "--canvasReadOut"]
        app.launch()
        XCTAssertTrue(app.buttons["drawTool"].waitForExistence(timeout: 60), "the editor never appeared")
        let toast = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Text layer detected'")).firstMatch
        if toast.waitForExistence(timeout: 4) { _ = toast.waitForNonExistence(timeout: 20) }
        sleep(1)

        let page = try XCTUnwrap(try probe().fitPage(), "the page at fit is measurable")
        let white = try XCTUnwrap(whiteAreaAcrossTheMiddle(page: page),
                                  "no white 140 x 50 area at the window's middle across on the fit page")
        let drawn = white.insetBy(dx: 50, dy: 13)
        drawBox(drawn)
        tap(CGPoint(x: white.minX + 5, y: white.midY))
        sleep(1)
        try centreTheBox()

        let fit = try XCTUnwrap(try read(), "the box at fit")
        let fitWidth = fit.width(step: 40)
        let fitScale = readOutScale()
        var zoom: CGFloat = 1
        var pinches = 0
        while zoom < 4 && pinches < 5 {
            CanvasPinch.once(in: app)
            pinches += 1
            try centreTheBox()
            let now = try XCTUnwrap(try read(), "the box after \(pinches) pinches")
            if let fitScale, let scale = readOutScale() {
                zoom = scale / fitScale
            } else {
                zoom = CGFloat(now.width(step: 40)) / CGFloat(fitWidth)
            }
        }
        XCTAssertGreaterThanOrEqual(zoom, 4, String(format: "the zoom reached %.2f x fit after %d pinches", zoom, pinches))

        let deep = try XCTUnwrap(try read(), "the box at the deep zoom")
        keepScreenshot("box-at-rest-deep-zoom")
        for (name, eight, forty) in [("left", deep.eight.left, deep.forty.left), ("right", deep.eight.right, deep.forty.right),
                                     ("top", deep.eight.top, deep.forty.top), ("bottom", deep.eight.bottom, deep.forty.bottom)] {
            XCTAssertLessThanOrEqual(abs(eight - forty), 1, String(format:
                "the box's %@ side at %.2f x fit spreads over %d device pixels (step 8 at %d, step 40 at %d)",
                name, zoom, abs(eight - forty), eight, forty))
        }
    }
}

// MARK: - Helpers

private extension CanvasSharpAtZoomUITests {
    /// The two scans of the box's row and column, in device pixels of the
    /// cut it was read in.
    nonisolated struct Reading {
        let eight: CanvasPixelProbe.Edges
        let forty: CanvasPixelProbe.Edges
        func width(step: Int) -> Int { step == 8 ? eight.right - eight.left + 1 : forty.right - forty.left + 1 }
    }

    nonisolated var window: XCUIElement { app.windows.firstMatch }

    nonisolated func probe() throws -> CanvasPixelProbe {
        try XCTUnwrap(CanvasPixelProbe(XCUIScreen.main.screenshot(), windowSize: window.frame.size))
    }

    nonisolated func point(_ p: CGPoint) -> XCUICoordinate {
        window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x, dy: p.y))
    }

    nonisolated func tap(_ p: CGPoint) { point(p).tap() }

    /// The canvas a box is read on: the page's scroll view, short of the
    /// navigation bar and the editor's bars, whose glyphs can be teal too.
    nonisolated func canvasArea() -> CGRect {
        let scroll = CanvasPinch.canvas(in: app).frame
        var area = scroll.intersection(window.frame)
        let bar = app.navigationBars.firstMatch
        if bar.exists, bar.frame.maxY > area.minY {
            area = CGRect(x: area.minX, y: bar.frame.maxY + 2, width: area.width, height: max(0, area.maxY - bar.frame.maxY - 2))
        }
        for id in ["drawTool", "pageNavCounter", "selectionBarCount", "selectionBarDuplicate", "selectionBarDelete"] {
            let e = app.descendants(matching: .any).matching(identifier: id).firstMatch
            guard e.exists else { continue }
            let f = e.frame.insetBy(dx: 0, dy: -8)
            guard f.intersects(area) else { continue }
            if f.midY > area.midY {
                area = CGRect(x: area.minX, y: area.minY, width: area.width, height: max(0, f.minY - area.minY))
            } else {
                area = CGRect(x: area.minX, y: f.maxY, width: area.width, height: max(0, area.maxY - f.maxY))
            }
        }
        return area
    }

    /// The first 140 x 50 area of the fit page, centred across the window,
    /// in 10-point steps down the page's middle half, every point of which is
    /// white (at least 250): the pinch zooms about the canvas's middle, so a
    /// box there stays on screen.
    nonisolated func whiteAreaAcrossTheMiddle(page: CGRect) throws -> CGRect? {
        let shot = try probe()
        let size = CGSize(width: 140, height: 50)
        let x = window.frame.midX - size.width / 2
        guard x >= page.minX + 10, x + size.width <= page.maxX - 10 else { return nil }
        let area = canvasArea()
        let top = max(page.minY + 20, area.minY + area.height * 0.25)
        let bottom = min(page.minY + page.height * 0.8, area.maxY - area.height * 0.25)
        for y in stride(from: top, through: bottom - size.height, by: 10) {
            let r = CGRect(origin: CGPoint(x: x, y: y), size: size)
            let every = stride(from: r.minY, to: r.maxY, by: 1).allSatisfy { py in
                stride(from: r.minX, to: r.maxX, by: 1).allSatisfy { px in
                    let (cr, cg, cb) = shot.rgb(px, py)
                    return cr >= 250 && cg >= 250 && cb >= 250
                }
            }
            if every { return r }
        }
        return nil
    }

    nonisolated var counter: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "pageNavCounter").firstMatch
    }

    nonisolated func currentRegionCount() -> Int {
        guard counter.waitForExistence(timeout: 5) else { return -1 }
        let label = counter.label
        guard let match = label.range(of: #"(\d+) regions?"#, options: .regularExpression) else { return 0 }
        return Int(label[match].split(separator: " ").first ?? "") ?? -1
    }

    nonisolated func setDrawTool(_ value: String) {
        let tool = app.buttons["drawTool"]
        for _ in 0..<3 {
            tool.tap()
            let deadline = Date().addingTimeInterval(6)
            while Date() < deadline {
                if tool.drawToolReads(value) { return }
                usleep(250_000)
            }
        }
        XCTFail("The Rectangle tool never read \(value).")
    }

    /// Draws one box with the Rectangle tool and waits for the count.
    nonisolated func drawBox(_ box: CGRect) {
        let count = currentRegionCount()
        setDrawTool("Drawing mode active")
        point(CGPoint(x: box.minX, y: box.minY)).press(forDuration: 0.05,
            thenDragTo: point(CGPoint(x: box.maxX, y: box.maxY)), withVelocity: .slow, thenHoldForDuration: 0.2)
        setDrawTool("Tap to enter drawing mode")
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline, currentRegionCount() != count + 1 { usleep(250_000) }
        XCTAssertEqual(currentRegionCount(), count + 1, "the box drew")
    }

    /// The box on screen: its teal line's bounds in the canvas, in window points.
    nonisolated func boxOnScreen() throws -> CGRect? {
        try probe().tintBounds(.teal, in: canvasArea().insetBy(dx: 4, dy: 4))
    }

    /// Pans the canvas so the box sits at the window's middle. The drag
    /// starts 30 points beside the box, on the white paper round it, so it
    /// pans and neither moves nor selects the box; it ends slowly so the
    /// canvas does not glide on.
    nonisolated func centreTheBox() throws {
        guard let box = try boxOnScreen() else { return }
        let area = canvasArea()
        let shift = CGVector(dx: area.midX - box.midX, dy: area.midY - box.midY)
        guard abs(shift.dx) > 20 || abs(shift.dy) > 20 else { return }
        let start = CGPoint(x: shift.dx >= 0 ? box.maxX + 30 : box.minX - 30, y: box.midY)
        point(start).press(forDuration: 0.05, thenDragTo: point(CGPoint(x: start.x + shift.dx, y: start.y + shift.dy)),
                           withVelocity: .slow, thenHoldForDuration: 0.2)
        sleep(2)
    }

    /// The edge scan of the box at the zoom on screen: the row and the column
    /// through its middle, in a cut of the screenshot round its line wide
    /// enough to hold its faint edge and keyline, on paper (255, 255, 255)
    /// with steps 8 and 40. Fails when the cut is not paper at its rim.
    nonisolated func read() throws -> Reading? {
        let shot = XCUIScreen.main.screenshot()
        let size = window.frame.size
        guard let bitmap = shot.image.cgImage, size.width > 0,
              let line = CanvasPixelProbe(shot, windowSize: size)?.tintBounds(.teal, in: canvasArea().insetBy(dx: 4, dy: 4))
        else { return nil }
        let scale = CGFloat(bitmap.width) / size.width
        let margin = max(6, line.height * 0.25)
        let cut = line.insetBy(dx: -margin, dy: -margin)
            .applying(CGAffineTransform(scaleX: scale, y: scale)).integral
            .intersection(CGRect(x: 0, y: 0, width: bitmap.width, height: bitmap.height))
        guard let image = bitmap.cropping(to: cut) else { return nil }
        let row = Int(((line.midY * scale) - cut.minY).rounded())
        let column = Int(((line.midX * scale) - cut.minX).rounded())
        let paper = (r: 255, g: 255, b: 255)
        guard let eight = CanvasPixelProbe.edges(in: image, row: row, column: column, paper: paper, step: 8),
              let forty = CanvasPixelProbe.edges(in: image, row: row, column: column, paper: paper, step: 40) else { return nil }
        XCTAssertTrue(eight.left > 0 && eight.top > 0 && eight.right < image.width - 1 && eight.bottom < image.height - 1,
                      "the cut round the box is not paper at its rim: \(eight) in \(image.width) x \(image.height)")
        return Reading(eight: eight, forty: forty)
    }

    /// The canvas's scale from its read-out (`page=…; scale=…; …`), or nil
    /// when the read-out is not found.
    nonisolated func readOutScale() -> CGFloat? {
        let e = app.descendants(matching: .any).matching(NSPredicate(format: "value BEGINSWITH %@", "page=")).firstMatch
        guard e.exists, let value = e.value as? String else { return nil }
        for field in value.components(separatedBy: "; ") where field.hasPrefix("scale=") {
            return Double(field.dropFirst("scale=".count)).map { CGFloat($0) }
        }
        return nil
    }

    nonisolated func keepScreenshot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
