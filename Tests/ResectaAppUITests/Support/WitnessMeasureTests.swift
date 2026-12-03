import XCTest

/// `WitnessMeasure` on synthetic bitmaps and plain numbers: the three scans,
/// why the window is cut, the inside check, the comparison where the line
/// hides an edge, the page's ink, the correction for a page whose size in
/// pixels is not whole, the read-out's check against the page's white, and
/// where the file's fill ends when the run's paint is all a scan meets, and
/// the paper along a reported paint's length, and the line margin.
///
/// nonisolated: plain functions of bitmaps and numbers; it touches no @MainActor state.
nonisolated final class WitnessMeasureTests: XCTestCase {
    typealias Measure = WitnessMeasure
    let paper = SyntheticBitmap.paper

    func box(_ x: ClosedRange<Int>, _ y: ClosedRange<Int>) -> (Int, Int) -> SyntheticBitmap.RGB {
        { px, py in x.contains(px) && y.contains(py) ? SyntheticBitmap.black : SyntheticBitmap.paper }
    }

    func testThreeScansOfACleanRectangleAgree() {
        let shot = SyntheticBitmap.make(width: 100, height: 80, box(30...69, 20...59))
        let expected = CGRect(x: 30, y: 20, width: 40, height: 40)
        let scans = Measure.threeScans(of: shot, window: expected.insetBy(dx: -10, dy: -10), expected: expected,
                                       columns: [0.25, 0.5, 0.75], classed: false, paper: paper, step: 64)
        XCTAssertEqual(scans.count, 3)
        XCTAssertTrue(Measure.agree(scans, within: 1))
        XCTAssertEqual(scans[1].fill, CanvasPixelProbe.Edges(left: 30, right: 69, top: 20, bottom: 59))
    }

    func testThreeScansOfAnLShapedFillDisagree() {
        let shot = SyntheticBitmap.make(width: 100, height: 80) { x, y in
            let inBox = (30...69).contains(x) && (20...59).contains(y)
            let cut = x >= 50 && y < 40
            return inBox && !cut ? SyntheticBitmap.black : SyntheticBitmap.paper
        }
        let expected = CGRect(x: 30, y: 20, width: 40, height: 40)
        let scans = Measure.threeScans(of: shot, window: expected.insetBy(dx: -10, dy: -10), expected: expected,
                                       columns: [0.25, 0.5, 0.75], classed: false, paper: paper, step: 64)
        XCTAssertFalse(Measure.agree(scans, within: 1), "one row and one column cannot tell a rectangle from an L")
    }

    func testRowsPastAMarkBesideTheBoxReadTheBoxsOwnEdges() {
        // A mark against the box's right side on its upper rows, as a turned page's tag stands.
        let shot = SyntheticBitmap.make(width: 100, height: 80) { x, y in
            let inBox = (30...69).contains(x) && (20...59).contains(y)
            let tag = (70...79).contains(x) && (20...44).contains(y)
            return inBox || tag ? SyntheticBitmap.black : SyntheticBitmap.paper
        }
        let expected = CGRect(x: 30, y: 20, width: 40, height: 40)
        let window = expected.insetBy(dx: -15, dy: -10)
        let through = Measure.threeScans(of: shot, window: window, expected: expected,
                                         columns: [0.25, 0.5, 0.75], classed: false, paper: paper, step: 64)
        XCTAssertFalse(Measure.agree(through, within: 1), "rows through the mark read it as the box's right edge")
        let past = Measure.threeScans(of: shot, window: window, expected: expected, rows: [0.7, 0.8, 0.9],
                                      columns: [0.25, 0.5, 0.75], classed: false, paper: paper, step: 64)
        XCTAssertTrue(Measure.agree(past, within: 1))
        XCTAssertEqual(past[0].fill, CanvasPixelProbe.Edges(left: 30, right: 69, top: 20, bottom: 59))
    }

    func testAWindowThatHoldsASecondMarkReadsTheOuterOne() {
        let shot = SyntheticBitmap.make(width: 100, height: 80) { x, y in
            ((30...59).contains(x) || (80...85).contains(x)) && (20...49).contains(y)
                ? SyntheticBitmap.black : SyntheticBitmap.paper
        }
        let expected = CGRect(x: 30, y: 20, width: 30, height: 30)
        let cut = Measure.threeScans(of: shot, window: expected.insetBy(dx: -10, dy: -10), expected: expected,
                                     columns: [0.25, 0.5, 0.75], classed: false, paper: paper, step: 64)
        XCTAssertEqual(cut[1].fill?.right, 59, "the cut window holds the box alone")
        let whole = Measure.threeScans(of: shot, window: CGRect(x: 0, y: 0, width: 100, height: 80),
                                       expected: expected, columns: [0.25, 0.5, 0.75], classed: false,
                                       paper: paper, step: 64)
        XCTAssertEqual(whole[1].fill?.right, 85, "an uncut window reads the second mark's edge: why it is cut")
    }

    func testCoveredIsFalseOverLettersWithPaperBetweenThem() {
        let letters = SyntheticBitmap.make(width: 60, height: 10) { x, _ in
            x % 6 < 3 ? SyntheticBitmap.black : SyntheticBitmap.paper
        }
        XCTAssertFalse(Measure.covered(in: letters, row: 5, from: 0, to: 59, paper: paper, step: 64))
        let solid = SyntheticBitmap.make(width: 60, height: 10, box(0...59, 0...9))
        XCTAssertTrue(Measure.covered(in: solid, row: 5, from: 0, to: 59, paper: paper, step: 64))
    }

    func testInsideCoveredIsFalseOverAnOutlineAndOverAWordWithNoVeil() {
        let expected = CGRect(x: 10, y: 7, width: 20, height: 16)
        let outline = SyntheticBitmap.make(width: 40, height: 30) { x, y in
            SyntheticBitmap.onRing(x, y) ? SyntheticBitmap.teal : SyntheticBitmap.paper
        }
        XCTAssertFalse(Measure.insideCovered(in: outline, expected: expected, inset: 4, row: 15, column: 20,
                                             paper: paper, step: 20), "an outline with paper within")
        let word = SyntheticBitmap.make(width: 40, height: 30) { x, y in
            (10...29).contains(x) && (7...22).contains(y) && x % 4 < 2 ? SyntheticBitmap.black : SyntheticBitmap.paper
        }
        XCTAssertFalse(Measure.insideCovered(in: word, expected: expected, inset: 4, row: 15, column: 20,
                                             paper: paper, step: 20), "a word with no veil shows paper between letters")
        let veiled = SyntheticBitmap.make(width: 40, height: 30) { x, y in
            guard (10...29).contains(x) && (7...22).contains(y) else { return SyntheticBitmap.paper }
            return x % 4 < 2 ? SyntheticBitmap.black : SyntheticBitmap.veil
        }
        XCTAssertTrue(Measure.insideCovered(in: veiled, expected: expected, inset: 4, row: 15, column: 20,
                                            paper: paper, step: 20), "the veil covers between the letters")
    }

    func testAScanWithEdgesButAnUncoveredInsideIsAbsent() {
        let read = CanvasPixelProbe.Reading(fill: .init(left: 10, right: 29, top: 7, bottom: 22), lineOuter: nil, lineInner: nil)
        let none = CanvasPixelProbe.Reading(fill: nil, lineOuter: nil, lineInner: nil)
        XCTAssertFalse(Measure.fillAbsent(scans: [read, read, read], covered: [true, true, true]))
        XCTAssertTrue(Measure.fillAbsent(scans: [read, read, read], covered: [true, false, true]),
                      "edges round an inside that shows paper are an outline, not a fill")
        XCTAssertTrue(Measure.fillAbsent(scans: [read, none, read], covered: [true, true, true]), "a scan with no fill")
        XCTAssertTrue(Measure.fillAbsent(scans: [], covered: []), "no scans")
    }

    func testWhereTheLineHidesAnEdgeTheComparisonTakesTheLinesBand() {
        // Right side (outward +1): the line's outer end at 100.8 lies past the fill read at 100.
        XCTAssertTrue(Measure.sideAgrees(editorFill: 100, editorLineOuter: 100.8, preview: 100.6,
                                         outward: 1, tolerance: 0.52))
        XCTAssertFalse(Measure.sideAgrees(editorFill: 100, editorLineOuter: 100.8, preview: 101.5,
                                          outward: 1, tolerance: 0.52))
        XCTAssertFalse(Measure.sideAgrees(editorFill: 100, editorLineOuter: 100.8, preview: 99.4,
                                          outward: 1, tolerance: 0.52))
        // The fill met first: no band, the tolerance alone.
        XCTAssertFalse(Measure.sideAgrees(editorFill: 100, editorLineOuter: nil, preview: 100.6,
                                          outward: 1, tolerance: 0.52))
        XCTAssertFalse(Measure.sideAgrees(editorFill: 100, editorLineOuter: 99.5, preview: 100.6,
                                          outward: 1, tolerance: 0.52))
        XCTAssertTrue(Measure.sideAgrees(editorFill: 100, editorLineOuter: nil, preview: 100.4,
                                         outward: 1, tolerance: 0.52))
        // Left side (outward -1).
        XCTAssertTrue(Measure.sideAgrees(editorFill: 50, editorLineOuter: 49.2, preview: 49.4,
                                         outward: -1, tolerance: 0.52))
        XCTAssertFalse(Measure.sideAgrees(editorFill: 50, editorLineOuter: 49.2, preview: 48.5,
                                          outward: -1, tolerance: 0.52))
    }

    func testInkOutOfPlacePassesInkInItsPlacesAndPointsToALineMovedByThreePoints() {
        // At 3 device pixels a point, a line moved by 3 pt is 9 pixels off its recorded box.
        let lineBox = CGRect(x: 10, y: 10, width: 30, height: 6)
        let fillBox = CGRect(x: 50, y: 30, width: 20, height: 12)
        let page = CGRect(x: 2, y: 2, width: 96, height: 76)
        let inPlace = SyntheticBitmap.make(width: 100, height: 80) { x, y in
            (12...37).contains(x) && (11...14).contains(y) || (50...69).contains(x) && (30...41).contains(y)
                ? SyntheticBitmap.black : SyntheticBitmap.paper
        }
        XCTAssertNil(Measure.inkOutOfPlace(in: inPlace, page: page, allowed: [lineBox, fillBox], paper: paper, step: 64))
        let moved = SyntheticBitmap.make(width: 100, height: 80) { x, y in
            (21...46).contains(x) && (11...14).contains(y) || (50...69).contains(x) && (30...41).contains(y)
                ? SyntheticBitmap.black : SyntheticBitmap.paper
        }
        XCTAssertEqual(Measure.inkOutOfPlace(in: moved, page: page, allowed: [lineBox, fillBox], paper: paper, step: 64),
                       CGPoint(x: 40, y: 11))
    }

    func testInkOutOfPlaceDoesNotPassAPageThatIsNotWhollyInTheShot() {
        // A wrong page rectangle must not let a displaced word go unseen: a page read in
        // part, or not at all, answers the unread point, never nil.
        let blank = SyntheticBitmap.make(width: 100, height: 80) { _, _ in SyntheticBitmap.paper }
        let unread = CGPoint(x: -1, y: -1)
        XCTAssertEqual(Measure.inkOutOfPlace(in: blank, page: CGRect(x: 2, y: 2, width: 96, height: 76),
                                             allowed: [], paper: paper, step: 64), nil)
        XCTAssertEqual(Measure.inkOutOfPlace(in: blank, page: CGRect(x: 50, y: 2, width: 96, height: 76),
                                             allowed: [], paper: paper, step: 64), unread)
        XCTAssertEqual(Measure.inkOutOfPlace(in: blank, page: CGRect(x: 200, y: 200, width: 20, height: 20),
                                             allowed: [], paper: paper, step: 64), unread)
    }

    func testAWindowPastTheShotsTopLeftKeepsTheEdgesInPlace() {
        // The window runs 5 pixels past the left edge and 6 past the top; the cut bitmap
        // starts at the shot's corner, so the edges must come back where they are.
        let shot = SyntheticBitmap.make(width: 100, height: 80, box(5...44, 4...43))
        let expected = CGRect(x: 5, y: 4, width: 40, height: 40)
        let scans = Measure.threeScans(of: shot, window: expected.insetBy(dx: -10, dy: -10), expected: expected,
                                       columns: [0.25, 0.5, 0.75], classed: false, paper: paper, step: 64)
        XCTAssertTrue(Measure.agree(scans, within: 1))
        XCTAssertEqual(scans[1].fill, CanvasPixelProbe.Edges(left: 5, right: 44, top: 4, bottom: 43))
    }

    func testCorrectedOnAnA4WidthAt150AndALetterWidth() {
        XCTAssertEqual(Measure.corrected(535.796, side: 595.2756, picture: 1241, quality: 150), 536.160, accuracy: 0.0005)
        XCTAssertEqual(Measure.corrected(400, side: 612, picture: 1275, quality: 150), 400, accuracy: 1e-9)
    }

    func testTheReadOutIsCheckedAgainstThePagesWhite() {
        // A grey canvas, a white page at window points (10, 5) of 20 x 16 at 3 pixels a point.
        let shot = SyntheticBitmap.make(width: 120, height: 90) { x, y in
            (30..<90).contains(x) && (15..<63).contains(y) ? SyntheticBitmap.paper : (242, 242, 247)
        }
        XCTAssertTrue(Measure.readOutOnThePage(shot, origin: CGPoint(x: 10, y: 5), shown: CGSize(width: 20, height: 16),
                                               screenScale: 3))
        XCTAssertFalse(Measure.readOutOnThePage(shot, origin: CGPoint(x: 11, y: 5), shown: CGSize(width: 20, height: 16),
                                                screenScale: 3), "a corner one point off the page's white")
    }

    func testToPageTurnsAWindowPointWithTheYFlip() {
        let point = Measure.toPage(CGPoint(x: 110, y: 60), origin: CGPoint(x: 10, y: 20), scale: 2, height: 792)
        XCTAssertEqual(point.x, 50, accuracy: 1e-12)
        XCTAssertEqual(point.y, 772, accuracy: 1e-12)
    }

    // MARK: - Where the file's fill ends: the run's paint, cut to the scan window

    func testPaintInsideTheWindowEndsAtItsOwnEdges() {
        let paint = [CGRect(x: 30, y: 20, width: 40, height: 10)], window = CGRect(x: 10, y: 0, width: 80, height: 50)
        let across = Measure.paintEnds(paint, at: 25, row: true, window: window)
        let down = Measure.paintEnds(paint, at: 50, row: false, window: window)
        XCTAssertEqual(across?.start, 30)
        XCTAssertEqual(across?.end, 70)
        XCTAssertEqual(down?.start, 20)
        XCTAssertEqual(down?.end, 30)
    }

    func testPaintPastTheWindowEndsAtTheWindow() {
        // A box painted with its band as one bar along its line, past the scan window on both sides.
        let ends = Measure.paintEnds([CGRect(x: 0, y: 20, width: 300, height: 10)], at: 25, row: true,
                                     window: CGRect(x: 40, y: 0, width: 60, height: 50))
        XCTAssertEqual(ends?.start, 40)
        XCTAssertEqual(ends?.end, 100)
    }

    func testTwoPaintsOnTheRowEndAtTheOutermost() {
        let paint = [CGRect(x: 30, y: 20, width: 20, height: 10), CGRect(x: 60, y: 22, width: 20, height: 10)]
        let ends = Measure.paintEnds(paint, at: 25, row: true, window: CGRect(x: 0, y: 0, width: 100, height: 50))
        XCTAssertEqual(ends?.start, 30)
        XCTAssertEqual(ends?.end, 80)
    }

    func testAPaintTheScanDoesNotCrossInsideTheWindowGivesNoEnds() {
        let paint = [CGRect(x: 30, y: 20, width: 40, height: 10)]
        XCTAssertNil(Measure.paintEnds(paint, at: 35, row: true, window: CGRect(x: 0, y: 0, width: 100, height: 50)),
                     "a row below the paint")
        XCTAssertNil(Measure.paintEnds(paint, at: 25, row: true, window: CGRect(x: 75, y: 0, width: 20, height: 50)),
                     "a window clear of the paint")
    }

    // MARK: - Paper along a reported paint's length

    func testASolidBarHasNoPaperAlongIt() {
        let shot = SyntheticBitmap.make(width: 200, height: 60, box(20...179, 20...39))
        XCTAssertNil(Measure.paperAlongPaint(in: shot, paint: [CGRect(x: 20, y: 20, width: 160, height: 20)],
                                             within: CGRect(x: 0, y: 0, width: 200, height: 60), inset: 2, paper: paper, step: 64))
    }

    func testABarLeftUnpaintedAtItsFarEndIsFound() {
        // The report says 20...179; the paint stops at 149, far from any word it holds.
        let shot = SyntheticBitmap.make(width: 200, height: 60, box(20...149, 20...39))
        let found = Measure.paperAlongPaint(in: shot, paint: [CGRect(x: 20, y: 20, width: 160, height: 20)],
                                            within: CGRect(x: 0, y: 0, width: 200, height: 60), inset: 2, paper: paper, step: 64)
        XCTAssertEqual(found?.index, 0)
        XCTAssertEqual(found?.at, CGPoint(x: 150, y: 30))
    }

    func testATallBarIsReadDownItsLength() {
        let shot = SyntheticBitmap.make(width: 60, height: 200, box(20...39, 30...179))
        let found = Measure.paperAlongPaint(in: shot, paint: [CGRect(x: 20, y: 20, width: 20, height: 160)],
                                            within: CGRect(x: 0, y: 0, width: 60, height: 200), inset: 2, paper: paper, step: 64)
        XCTAssertEqual(found?.at, CGPoint(x: 30, y: 22))
    }

    func testAPaintIsReadOnlyWhereItLiesWithinThePage() {
        let shot = SyntheticBitmap.make(width: 200, height: 60, box(20...119, 20...39))
        XCTAssertNil(Measure.paperAlongPaint(in: shot, paint: [CGRect(x: 20, y: 20, width: 160, height: 20)],
                                             within: CGRect(x: 0, y: 0, width: 120, height: 60), inset: 2, paper: paper, step: 64),
                     "the paint's part past the page is not read")
    }

    // MARK: - The line margin

    func testTheLineMarginOfATwelvePointLine() {
        let m = Measure.lineMargin(height: 12)
        XCTAssertEqual(m.top, 2.5, accuracy: 1e-9)
        XCTAssertEqual(m.bottom, 0.75, accuracy: 1e-9)
    }

    func testTheLineMarginsBottomIsAtLeastHalfAPoint() {
        XCTAssertEqual(Measure.lineMargin(height: 4).bottom, 0.5, accuracy: 1e-9)
    }

    func testTheLineMarginIsAtMostEightPoints() {
        let m = Measure.lineMargin(height: 48)
        XCTAssertEqual(m.top, 8, accuracy: 1e-9)
        XCTAssertEqual(m.bottom, 3, accuracy: 1e-9)
    }

    // Case 12's verdict. The mark is a thin box's as the editor draws it, in page points.
    let thinMark = CGRect(x: 458.2, y: 355.6, width: 1.4, height: 48.1)

    func testARefusedBoxPassesOnItsNoticeWithNoRunAndFailsByNameWithout() {
        XCTAssertNil(Measure.underTheFloor(notice: true, ran: false, fill: nil, mark: nil, within: 0.5))
        XCTAssertEqual(Measure.underTheFloor(notice: false, ran: false, fill: nil, mark: nil, within: 0.5), .noticeAbsent)
    }

    func testARunWithNoFillReadOverTheThinBoxIsDrawnNotBurned() {
        XCTAssertEqual(Measure.underTheFloor(notice: false, ran: true, fill: nil, mark: thinMark, within: 0.5),
                       .drawnNotBurned)
        XCTAssertEqual(Measure.underTheFloor(notice: true, ran: true, fill: nil, mark: thinMark, within: 0.5),
                       .drawnNotBurned, "a notice does not stand for a run that left the box unpainted")
    }

    func testARunPassesOnlyWhenTheFillHoldsTheEditorsMark() {
        XCTAssertNil(Measure.underTheFloor(notice: false, ran: true, fill: thinMark.insetBy(dx: -0.5, dy: -0.5),
                                           mark: thinMark, within: 0.5))
        XCTAssertNil(Measure.underTheFloor(notice: false, ran: true, fill: thinMark.insetBy(dx: 0.4, dy: 0),
                                           mark: thinMark, within: 0.5), "short of the mark by less than the allowance")
        XCTAssertEqual(Measure.underTheFloor(notice: false, ran: true, fill: thinMark.insetBy(dx: 0.6, dy: 0),
                                             mark: thinMark, within: 0.5), .drawnNotBurned)
        XCTAssertEqual(Measure.underTheFloor(notice: false, ran: true, fill: thinMark, mark: nil, within: 0.5),
                       .fillAbsent("editor"))
    }
}
