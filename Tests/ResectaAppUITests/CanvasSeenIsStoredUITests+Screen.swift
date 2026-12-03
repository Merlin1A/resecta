import XCTest

// The screen test's means: launching a fixture, Search, Settings and the
// run; the zoom and the scan window; measuring a rectangle in each view; and
// comparing the two (the read-out is in CanvasSeenIsStoredUITests+ReadOut.swift).
// Every rectangle is in points of the page as displayed, from its bottom-left
// corner, unless a line says otherwise.
nonisolated extension CanvasSeenIsStoredUITests {

    var window: XCUIElement { app.windows.firstMatch }

    func launch(_ page: Page, _ extra: [String], quality: Int) throws {
        app.launchArguments = ["--uitesting", "--loadTestDocument", page.argument, "--canvasReadOut",
                               "--seedExportQuality=\(quality)"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["drawTool"].waitForExistence(timeout: 30), "the editor never opened \(page.argument)")
        let toast = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Text layer detected'")).firstMatch
        if toast.waitForExistence(timeout: 5) {
            XCTAssertTrue(toast.waitForNonExistence(timeout: 20), "the text-layer toast never cleared")
        }
        sleep(1)
        if page.index > 0 { try turnTo(page.index, .editor) }
        // The editor's read-out is checked against the page itself, as the preview's is: once per launch, at fit,
        // before any pinch, since every expected rectangle and turn into page points in the editor goes through it.
        // The editor's view stands between its bars, so at fit the whole page is on screen and the check reads
        // all four of its edges: no strip of the page is covered.
        try requireReadOutOnThePage(try readOutNow(.editor), try shot(), .editor)
    }

    func searchAndApply(_ text: String) throws {
        app.buttons["searchRedact"].tap()
        let field = app.textFields["Search text"]
        XCTAssertTrue(field.waitForExistence(timeout: 15), "the Search sheet opened")
        field.tap()
        if let old = field.value as? String, !old.isEmpty, old != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        field.typeText(text)
        let selectAll = app.buttons["Select All"]
        XCTAssertTrue(selectAll.waitForExistence(timeout: 15), "Search found \(text)")
        selectAll.tap()
        let apply = app.buttons["searchApplyButton"]
        XCTAssertTrue(apply.waitForExistence(timeout: 5) && apply.isEnabled, "Apply is enabled")
        apply.tap()
        let marked = app.staticTexts.matching(NSPredicate(format: #"label BEGINSWITH "Marked""#)).firstMatch
        XCTAssertTrue(marked.waitForExistence(timeout: 15), "the apply placed the boxes for \(text)")
        let dismiss = app.buttons["searchDismissButton"].firstMatch
        XCTAssertTrue(dismiss.waitForExistence(timeout: 10), "the sheet can be closed")
        dismiss.tap()
        XCTAssertTrue(dismiss.waitForNonExistence(timeout: 10), "the sheet closed")
        sleep(1)
    }

    func setDrawMode(_ on: Bool) throws {
        let tool = app.buttons["drawTool"]
        XCTAssertTrue(tool.waitForExistence(timeout: 10), "the Rectangle tool is not present")
        for _ in 0..<3 {
            if tool.drawToolReads("Drawing mode active") == on { return }
            tool.tap()
            let deadline = Date().addingTimeInterval(6)
            while Date() < deadline {
                if tool.drawToolReads("Drawing mode active") == on { return }
                usleep(250_000)
            }
        }
        XCTFail("the Rectangle tool did not turn drawing \(on ? "on" : "off")")
    }

    func keepEditing() throws {
        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), "the Preview has no back button")
        back.tap()
        let keep = app.descendants(matching: .any)["keepEditingAction"]
        XCTAssertTrue(keep.waitForExistence(timeout: 10), "the results offer no Keep Editing")
        keep.tap()
        XCTAssertTrue(app.buttons["drawTool"].waitForExistence(timeout: 15), "Keep Editing did not return to the editor")
        sleep(1)
    }

    func setQuality(_ quality: Int) throws {
        let overflow = app.editorOverflowButton
        XCTAssertTrue(overflow.waitForExistence(timeout: 10), "the editor's menu button is missing")
        overflow.tap()
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5), "the menu has no Settings row")
        settings.tap()
        // Settings opens as a half sheet; the quality's row lies below Redaction Boxes, out of sight until scrolled to.
        // The row is matched by label at any element type: as a Button it matched nothing while on screen. It shows
        // as the text "Output Quality", which the query never counts hittable (a touch there goes to the row's menu),
        // so the scroll stops once the row stands inside the list's band, clear of the bar above it, and the tap
        // lands on the row's value at its trailing end, which opens the menu.
        let rowLabel = NSPredicate(format: "label == %@ OR label == %@", "Output quality in dots per inch", "Output Quality")
        let picker = app.descendants(matching: .any).matching(rowLabel).firstMatch
        let list = app.descendants(matching: .any)["settingsView"]
        XCTAssertTrue(list.waitForExistence(timeout: 10), "Settings did not open")
        func shown() -> Bool {
            picker.exists && (list.frame.minY + 80...list.frame.maxY - 60).contains(picker.frame.midY)
        }
        for _ in 0..<8 where !shown() { list.swipeUp(velocity: .slow) }
        if !shown() {
            let near = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS %@", "quality", "DPI"))
            print("WITNESS Settings' rows named for quality: "
                  + "\(near.allElementsBoundByIndex.map { "\($0.elementType.rawValue) '\($0.label)' \($0.frame)" })")
        }
        XCTAssertTrue(shown(), "Settings shows no output quality")
        list.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: list.frame.width - 60, dy: picker.frame.midY - list.frame.minY)).tap()
        let choice = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "\(quality) DPI")).firstMatch
        if !choice.waitForExistence(timeout: 5) {
            let menu = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "DPI"))
            print("WITNESS the quality's menu shows: "
                  + "\(menu.allElementsBoundByIndex.map { "\($0.elementType.rawValue) '\($0.label)' \($0.frame)" })")
        }
        XCTAssertTrue(choice.exists, "the quality \(quality) is not offered")
        choice.tap()
        let done = app.buttons["Done"].firstMatch
        if done.waitForExistence(timeout: 5) { done.tap() }
        XCTAssertTrue(app.buttons["drawTool"].waitForExistence(timeout: 10), "Settings did not close")
        sleep(1)
    }

    /// Runs Redact, opens the Preview at `page`, and measures each rectangle
    /// there, after reading the file's page at fit (rules 5, 10 and 13).
    func runAndMeasurePreview(_ rects: [CGRect], scans: [Scans], page: Page, quality: Int,
                                      printLargestStep: Bool = false) throws -> [Measured] {
        let editorReadOut = try readOutNow(.editor)
        let redact = app.buttons["redactButton"].firstMatch
        XCTAssertTrue(redact.waitForExistence(timeout: 10), "Redact is not in the bar")
        redact.tap()
        XCTAssertTrue(app.descendants(matching: .any)["verificationResults"].waitForExistence(timeout: 120),
                      "the run did not reach its results")
        return try openPreviewAndMeasure(rects, scans: scans, page: page, quality: quality, editor: editorReadOut,
                                         printLargestStep: printLargestStep)
    }

    /// From the run's results: opens the Preview at `page` and measures each
    /// rectangle there, after reading the file's page at fit (rules 5, 10 and 13).
    func openPreviewAndMeasure(_ rects: [CGRect], scans: [Scans], page: Page, quality: Int, editor editorReadOut: ReadOut,
                               printLargestStep: Bool = false) throws -> [Measured] {
        let open = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Preview Redacted Document")).firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10), "the results offer no Preview")
        open.tap()
        XCTAssertTrue(app.descendants(matching: .any)["redactedPreview"].waitForExistence(timeout: 30),
                      "the Preview did not open")
        sleep(2)
        if page.index > 0 { try turnTo(page.index, .preview) }

        let fit = try readOutNow(.preview)
        try requirePaintedAt(quality, page: page, preview: fit, editor: editorReadOut)
        let fitShot = try shot()
        try requireReadOutOnThePage(fit, fitShot, .preview)

        var measured: [Measured] = []
        for (rect, s) in zip(rects, scans) { measured.append(try measure(.preview, rect, scans: s, page: page)) }
        let fills = measured.compactMap { $0.fills[1].map { $0.rect } }
        try requireInkInPlace(fitShot, fit, fills: fills, page: page, printLargestStep: printLargestStep)
        return measured
    }

    /// The editor shows one page at a time and turns with its page bar's Next;
    /// the preview scrolls.
    func turnTo(_ index: Int, _ view: View) throws {
        for _ in 0..<8 {
            if try readOutNow(view).page == index { return }
            if view == .editor {
                let next = app.buttons["pageNavNext"]
                XCTAssertTrue(next.waitForExistence(timeout: 5), "the editor's page bar has no Next")
                next.tap()
            } else {
                readOutElement(view).swipeUp()
            }
            sleep(1)
        }
        throw failure("the \(view) did not reach page \(index + 1)")
    }

    // MARK: - Zoom and the scan window

    /// Pinches `view` until its scale is at least four times its fit and no more
    /// than lets `rect` (page points), grown by the scan window's margin, fit the
    /// visible band; then drags the page until the grown rectangle lies in the
    /// band. Each pinch asks for the ratio still wanted, so the scale closes on
    /// the range from either side (a pinch of 2 lands near 1.8, and three of them
    /// overshoot). With `shownHeight`, the floor is also the scale that shows
    /// `rect` that many screen points high (a found box's tag on a turned page).
    /// No view zooms past its ceiling (`ceiling(_:)`): a floor above it fails, naming the ceiling.
    /// A pinch loses the first part of its scale before the view
    /// follows, about 0.1 of the scale's log, and a pinch asked for less moves
    /// nothing: each asks for that much more, as the pinch before it lost. A
    /// finger that lands on a box selects it, so in the editor each pinch is
    /// followed by a tap on the paper while a box is selected. It prints the
    /// scales the pinches reached.
    /// The most a view zooms in at its read-out's fit: the app's ceiling, 8 times the fit,
    /// or PDFKit's default where that is lower.
    static func ceiling(_ readOut: ReadOut) -> CGFloat { min(pinchCeiling, ceilingMultiple * readOut.fit) }

    func zoom(_ view: View, keeping rect: CGRect, shownHeight: CGFloat = 0) throws -> ReadOut {
        var readOut = try readOutNow(view)
        let band = visibleBand(view)
        let low = max(readOut.fit * Self.zoom, shownHeight / rect.height)
        let ceiling = Self.ceiling(readOut)
        let high = min((band.width - 2 * Self.windowMargin) / rect.width,
                       (band.height - 2 * Self.windowMargin) / rect.height, ceiling)
        guard low * 1.03 < ceiling else {
            throw failure("\(rect) needs scale \(low) in the \(view), past the ceiling \(ceiling)")
        }
        guard high > low * 1.03 else {
            throw failure("\(rect) with its margin does not fit the \(view)'s band \(band) at \(low / readOut.fit) x fit")
        }
        let aim = min((low * high).squareRoot(), low * 1.2)
        var reached: [String] = []
        var lost: CGFloat = 0.1
        for _ in 0..<12 where readOut.scale < low * 0.999 || readOut.scale > high + 0.001 {
            let want = log(aim / readOut.scale)
            let ask = min(log(2), max(log(0.5), want + (want >= 0 ? lost : -lost)))
            let before = readOut.scale
            readOutElement(view).pinch(withScale: exp(ask), velocity: (ask >= 0 ? 1 : -1) * max(0.2, abs(exp(ask) - 1) * 1.5))
            sleep(1)
            if view == .editor { try clearSelection() }
            readOut = try readOutNow(view)
            let got = log(readOut.scale / before)
            lost = abs(got) > 0.01 ? max(0.02, abs(ask) - abs(got)) : lost + 0.1
            reached.append(String(format: "%.3f", readOut.scale / readOut.fit))
        }
        print("WITNESS the \(view)'s pinches reached \(reached) x fit; wanted \(low / readOut.fit) to \(high / readOut.fit); "
              + "the last pinch lost \(String(format: "%.3f", lost)) of the scale's log")
        guard readOut.scale >= low * 0.999, readOut.scale <= high + 0.001 else {
            throw failure("the \(view) reached \(readOut.scale / readOut.fit) x fit (scale \(readOut.scale)), "
                          + "not between \(low / readOut.fit) x and \(high / readOut.fit) x")
        }
        for _ in 0..<10 {
            let wanted = readOut.window(rect).insetBy(dx: -Self.windowMargin, dy: -Self.windowMargin)
            if band.contains(wanted) { return readOut }
            let move = CGVector(dx: band.midX - wanted.midX, dy: band.midY - wanted.midY)
            guard let path = try dragPath(moving: move, in: band, view) else {
                throw failure("the \(view) shows no paper to start a drag from")
            }
            point(path.0).press(forDuration: 0.05, thenDragTo: point(path.1), withVelocity: .slow, thenHoldForDuration: 0.3)
            sleep(1)
            readOut = try readOutNow(view)
        }
        throw failure("the \(view) did not bring \(rect) into view")
    }

    /// A drag that moves the page by `move`, cut to four fifths of what the band
    /// holds: it starts on a point whose 24 points round are paper, so the touch
    /// reaches the page and never a box or a handle, and both its ends lie 36
    /// points inside the band, so that square lies in it too.
    func dragPath(moving move: CGVector, in band: CGRect, _ view: View) throws -> (CGPoint, CGPoint)? {
        let inner = band.insetBy(dx: 36, dy: 36)
        let dx = max(-0.8 * inner.width, min(0.8 * inner.width, move.dx))
        let dy = max(-0.8 * inner.height, min(0.8 * inner.height, move.dy))
        let image = try shot()
        let pixels = try XCTUnwrap(CanvasPixelProbe.DevicePixels(image))
        let s = CGFloat(image.width) / window.frame.width
        let step = view == .editor ? Self.editorStep : Self.previewStep
        func clear(_ p: CGPoint) -> Bool {
            let xs = Int((p.x - 24) * s)...Int((p.x + 24) * s), ys = Int((p.y - 24) * s)...Int((p.y + 24) * s)
            guard xs.lowerBound >= 0, ys.lowerBound >= 0, xs.upperBound < pixels.width, ys.upperBound < pixels.height
            else { return false }
            return ys.allSatisfy { y in xs.allSatisfy { x in
                CanvasPixelProbe.mark(pixels.rgb(x, y), paper: Self.paper, step: step) == .paper } }
        }
        let ideal = CGPoint(x: inner.midX - dx / 2, y: inner.midY - dy / 2)
        var starts: [CGPoint] = []
        for x in stride(from: inner.minX, through: inner.maxX, by: 12) {
            for y in stride(from: inner.minY, through: inner.maxY, by: 12) {
                let from = CGPoint(x: x, y: y)
                if inner.contains(CGPoint(x: x + dx, y: y + dy)) { starts.append(from) }
            }
        }
        starts.sort { hypot($0.x - ideal.x, $0.y - ideal.y) < hypot($1.x - ideal.x, $1.y - ideal.y) }
        return starts.first(where: clear).map { ($0, CGPoint(x: $0.x + dx, y: $0.y + dy)) }
    }

    /// The selection bar's count, present while a box is selected.
    var selectionBar: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "selectionBarCount").firstMatch
    }

    /// A tap on the paper while a box is selected; after it no box is selected.
    func clearSelection() throws {
        let bar = selectionBar
        if !bar.exists { return }
        guard let spot = try dragPath(moving: .zero, in: visibleBand(.editor), .editor) else {
            throw failure("the editor shows no paper to tap while a box is selected")
        }
        point(spot.0).tap()
        sleep(1)
        if bar.exists { throw failure("a box stays selected after a tap on the paper") }
    }

    /// The part of the view no bar covers, in window points: the window's width
    /// (the page runs to both sides), and the view's height less 110 points at
    /// the top and 130 at the foot.
    func visibleBand(_ view: View) -> CGRect {
        let frame = readOutElement(view).frame.intersection(window.frame)
        return CGRect(x: window.frame.minX, y: frame.minY + 110, width: window.frame.width, height: frame.height - 240)
    }

    func point(_ p: CGPoint) -> XCUICoordinate {
        window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x, dy: p.y))
    }

    func tap(_ pagePoint: CGPoint, _ readOut: ReadOut) {
        point(readOut.window(pagePoint)).tap()
        sleep(1)
    }

    func shot() throws -> CGImage {
        try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage, "a screenshot was read")
    }

    // MARK: - Measuring

    /// Edges in points of the page as displayed, y up from its bottom-left.
    struct PageEdges: Equatable, CustomStringConvertible {
        var left: CGFloat, bottom: CGFloat, right: CGFloat, top: CGFloat
        var sides: [CGFloat] { [left, bottom, right, top] }
        var rect: CGRect { CGRect(x: left, y: bottom, width: right - left, height: top - bottom) }
        func agrees(with other: PageEdges, within: CGFloat) -> Bool {
            zip(sides, other.sides).allSatisfy { abs($0 - $1) <= within }
        }
        var description: String {
            String(format: "(left %.3f, bottom %.3f, right %.3f, top %.3f)", left, bottom, right, top)
        }
    }

    /// One rectangle's three scans in one view.
    struct Measured {
        let view: View
        let readOut: ReadOut
        let shot: CGImage
        /// Device pixels per window point.
        let screenScale: CGFloat
        let expected: CGRect
        let scans: [CanvasPixelProbe.Reading]
        let covered: [Bool]
        let fills: [PageEdges?]
        let lineOuter: [PageEdges?]
        let lineInner: [PageEdges?]
        /// Where the scans read, in the shot's device pixels: each scan's row and column, and the cut window.
        let scanRows: [Int], scanColumns: [Int], scanCut: CGRect
        /// Device pixels per point of page.
        var pixelsPerPoint: CGFloat { screenScale * readOut.scale }
        var absent: Bool { WitnessMeasure.fillAbsent(scans: scans, covered: covered) }
    }

    func measureEditor(_ rect: CGRect, scans: Scans, page: Page, shownHeight: CGFloat = 0) throws -> Measured {
        _ = try zoom(.editor, keeping: rect, shownHeight: shownHeight)
        return try measure(.editor, rect, scans: scans, page: page)
    }

    /// Selects the box with a tap and reads it by the outer scans alone, which
    /// keep clear of its handles. A scan whose inside is not covered reads nil.
    func measureSelected(_ rect: CGRect, page: Page) throws -> [PageEdges?] {
        tap(CGPoint(x: rect.midX, y: rect.midY), try zoom(.editor, keeping: rect))
        let held = try measureEditor(rect, scans: Self.handScans, page: page)
        if !selectionBar.exists { throw failure("the box is not selected when its outer scans are read") }
        return [0, 2].map { held.covered[$0] ? held.fills[$0] : nil }
    }

    /// A tap on the paper 10 points under `rect`, clear of any fill: nothing is selected after it.
    func deselect(below rect: CGRect) throws {
        let readOut = try zoom(.editor, keeping: rect.insetBy(dx: 0, dy: -14))
        tap(CGPoint(x: rect.midX, y: rect.minY - 10), readOut)
    }

    func measure(_ view: View, _ rect: CGRect, scans place: Scans, page: Page) throws -> Measured {
        if view == .preview { _ = try zoom(.preview, keeping: rect) }
        let readOut = try readOutNow(view)
        let image = try shot()
        let screenScale = CGFloat(image.width) / window.frame.width
        func pixels(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX * screenScale, y: r.minY * screenScale, width: r.width * screenScale, height: r.height * screenScale)
        }
        let expected = pixels(readOut.window(rect))
        let scanWindow = pixels(readOut.window(rect).insetBy(dx: -Self.windowMargin, dy: -Self.windowMargin))
        let classed = view == .editor
        let step = classed ? Self.editorStep : Self.previewStep
        let scans = WitnessMeasure.threeScans(of: image, window: scanWindow, expected: expected,
                                              rows: place.rows, columns: place.columns,
                                              classed: classed, paper: Self.paper, step: step)
        let inset = min(Self.insideInset * screenScale, min(expected.width, expected.height) / 4)
        let covered = zip(place.rows, place.columns).map { rowShare, columnShare in
            WitnessMeasure.insideCovered(in: image, expected: expected, inset: inset,
                                         row: Int((expected.minY + expected.height * rowShare).rounded(.down)),
                                         column: Int((expected.minX + expected.width * columnShare).rounded(.down)),
                                         paper: Self.paper, step: step)
        }
        func outer(_ e: CanvasPixelProbe.Edges?) -> PageEdges? {
            guard let e else { return nil }
            let topLeft = readOut.page(CGPoint(x: CGFloat(e.left) / screenScale, y: CGFloat(e.top) / screenScale))
            let bottomRight = readOut.page(CGPoint(x: CGFloat(e.right + 1) / screenScale,
                                                   y: CGFloat(e.bottom + 1) / screenScale))
            return PageEdges(left: topLeft.x, bottom: bottomRight.y, right: bottomRight.x, top: topLeft.y)
        }
        func inner(_ e: CanvasPixelProbe.Edges?) -> PageEdges? {
            guard let e else { return nil }
            let topLeft = readOut.page(CGPoint(x: CGFloat(e.left + 1) / screenScale, y: CGFloat(e.top + 1) / screenScale))
            let bottomRight = readOut.page(CGPoint(x: CGFloat(e.right) / screenScale, y: CGFloat(e.bottom) / screenScale))
            return PageEdges(left: topLeft.x, bottom: bottomRight.y, right: bottomRight.x, top: topLeft.y)
        }
        return Measured(view: view, readOut: readOut, shot: image, screenScale: screenScale, expected: expected,
                        scans: scans, covered: covered, fills: scans.map { outer($0.fill) },
                        lineOuter: scans.map { outer($0.lineOuter) }, lineInner: scans.map { inner($0.lineInner) },
                        scanRows: place.rows.map { Int((expected.minY + expected.height * $0).rounded(.down)) },
                        scanColumns: place.columns.map { Int((expected.minX + expected.width * $0).rounded(.down)) },
                        scanCut: scanWindow.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height)))
    }

    // MARK: - Comparing

    /// Two device pixels in each view, at the scale read, in points of page.
    static func tolerance(_ a: Measured, _ b: Measured) -> CGFloat {
        tolerancePixels / a.pixelsPerPoint + tolerancePixels / b.pixelsPerPoint
    }

    /// A preview reading, from the page's left and bottom, at the content's place.
    static func corrected(_ e: PageEdges, page: Page, quality: Int) -> PageEdges {
        let picture = page.pictures[quality]!.split(separator: "x").compactMap { Int($0) }
        func across(_ v: CGFloat) -> CGFloat { WitnessMeasure.corrected(v, side: page.size.width, picture: picture[0], quality: quality) }
        func up(_ v: CGFloat) -> CGFloat { WitnessMeasure.corrected(v, side: page.size.height, picture: picture[1], quality: quality) }
        return PageEdges(left: across(e.left), bottom: up(e.bottom), right: across(e.right), top: up(e.top))
    }

    /// Each scan of a box, between the views. Where the run withdrew the box's default band it
    /// paints what the editor shows, and the file's fill agrees with the editor's side by side.
    /// For every box, the one reported paint that holds the box's middle is its own: the editor's
    /// drawn fill lies inside it (painted at least as drawn), and the file's fill ends where the
    /// reported paints meet the scan, cut to the scan window, all within the tolerance. Both read
    /// the run's own report, as the ink check does; `holdsTheWord` keeps the word under the fill.
    func compare(_ editor: Measured, _ preview: Measured, seeded: Bool, page: Page, quality: Int) throws {
        switch (editor.absent, preview.absent) {
        case (true, true): throw failure("\(WitnessMeasure.Failure.boxNotFound): \(editor.expected)")
        case (true, false): throw failure("\(WitnessMeasure.Failure.fillAbsent("editor")): lines \(editor.lineOuter)")
        case (false, true): throw failure("\(WitnessMeasure.Failure.fillAbsent("preview"))")
        default: break
        }
        for m in [editor, preview] where !WitnessMeasure.agree(m.scans, within: 1) {
            throw failure("\(WitnessMeasure.Failure.scansDisagree(m.view.rawValue)): \(m.fills)")
        }
        let tolerance = Self.tolerance(editor, preview)
        let outward: [CGFloat] = [-1, -1, 1, 1], names = ["left", "bottom", "right", "top"]
        guard let paints = preview.readOut.paintedPoints else {
            throw failure("the file's read-out carries no paint from the run, or its page holds no one picture")
        }
        let middle = CGPoint(x: expectedEdges(preview).rect.midX, y: expectedEdges(preview).rect.midY)
        let own = paints.filter { $0.points.contains(middle) }
        guard own.count == 1, let reported = own.first else {
            throw failure("\(own.count) of the run's reported paints hold the box's middle \(middle)")
        }
        let r = reported.points, s = preview.screenScale, tolerancePixels = tolerance * preview.pixelsPerPoint
        let held = Self.corrected(PageEdges(left: r.minX, bottom: r.minY, right: r.maxX, top: r.maxY), page: page, quality: quality)
        let inShot = paints.map { p -> CGRect in
            let w = preview.readOut.window(p.points)
            return CGRect(x: w.minX * s, y: w.minY * s, width: w.width * s, height: w.height * s)
        }
        if reported.paint.band != .kept { exactAgreements += 1 }
        for i in 0..<3 {
            let shown = editor.fills[i]!, file = Self.corrected(preview.fills[i]!, page: page, quality: quality)
            for side in 0..<4 where reported.paint.band != .kept {
                let agrees = seeded
                    ? abs(file.sides[side] - shown.sides[side]) <= tolerance
                    : WitnessMeasure.sideAgrees(editorFill: shown.sides[side], editorLineOuter: editor.lineOuter[i]?.sides[side],
                                                preview: file.sides[side], outward: outward[side], tolerance: tolerance)
                XCTAssertTrue(agrees, "scan \(i + 1), side \(names[side]): editor \(shown), "
                                + "file \(file), line \(String(describing: editor.lineOuter[i])), tolerance \(tolerance)")
            }
            for side in 0..<4 {
                XCTAssertTrue(outward[side] * shown.sides[side] <= outward[side] * held.sides[side] + tolerance,
                              "painted at least as drawn: scan \(i + 1), side \(names[side]): the editor's fill \(shown) "
                                + "is not inside box \(reported.paint.box)'s reported paint \(held), tolerance \(tolerance)")
            }
            let fill = preview.scans[i].fill!
            let across = WitnessMeasure.paintEnds(inShot, at: preview.scanRows[i], row: true, window: preview.scanCut)
            let down = WitnessMeasure.paintEnds(inShot, at: preview.scanColumns[i], row: false, window: preview.scanCut)
            let read = [fill.left, fill.bottom + 1, fill.right + 1, fill.top].map { CGFloat($0) }
            let want = [across?.start, down?.end, across?.end, down?.start]
            for side in 0..<4 {
                XCTAssertTrue(want[side].map { abs(read[side] - $0) <= tolerancePixels } ?? false,
                              "the file's fill is the reported paint: scan \(i + 1), side \(names[side]): read at \(read[side]) px, "
                                + "the paint cut to the scan window ends at \(String(describing: want[side])) px, "
                                + "tolerance \(tolerancePixels) px")
            }
            if seeded {
                guard let outerEnds = editor.lineOuter[i], let innerEnds = editor.lineInner[i] else {
                    throw failure("\(WitnessMeasure.Failure.lineOffTheBox): scan \(i + 1) found no line")
                }
                let box = expectedEdges(editor)
                for side in 0..<4 {
                    let lo = min(outerEnds.sides[side], innerEnds.sides[side]) - tolerance
                    let hi = max(outerEnds.sides[side], innerEnds.sides[side]) + tolerance
                    XCTAssertTrue((lo...hi).contains(box.sides[side]),
                                  "\(WitnessMeasure.Failure.lineOffTheBox): scan \(i + 1), the box's edge \(box.sides[side]) "
                                    + "is not between the line's ends \(outerEnds.sides[side]) and \(innerEnds.sides[side])")
                }
            }
        }
    }

    /// The expected rectangle of a measurement, back in points of page.
    func expectedEdges(_ m: Measured) -> PageEdges {
        let topLeft = m.readOut.page(CGPoint(x: m.expected.minX / m.screenScale, y: m.expected.minY / m.screenScale))
        let bottomRight = m.readOut.page(CGPoint(x: m.expected.maxX / m.screenScale, y: m.expected.maxY / m.screenScale))
        return PageEdges(left: topLeft.x, bottom: bottomRight.y, right: bottomRight.x, top: topLeft.y)
    }

    /// Rule 10's first half: the measured fill holds the word in both views,
    /// and in the file every pixel along the word's middle row is covered.
    func holdsTheWord(_ word: CGRect, _ editor: Measured, _ preview: Measured) throws {
        for m in [editor, preview] {
            guard let fill = m.fills[1] else { continue }
            XCTAssertTrue(fill.rect.insetBy(dx: -0.01, dy: -0.01).contains(word),
                          "the \(m.view)'s fill \(fill) does not hold the word \(word)")
        }
        let row = preview.readOut.window(CGRect(x: word.minX, y: word.midY, width: word.width, height: 0))
        let s = preview.screenScale
        XCTAssertTrue(WitnessMeasure.covered(in: preview.shot, row: Int(row.minY * s), from: Int((row.minX * s).rounded(.up)),
                                             to: Int((row.maxX * s).rounded(.down)) - 1, paper: Self.paper, step: Self.previewStep),
                      "the file shows paper between the word's letters")
    }

    /// Rule 13: the file's page was painted at the case's quality, and its page
    /// is the source page's displayed size.
    func requirePaintedAt(_ quality: Int, page: Page, preview: ReadOut, editor: ReadOut) throws {
        let expected = page.pictures[quality] ?? "?"
        guard preview.picture == expected else {
            throw failure("\(WitnessMeasure.Failure.paintedAtAnotherQuality(expected: expected, read: preview.picture))")
        }
        XCTAssertTrue(abs(preview.size.width - editor.size.width) <= 0.01 && abs(preview.size.height - editor.size.height) <= 0.01,
                      "the file's page is \(preview.size), the source's \(editor.size)")
    }

    /// Rule 5: the read-out's corner and size are where the page's own white is.
    func requireReadOutOnThePage(_ readOut: ReadOut, _ image: CGImage, _ view: View) throws {
        let screenScale = CGFloat(image.width) / window.frame.width
        let shown = CGSize(width: readOut.size.width * readOut.scale, height: readOut.size.height * readOut.scale)
        guard WitnessMeasure.readOutOnThePage(image, origin: readOut.origin, shown: shown, screenScale: screenScale) else {
            throw failure("\(WitnessMeasure.Failure.readOutOffThePage): the \(view)'s read-out says \(readOut.origin), \(shown)")
        }
    }

    /// Rule 10's second half, at fit in the file: every pixel of the page that is
    /// not paper lies in the paint the run reports for one of the page's boxes, or
    /// in a line of text no measured fill covers, each grown by two device pixels.
    /// "What is drawn is painted" reads as painted at least as drawn: the run
    /// paints what the editor shows and, where it keeps a box's default band, more.
    /// The allowance is the run's own report (`painted=`), so a pixel outside every
    /// box's reported paint is red; that report is the engine's, not this test's.
    /// It prints, for each box, the pixels of its paint outside every measured fill. Then
    /// each reported paint is read along its whole length: none of it may show paper.
    func requireInkInPlace(_ image: CGImage, _ readOut: ReadOut, fills: [CGRect], page: Page,
                                   printLargestStep: Bool) throws {
        let s = CGFloat(image.width) / window.frame.width
        func pixels(_ r: CGRect) -> CGRect { CGRect(x: r.minX * s, y: r.minY * s, width: r.width * s, height: r.height * s) }
        let pageRect = pixels(readOut.window(CGRect(origin: .zero, size: page.size))).insetBy(dx: 2, dy: 2)
        guard let painted = readOut.painted else {
            throw failure("the file's read-out carries no paint from the run (no painted= field)")
        }
        var paint: [CGRect] = []
        for box in painted {
            guard let points = readOut.pagePoints(box.pixels) else {
                throw failure("the file's page holds no one picture (\(readOut.picture)): its paint cannot be placed")
            }
            paint.append(pixels(readOut.window(points)).insetBy(dx: -2, dy: -2))
        }
        let open = page.lines.filter { line in !fills.contains { $0.intersects(line) } }
        let allowed = paint + open.map { pixels(readOut.window($0)).insetBy(dx: -2, dy: -2) }
        if printLargestStep { printLargestStepOutside(image, pageRect, allowed) }
        printPaintOutsideTheFills(image, pageRect, painted, paint, shown: fills.map { pixels(readOut.window($0)).insetBy(dx: -2, dy: -2) })
        if let at = WitnessMeasure.inkOutOfPlace(in: image, page: pageRect, allowed: allowed,
                                                 paper: Self.paper, step: Self.previewStep) {
            throw failure("\(WitnessMeasure.Failure.inkOutOfPlace(at)): the file's page shows a mark outside its fills and lines")
        }
        if let gap = WitnessMeasure.paperAlongPaint(in: image, paint: paint.map { $0.insetBy(dx: 2, dy: 2) }, within: pageRect,
                                                    inset: 2, paper: Self.paper, step: Self.previewStep) {
            throw failure("box \(painted[gap.index].box)'s reported paint \(painted[gap.index].pixels) shows paper at \(gap.at)")
        }
    }

    // MARK: - Check 11 on a turned page

    /// Check 11's twin on a turned page. A found box's tag stands beside the side
    /// the page's top turned to, from one corner: the top on a quarter turn, the
    /// bottom on three quarters. Down the column 8 screen points out from the box's
    /// line on that side, through the tag's middle, the tag's ink (20, 34, 43) ends
    /// a tenth of the box's height or more short of the first row, counted from that
    /// corner, as the unturned tag ends before 40 % of the width with the first
    /// column at 50 %. It prints how far the tag reached.
    func tagClearOfTheRows(_ m: Measured, scans: Scans, turn: Int) {
        let e = m.expected, s = m.screenScale
        let side = turn == 90 ? m.scans[0].lineOuter?.right : m.scans[0].lineOuter?.left
        if let pixels = CanvasPixelProbe.DevicePixels(m.shot), let side {
            let x = turn == 90 ? side + Int((8 * s).rounded()) : side - Int((8 * s).rounded())
            let ys = max(0, Int(e.minY - 20 * s))...min(pixels.height - 1, Int(e.maxY + 20 * s))
            let ink = (0..<pixels.width).contains(x)
                ? ys.filter { let p = pixels.rgb(x, $0); return max(p.r, p.g, p.b) < 90 } : []
            if let first = ink.first, let last = ink.last {
                let reach = turn == 90 ? (CGFloat(last + 1) - e.minY) / e.height : (e.maxY - CGFloat(first)) / e.height
                let firstRow = turn == 90 ? scans.rows[0] : 1 - scans.rows[0]
                print("WITNESS check 11 on a page turned \(turn): the tag reaches \(String(format: "%.2f", reach)) "
                      + "of the box's height from its corner; the first row stands at \(firstRow)")
                XCTAssertLessThanOrEqual(reach, firstRow - 0.1, "check 11 on a page turned \(turn): the tag reaches "
                                         + "\(reach) of the box's height, within a tenth of the first row at \(firstRow)")
            } else {
                XCTFail("check 11 on a page turned \(turn): no tag ink beside the box at x \(x)")
            }
        } else {
            XCTFail("check 11 on a page turned \(turn): the first scan holds no line")
        }
    }

    // MARK: - The pair and the wrap

    /// On each of the three rows through the pair, whether the middle of the
    /// space between the two words is fill.
    func pointsInTheGap(_ m: Measured) throws -> [Bool] {
        let gapX = (Self.quillons[0].maxX + Self.quillons[1].minX) / 2
        let rows: [CGFloat] = [0.25, 0.5, 0.75]
        let pixels = try XCTUnwrap(CanvasPixelProbe.DevicePixels(m.shot))
        let step = m.view == .editor ? Self.editorStep : Self.previewStep
        return rows.map { share in
            let y = Self.quillons[0].minY + Self.quillons[0].height * share
            let w = m.readOut.window(CGPoint(x: gapX, y: y))
            return CanvasPixelProbe.mark(pixels.rgb(Int(w.x * m.screenScale), Int(w.y * m.screenScale)),
                                         paper: Self.paper, step: step) != .paper
        }
    }

    /// The point on the wrap's first word's middle column and its second's
    /// middle row: it lies in neither box.
    static let wrapCorner = CGPoint(x: brindle.midX, y: oakhurst.midY)

    /// Whether the page point is not paper in `view`, read where it is in sight.
    func notPaper(at p: CGPoint, _ view: View) throws -> Bool {
        let readOut = try zoom(view, keeping: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10))
        let image = try shot()
        let pixels = try XCTUnwrap(CanvasPixelProbe.DevicePixels(image))
        let s = CGFloat(image.width) / window.frame.width
        let w = readOut.window(p)
        return CanvasPixelProbe.mark(pixels.rgb(Int(w.x * s), Int(w.y * s)), paper: Self.paper,
                                     step: view == .editor ? Self.editorStep : Self.previewStep) != .paper
    }

    // MARK: - What the first screenshots show (printed for the builder)

    func printClasses(_ m: Measured) {
        guard let pixels = CanvasPixelProbe.DevicePixels(m.shot) else { return }
        let row = Int(m.expected.midY)
        var runs: [(CanvasPixelProbe.Mark, Int, (Int, Int, Int))] = []
        for x in max(0, Int(m.expected.minX) - 30)..<min(pixels.width, Int(m.expected.minX) + 40) {
            let p = pixels.rgb(x, row)
            let mark = CanvasPixelProbe.mark(p, paper: Self.paper, step: Self.editorStep)
            if let last = runs.last, last.0 == mark { runs[runs.count - 1].1 += 1 } else { runs.append((mark, 1, (p.r, p.g, p.b))) }
        }
        print("WITNESS classes along the editor's middle row from outside in: "
              + runs.map { "\($0.0) x\($0.1) first \($0.2)" }.joined(separator: ", "))
    }

    func printLargestStepOutside(_ image: CGImage, _ page: CGRect, _ allowed: [CGRect]) {
        guard let pixels = CanvasPixelProbe.DevicePixels(image) else { return }
        var largest = 0
        for y in Int(page.minY)..<Int(page.maxY) {
            for x in Int(page.minX)..<Int(page.maxX)
            where !allowed.contains(where: { $0.contains(CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)) }) {
                let p = pixels.rgb(x, y)
                largest = max(largest, abs(Self.paper.r - p.r), abs(Self.paper.g - p.g), abs(Self.paper.b - p.b))
            }
        }
        print("WITNESS the largest step from paper on the file's page outside every fill and line: \(largest) of 255")
    }

    /// For each box the run reports, how many pixels of the file that are not paper lie
    /// in its paint and outside every measured fill (the band it kept past what the editor
    /// shows), and the first of them.
    func printPaintOutsideTheFills(_ image: CGImage, _ page: CGRect, _ painted: [ReadOut.Paint], _ paint: [CGRect],
                                   shown: [CGRect]) {
        guard let pixels = CanvasPixelProbe.DevicePixels(image) else { return }
        for (box, rect) in zip(painted, paint) {
            let area = rect.intersection(page).integral
            var count = 0
            var first: CGPoint?
            if !area.isNull {
                for y in Int(area.minY)..<Int(area.maxY) {
                    for x in Int(area.minX)..<Int(area.maxX)
                    where CanvasPixelProbe.mark(pixels.rgb(x, y), paper: Self.paper, step: Self.previewStep) != .paper {
                        let centre = CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)
                        if shown.contains(where: { $0.contains(centre) }) { continue }
                        count += 1
                        if first == nil { first = CGPoint(x: x, y: y) }
                    }
                }
            }
            print("WITNESS box \(box.box) (band \(box.band.rawValue)): \(count) pixels of the file outside "
                  + "every measured fill lie in its reported paint \(box.pixels)"
                  + (first.map { ", first at (\(Int($0.x)), \(Int($0.y)))" } ?? ""))
        }
    }

    func failure(_ text: String) -> Error {
        XCTFail(text)
        return NSError(domain: "CanvasSeenIsStoredUITests", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
    }
}
