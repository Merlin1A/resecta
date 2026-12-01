import XCTest

/// A box at rest stays sharp at a deep zoom. The committed boxes are layers
/// the screen draws at its own resolution, so at 4 x fit the step from the
/// paper to the box is as sharp as at fit: along a row and a column through
/// the box's middle, the outermost mark that is not paper on each side moves
/// by at most one device pixel when the scan's threshold goes from 8 to 40.
/// A bitmap drawn at fit and scaled up spreads each side over several.
///
/// The box is drawn by hand on white paper at the window's middle across,
/// in the clear block of the one-page fixture (`--clearPageDoc`), and the zoom is read from the canvas's read-out
/// (`--canvasReadOut`) or, when the read-out is not found, from the box's
/// drawn width against its width at fit.
///
/// A box at the page's edge is cut to the page, and its veil is snapped
/// outward to the device's pixel lines; the boxes' container clips to the
/// overlay, so at a deep zoom nothing of the box shows past the page's edge:
/// beside the edge, the box's rows read as the canvas background reads in a
/// row above the box.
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
        launchEditor(document: "--clearPageDoc")

        let page = try XCTUnwrap(try probe().fitPage(), "the page at fit is measurable")
        let white = try XCTUnwrap(whiteAreaAcrossTheMiddle(page: page),
                                  "no white 140 x 50 area at the window's middle across on the fit page")
        let drawn = white.insetBy(dx: 50, dy: 13)
        drawBox(drawn)
        tap(CGPoint(x: white.minX + 5, y: white.midY))
        sleep(1)
        try centreTheBox()
        putTheBoxAtRest()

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

        putTheBoxAtRest()
        let deep = try XCTUnwrap(try read(), "the box at the deep zoom")
        keepScreenshot("box-at-rest-deep-zoom")
        for (name, eight, forty) in [("left", deep.eight.left, deep.forty.left), ("right", deep.eight.right, deep.forty.right),
                                     ("top", deep.eight.top, deep.forty.top), ("bottom", deep.eight.bottom, deep.forty.bottom)] {
            XCTAssertLessThanOrEqual(abs(eight - forty), 1, String(format:
                "the box's %@ side at %.2f x fit spreads over %d device pixels (step 8 at %d, step 40 at %d)",
                name, zoom, abs(eight - forty), eight, forty))
        }
    }

    func testABoxAtThePagesEdgeDrawsNothingPastItAtFourTimesFit() throws {
        launchEditor()
        let page = try XCTUnwrap(try probe().fitPage(), "the page at fit is measurable")
        let white = try XCTUnwrap(whiteAreaAtTheLeftEdge(page: page),
                                  "no white 40 x 50 area at the fit page's left edge")
        // Dragged from inside the page to 8 points past its left edge: the box is cut to the page.
        drawBox(from: CGPoint(x: white.minX + 26, y: white.minY + 13), to: CGPoint(x: page.minX - 8, y: white.minY + 37))
        tap(CGPoint(x: page.midX, y: page.minY + page.height * 0.9))
        sleep(1)
        try centreTheBox()

        let fitHeight = try XCTUnwrap(try boxOnScreen(), "the box at fit").height
        let fitScale = readOutScale()
        var zoom: CGFloat = 1
        var pinches = 0
        while zoom < 4 && pinches < 5 {
            CanvasPinch.once(in: app)
            pinches += 1
            try showThePagesLeftEdge()
            let box = try XCTUnwrap(try boxOnScreen(), "the box after \(pinches) pinches")
            if let fitScale, let scale = readOutScale() {
                zoom = scale / fitScale
            } else {
                zoom = box.height / fitHeight
            }
        }
        XCTAssertGreaterThanOrEqual(zoom, 4, String(format: "the zoom reached %.2f x fit after %d pinches", zoom, pinches))

        keepScreenshot("box-at-the-pages-edge-deep-zoom")
        let raw = XCUIScreen.main.screenshot()
        let shot = try XCTUnwrap(CanvasPixelProbe(raw, windowSize: window.frame.size))
        let scale = CGFloat(try XCTUnwrap(raw.image.cgImage).width) / window.frame.width
        let box = try XCTUnwrap(shot.tintBounds(.teal, in: canvasArea().insetBy(dx: 1, dy: 4)), "the box at the deep zoom")
        let above = box.minY - max(10, box.height * 0.3)
        XCTAssertGreaterThan(above, canvasArea().minY, "no row above the box to read the background in")
        // The page's left edge: the first page-white device pixel along the row above the box.
        let edge = try XCTUnwrap((0..<Int(box.maxX * scale)).first { x in
            let (r, g, b) = shot.rgb((CGFloat(x) + 0.5) / scale, above)
            return r >= 250 && g >= 250 && b >= 250
        }, "no page edge found above the box")
        XCTAssertGreaterThanOrEqual(edge, 12, "less than 12 device pixels of canvas background beside the page's edge")
        XCTAssertLessThanOrEqual(abs(Int((box.minX * scale).rounded()) - edge), 4,
                                 "the box's line starts at device pixel \(Int((box.minX * scale).rounded())), not at the page's edge \(edge)")
        var past: [String] = []
        for y in [box.minY + 0.5, box.minY + box.height * 0.25, box.midY, box.minY + box.height * 0.75, box.maxY - 0.5] {
            for x in max(0, edge - 12)..<edge {
                let px = (CGFloat(x) + 0.5) / scale
                let (r, g, b) = shot.rgb(px, y)
                let (br, bg, bb) = shot.rgb(px, above)
                if abs(r - br) > 8 || abs(g - bg) > 8 || abs(b - bb) > 8 {
                    past.append("(\(x), \(Int((y * scale).rounded()))): \(r),\(g),\(b) where the background reads \(br),\(bg),\(bb)")
                }
            }
        }
        XCTAssertTrue(past.isEmpty, String(format: "at %.2f x fit the box shows past the page's edge (device pixel %d) at %d points: %@",
                                           zoom, edge, past.count, past.prefix(6).joined(separator: "; ")))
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

    /// A fixture in the editor (the 23-page one unless `document` names
    /// another), with the canvas's read-out on.
    nonisolated func launchEditor(document: String = "--multipageDoc") {
        app.launchArguments = ["--uitesting", "--loadTestDocument", document, "--canvasReadOut"]
        app.launch()
        XCTAssertTrue(app.buttons["drawTool"].waitForExistence(timeout: 60), "the editor never appeared")
        let toast = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Text layer detected'")).firstMatch
        if toast.waitForExistence(timeout: 4) { _ = toast.waitForNonExistence(timeout: 20) }
        sleep(1)
    }

    nonisolated func probe() throws -> CanvasPixelProbe {
        try XCTUnwrap(CanvasPixelProbe(XCUIScreen.main.screenshot(), windowSize: window.frame.size))
    }

    nonisolated func point(_ p: CGPoint) -> XCUICoordinate {
        window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x, dy: p.y))
    }

    nonisolated func tap(_ p: CGPoint) { point(p).tap() }

    /// Leaves no box selected, so the box is read at rest: a selected box's
    /// handles sit on its sides, and the scan through its middle would read
    /// a side's handle in place of its line. While the selection bar shows,
    /// a tap on the canvas's top-left corner, well clear of the centred box,
    /// clears it.
    nonisolated func putTheBoxAtRest() {
        let selected = app.descendants(matching: .any).matching(identifier: "selectionBarCount").firstMatch
        for _ in 0..<2 where selected.exists {
            let area = canvasArea()
            tap(CGPoint(x: area.minX + 20, y: area.minY + 20))
            _ = selected.waitForNonExistence(timeout: 3)
        }
        XCTAssertFalse(selected.exists, "the box is still selected: its handles would be read as its sides")
        sleep(1)
    }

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

    /// The 140 x 50 area of the fit page, centred across the window, nearest
    /// the canvas's middle down, in 10-point steps through the page's middle
    /// half, every point of which is white (at least 250): the pinch zooms
    /// about the canvas's middle, so a box there stays on screen.
    nonisolated func whiteAreaAcrossTheMiddle(page: CGRect) throws -> CGRect? {
        let shot = try probe()
        let size = CGSize(width: 140, height: 50)
        let x = window.frame.midX - size.width / 2
        guard x >= page.minX + 10, x + size.width <= page.maxX - 10 else { return nil }
        let area = canvasArea()
        let top = max(page.minY + 20, area.minY + area.height * 0.25)
        let bottom = min(page.minY + page.height * 0.8, area.maxY - area.height * 0.25)
        let nearestTheMiddle = stride(from: top, through: bottom - size.height, by: 10)
            .sorted { abs($0 + size.height / 2 - area.midY) < abs($1 + size.height / 2 - area.midY) }
        for y in nearestTheMiddle {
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

    /// The first 40 x 50 area of the fit page against its left edge, in
    /// 10-point steps down the page's middle half, every point of which is
    /// white (at least 250).
    nonisolated func whiteAreaAtTheLeftEdge(page: CGRect) throws -> CGRect? {
        let shot = try probe()
        let size = CGSize(width: 40, height: 50)
        let area = canvasArea()
        let top = max(page.minY + 20, area.minY + area.height * 0.25)
        let bottom = min(page.minY + page.height * 0.8, area.maxY - area.height * 0.25)
        for y in stride(from: top, through: bottom - size.height, by: 10) {
            let r = CGRect(origin: CGPoint(x: page.minX + 1, y: y), size: size)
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
        guard let match = label.range(of: #"(\d+) (?:box|boxes)"#, options: .regularExpression) else { return 0 }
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
        drawBox(from: CGPoint(x: box.minX, y: box.minY), to: CGPoint(x: box.maxX, y: box.maxY))
    }

    /// Draws one box with the Rectangle tool, dragged from `start` to `end`,
    /// and waits for the count.
    nonisolated func drawBox(from start: CGPoint, to end: CGPoint) {
        let count = currentRegionCount()
        setDrawTool("Drawing mode active")
        point(start).press(forDuration: 0.05, thenDragTo: point(end), withVelocity: .slow, thenHoldForDuration: 0.2)
        setDrawTool("Tap to enter drawing mode")
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline, currentRegionCount() != count + 1 { usleep(250_000) }
        XCTAssertEqual(currentRegionCount(), count + 1, "the box drew")
    }

    /// The box on screen: its teal line's bounds in the canvas, in window points.
    nonisolated func boxOnScreen() throws -> CGRect? {
        try probe().tintBounds(.softTeal, in: canvasArea().insetBy(dx: 4, dy: 4))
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

    /// Pans the canvas to its left end, where the page's left edge shows
    /// with the canvas background beside it, then up or down so the box
    /// sits at the window's middle. A pinch zooms about the canvas's middle,
    /// so a box at the page's edge leaves the window; the pans start on the
    /// page well clear of it (the sideways one above it), and end slowly so the canvas does not glide on.
    nonisolated func showThePagesLeftEdge() throws {
        let area = canvasArea()
        for _ in 0..<4 {
            if try probe().isBackground(CGPoint(x: area.minX + 2, y: area.midY)) { break }
            let start = CGPoint(x: area.minX + 60, y: area.minY + 40)
            point(start).press(forDuration: 0.05, thenDragTo: point(CGPoint(x: area.maxX - 20, y: start.y)),
                               withVelocity: .slow, thenHoldForDuration: 0.2)
            sleep(2)
        }
        guard let box = try boxOnScreen(), abs(area.midY - box.midY) > 20 else { return }
        let start = CGPoint(x: min(box.maxX + 30, area.maxX - 20), y: box.midY)
        point(start).press(forDuration: 0.05, thenDragTo: point(CGPoint(x: start.x, y: start.y + area.midY - box.midY)),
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
              let line = CanvasPixelProbe(shot, windowSize: size)?.tintBounds(.softTeal, in: canvasArea().insetBy(dx: 4, dy: 4))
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
