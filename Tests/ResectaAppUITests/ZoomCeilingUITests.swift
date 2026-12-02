import XCTest

/// The canvas's pinch ceiling on screen. Pinched in on a page until its scale
/// stops rising (at most six pinches), the editor holds at 8 x the page's fit,
/// within 1 %; PDFKit returns the ceiling as the app set it, within the fit
/// floor's own tolerance (a value it changed would re-run the floor's pass on
/// every layout); and the sample's page still draws its text there.
///
/// Its second purpose is a reading, not a check: the app's memory footprint at
/// fit, at the ceiling, and its peak, printed as WITNESS lines. The Legal page
/// is the largest page among the fixtures, and it carries one hand box over
/// nearly all of it, so the overlay has a box to draw at the ceiling.
///
/// The scale, the fit, the ceiling and the memory come from the canvas's
/// read-out (`--canvasReadOut`, `FitFlooredPDFView+ReadOut.swift`).
///
/// nonisolated: an XCUITest drives a separate process and touches no
/// @MainActor state.
nonisolated final class ZoomCeilingUITests: XCTestCase {

    /// The ceiling as a multiple of the fit (`CanvasZoom.ceilingMultiple`).
    static let ceilingMultiple: CGFloat = 8
    /// How near the scale the pinches stop at must be to the ceiling.
    static let ceilingWithin: CGFloat = 0.01
    /// How near the ceiling PDFKit returns must be to the one the app set:
    /// the fit floor's tolerance (`FitFlooredPDFView.floorTolerance`).
    static let readBackWithin: CGFloat = 0.001
    static let maxPinches = 6
    /// How many times the page is dragged a screen on while no text ink shows.
    static let inkDrags = 8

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

    func testTheSamplesPageStopsAtEightTimesFitAndStillDraws() throws {
        launchEditor([])
        let ceiling = try pinchToTheCeiling(fixture: "the sample")
        XCTAssertTrue(try textInkShows(), String(format:
            "at %.3f x fit no text ink shows on the sample's page in the canvas, after %d drags",
            ceiling.scale / ceiling.fit, Self.inkDrags))
    }

    func testTheLegalPageWithABoxOverItStopsAtEightTimesFit() throws {
        launchEditor(["--legalDoc", "--seedHandBoxAt=0.05,0.05,0.9,0.9,0"])
        _ = try pinchToTheCeiling(fixture: "the Legal page with a box over it")
    }
}

// MARK: - Helpers

private extension ZoomCeilingUITests {
    nonisolated struct ReadOut {
        let page: Int
        let scale: CGFloat
        let fit: CGFloat
        let max: CGFloat
        let footprint: Int64
        let peak: Int64

        init?(_ value: String) {
            var fields: [String: String] = [:]
            for field in value.components(separatedBy: "; ") {
                guard let equals = field.firstIndex(of: "=") else { continue }
                fields[String(field[..<equals])] = String(field[field.index(after: equals)...])
            }
            guard let page = fields["page"].flatMap({ Int($0) }),
                  let scale = fields["scale"].flatMap({ Double($0) }),
                  let fit = fields["fit"].flatMap({ Double($0) }),
                  let max = fields["max"].flatMap({ Double($0) }),
                  let footprint = fields["footprint"].flatMap({ Int64($0) }),
                  let peak = fields["peak"].flatMap({ Int64($0) }) else { return nil }
            self.page = page
            self.scale = CGFloat(scale)
            self.fit = CGFloat(fit)
            self.max = CGFloat(max)
            self.footprint = footprint
            self.peak = peak
        }

        var times: CGFloat { scale / fit }
    }

    nonisolated var window: XCUIElement { app.windows.firstMatch }

    /// The 1-page sample unless `fixture` names another, in the editor, with
    /// the canvas's read-out on.
    nonisolated func launchEditor(_ fixture: [String]) {
        app.launchArguments = ["--uitesting", "--loadTestDocument"] + fixture + ["--canvasReadOut"]
        app.launch()
        XCTAssertTrue(app.buttons["drawTool"].waitForExistence(timeout: 60), "the editor never appeared")
        let toast = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Text layer detected'")).firstMatch
        if toast.waitForExistence(timeout: 4) { _ = toast.waitForNonExistence(timeout: 20) }
        sleep(1)
    }

    nonisolated func readOut() throws -> ReadOut {
        let e = app.descendants(matching: .any).matching(NSPredicate(format: "value BEGINSWITH %@", "page=")).firstMatch
        XCTAssertTrue(e.waitForExistence(timeout: 10), "the canvas's read-out is not in the window")
        let value = try XCTUnwrap(e.value as? String, "the read-out has no value")
        return try XCTUnwrap(ReadOut(value), "the read-out lacks page, scale, fit, max, footprint or peak: \(value)")
    }

    /// Pinches until the scale stops rising, then holds the ceiling and its
    /// read-back, and prints the memory reading.
    nonisolated func pinchToTheCeiling(fixture: String) throws -> ReadOut {
        let atFit = try readOut()
        XCTAssertEqual(atFit.page, 0, "\(fixture) opened on page \(atFit.page + 1), not page 1")
        var now = atFit
        var reached: [String] = []
        var stopped = false
        for _ in 0..<Self.maxPinches {
            let before = now.scale
            CanvasPinch.once(in: app)
            now = try readOut()
            reached.append(String(format: "%.3f", now.times))
            if now.scale <= before * (1 + Self.readBackWithin) {
                stopped = true
                break
            }
        }
        let megabytes = { (bytes: Int64) in String(format: "%.1f MB", Double(bytes) / 1_048_576) }
        print("WITNESS zoom ceiling on \(fixture): the pinches reached \(reached) x fit; fit \(now.fit), "
              + "scale \(now.scale), max \(now.max); footprint at fit \(megabytes(atFit.footprint)) "
              + "(peak by then \(megabytes(atFit.peak))), at the ceiling \(megabytes(now.footprint)) "
              + "(peak by then \(megabytes(now.peak)))")
        keepScreenshot("ceiling-\(fixture)")
        XCTAssertTrue(stopped, String(format: "on %@ the scale still rose at the last of %d pinches: %.3f x fit",
                                      fixture, Self.maxPinches, now.times))
        XCTAssertEqual(now.page, 0, "\(fixture): the pinches moved the canvas to page \(now.page + 1)")
        XCTAssertLessThanOrEqual(abs(now.times - Self.ceilingMultiple), Self.ceilingMultiple * Self.ceilingWithin,
                                 String(format: "on %@ the scale stopped at %.3f x fit after %d pinches, not %.0f x within 1 %%",
                                        fixture, now.times, reached.count, Self.ceilingMultiple))
        let set = Self.ceilingMultiple * now.fit
        XCTAssertLessThanOrEqual(abs(now.max - set), set * Self.readBackWithin, String(format:
            "on %@ PDFKit returns the ceiling as %.5f, not the %.5f the app set (%.0f x fit %.5f)",
            fixture, now.max, set, Self.ceilingMultiple, now.fit))
        return now
    }

    /// Whether dark grey ink shows in the middle of the canvas, dragging the
    /// page when it does not. The sample's one line of text stands near its
    /// top, from 72 points in (`Sample Document Page 1`, 24 points), and the
    /// pinches zoom in on the page's middle; each drag brings the page's top
    /// and left down and in, over half a canvas's height and a third of its
    /// width at a time, clear of the bars, so the line comes into the middle.
    nonisolated func textInkShows() throws -> Bool {
        let canvas = CanvasPinch.canvas(in: app).frame.intersection(window.frame)
        let middle = canvas.insetBy(dx: canvas.width * 0.1, dy: canvas.height * 0.25)
        let start = window.coordinate(withNormalizedOffset: .zero)
        let from = CGVector(dx: canvas.minX + canvas.width * 0.3, dy: canvas.minY + canvas.height * 0.22)
        let to = CGVector(dx: canvas.minX + canvas.width * 0.65, dy: canvas.maxY - canvas.height * 0.15)
        for step in 0...Self.inkDrags {
            if try inkIn(middle) {
                keepScreenshot("ceiling-text-ink")
                return true
            }
            guard step < Self.inkDrags else { break }
            start.withOffset(from).press(forDuration: 0.1, thenDragTo: start.withOffset(to))
            sleep(2)
        }
        keepScreenshot("ceiling-no-text-ink")
        return false
    }

    /// Dark grey device pixels (text, not a box's teal line) in `rect`:
    /// at least 20, each with no channel above 90 and its channels within 24.
    nonisolated func inkIn(_ rect: CGRect) throws -> Bool {
        let raw = XCUIScreen.main.screenshot()
        let image = try XCTUnwrap(raw.image.cgImage, "the screenshot has no bitmap")
        let pixels = try XCTUnwrap(CanvasPixelProbe.DevicePixels(image), "the screenshot's pixels are unreadable")
        let scale = CGFloat(pixels.width) / window.frame.width
        var ink = 0
        for y in stride(from: Int(rect.minY * scale), to: Int(rect.maxY * scale), by: 2) {
            for x in stride(from: Int(rect.minX * scale), to: Int(rect.maxX * scale), by: 2) {
                let p = pixels.rgb(x, y)
                let high = max(p.r, p.g, p.b), low = min(p.r, p.g, p.b)
                if high <= 90 && high - low <= 24 { ink += 1 }
                if ink >= 20 { return true }
            }
        }
        return false
    }

    nonisolated func keepScreenshot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
