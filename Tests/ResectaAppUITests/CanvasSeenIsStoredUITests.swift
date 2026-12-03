import XCTest

/// One test from the screen to the file. For a box at rest in the editor, the
/// rectangle of its fill, measured off the screen and turned into page points,
/// equals the rectangle of the fill colour in the exported file, measured off
/// the preview's screen and turned into page points the same way, within the
/// tolerance, on each of three scans. The fill is read from its own pixels,
/// never from the box's line; the line is a second reading. Every case also
/// requires the quality its page was painted at, read from the written
/// picture's own size, and that the file's page shows nothing but its fills
/// and the text no box covers.
///
/// The read-out (`--canvasReadOut`, DEBUG only) gives each view's page place,
/// scale and size. The seeds place exact hand boxes (`--seedHandBoxAt=`) and
/// fix the run's quality (`--seedExportQuality=`, `--pinRunQualityCap=`).
/// Every position here is in points of the page as displayed, from its
/// bottom-left corner, as a region's share is stored.
///
/// Written for boxes drawn as layers: the tolerance is two device pixels in
/// each view, at the scale read. It runs on a 3x phone 402 points wide, with
/// Increase Contrast and Reduce Transparency off, and reads each view at four
/// times its fit or more. It does not hold the fill at fit, a 2x device, a box
/// being moved, a page turned 180, or a quality that drops after the look.
nonisolated final class CanvasSeenIsStoredUITests: XCTestCase {

    // MARK: - The device, the tolerance and the scan (one home each)

    /// The device class: a 3x phone, 402 points wide.
    static let deviceWidth: CGFloat = 402
    static let deviceScale: CGFloat = 3
    /// Each view is read at this many times its fit, or more.
    static let zoom: CGFloat = 4
    /// The most either view zooms in, as an absolute scale: PDFKit's default `maxScaleFactor`,
    /// the ceiling where the app sets none. A lower default on a later iOS turns a case that
    /// needs more red; it never lets one pass unread.
    static let pinchCeiling: CGFloat = 5
    /// The app's own ceiling, as a multiple of each view's fit: `FitFlooredPDFView` sets
    /// `maxScaleFactor` to 8 times the fit (`CanvasZoom.ceilingMultiple`), in the editor and in
    /// the Preview, which opens the same view. A view zooms to the lower of the two
    /// (`ceiling(_:)`), so a case reads true with the app's ceiling and without it.
    static let ceilingMultiple: CGFloat = 8
    /// The tolerance, for boxes drawn as layers: two device pixels in each view, at the scale read.
    static let tolerancePixels: CGFloat = 2
    /// Paper, and the step from it: 20 of 255 in the editor (the veil over white
    /// differs from paper by 38 to 42); 64 in the preview, where the file's fill
    /// and letters are black, clear of the picture's ringing.
    static let paper: WitnessMeasure.RGB = (255, 255, 255)
    static let editorStep = 20
    static let previewStep = 64
    /// The inside check's inset: 3 screen points, or a quarter of the side if less.
    static let insideInset: CGFloat = 3
    /// The scan window: the expected rectangle grown by 20 screen points.
    static let windowMargin: CGFloat = 20
    /// A dragged box's corners lie within 8 screen points of the drag's two points.
    static let fingerReach: CGFloat = 8
    /// Where a box's three scans cross it, as shares of its rectangle as shown:
    /// scan i reads the row at `rows[i]` of its height and the column at
    /// `columns[i]` of its width.
    struct Scans {
        let rows: [CGFloat]
        let columns: [CGFloat]
    }
    /// A hand box's rows and columns at 25, 50 and 75 %.
    static let handScans = Scans(rows: [0.25, 0.5, 0.75], columns: [0.25, 0.5, 0.75])
    /// A found box's tag stands its gap above the box's top edge on the page as
    /// stored, from the box's leading edge, and turns with the page. It keeps its
    /// size on screen: about 33 points along the box, measured on a run's frames.
    static let tagReach: CGFloat = 34

    /// A found box's scans, clear of its tag. Unturned, the tag stands above the
    /// box: the rows at 25, 50 and 75 % and the columns at 50, 70 and 90 % of its
    /// width. Turned a quarter, the tag stands beside the box's right side from
    /// its top; turned three quarters, beside its left side from its bottom. There
    /// the box is read so high on screen that the tag ends by 70 % of its height
    /// (`shownHeight(found:)`), and the rows stand at 80, 85 and 90 % of its height
    /// from the tag's end, past the tag; the columns at 25, 50 and 75 %.
    static func foundScans(on page: Page) -> Scans {
        switch page.turn {
        case 90: Scans(rows: [0.8, 0.85, 0.9], columns: [0.25, 0.5, 0.75])
        case 270: Scans(rows: [0.2, 0.15, 0.1], columns: [0.25, 0.5, 0.75])
        default: Scans(rows: [0.25, 0.5, 0.75], columns: [0.5, 0.7, 0.9])
        }
    }

    /// The height on screen, in points, a found box is read at in the editor. On a turned
    /// page, the height at which the tag ends by 70 % of it, a tenth short of the first row
    /// (49 points); unturned, the zoom's own floor. The turned cases' words are 12 page points
    /// high, so the app's ceiling of 8 times the fit (`ceilingMultiple`) shows them 54 to 55
    /// points high, 7.05 to 7.17 times the fit being the least: about 4 points to spare at
    /// the ceiling. `tagClearOfTheRows` reads the tag's end on every run, so a tag that
    /// reaches past the first row's tenth turns the case red.
    static func shownHeight(found page: Page) -> CGFloat { page.turn == 0 ? 0 : tagReach / 0.7 }

    // MARK: - The fixtures' literals (pinned by the fixtures' and the edges' host tests)

    struct Page {
        let argument: String
        let index: Int
        let size: CGSize
        /// The written picture's size at each quality, as the read-out writes it.
        let pictures: [Int: String]
        /// Every line of text on the page, as PDFKit reports it.
        let lines: [CGRect]
        /// The page's turn as shown: 0, 90 or 270.
        var turn = 0
    }

    static let footLines = [CGRect(x: 72, y: 77.47, width: 274.571, height: 11),
                            CGRect(x: 72, y: 63.47, width: 221.298, height: 11)]
    static let letterPictures = [150: "1275x1650", 200: "1700x2200", 300: "2550x3300"]

    static let wrenloweF1 = CGRect(x: 187.33, y: 509.174, width: 53.34, height: 12)
    static let wrenloweF2 = CGRect(x: 212.33, y: 345.174, width: 53.34, height: 12)
    static let wrenloweF3 = CGRect(x: 405.33, y: 199.174, width: 53.34, height: 12)
    static let quillons = [CGRect(x: 150, y: 556.174, width: 37.344, height: 12),
                           CGRect(x: 190.68, y: 556.174, width: 37.344, height: 12)]
    static let brindle = CGRect(x: 396, y: 476.174, width: 37.344, height: 12)
    static let oakhurst = CGRect(x: 150, y: 461.774, width: 48.684, height: 12)

    static let f1 = Page(argument: "--clearPageDoc", index: 0, size: CGSize(width: 612, height: 792),
                         pictures: letterPictures,
                         lines: [CGRect(x: 72, y: 736.78, width: 110.488, height: 14), wrenloweF1] + footLines)
    static let f2 = Page(argument: "--clearPageTurnedDoc", index: 0, size: CGSize(width: 684, height: 540),
                         pictures: [150: "1425x1125", 200: "1900x1500", 300: "2850x2250"],
                         lines: [CGRect(x: 72, y: 484.78, width: 110.488, height: 14), wrenloweF2] + footLines, turn: 90)
    static let f3 = Page(argument: "--clearPageTurned270Doc", index: 0, size: CGSize(width: 696, height: 552),
                         pictures: [150: "1450x1150", 200: "1934x1534", 300: "2900x2300"],
                         lines: [CGRect(x: 72, y: 496.78, width: 110.488, height: 14), wrenloweF3] + footLines, turn: 270)
    /// The `!` and the `#` are lines of their own: every case on this page allows their ink.
    static let f4First = Page(argument: "--clearPagesMixedDoc", index: 0, size: CGSize(width: 612, height: 792),
                              pictures: letterPictures,
                              lines: [CGRect(x: 72, y: 736.78, width: 110.488, height: 14),
                                      CGRect(x: 150, y: 556.174, width: 78.024, height: 12),
                                      CGRect(x: 396, y: 476.174, width: 37.344, height: 12),
                                      CGRect(x: 150, y: 461.774, width: 48.684, height: 12),
                                      CGRect(x: 438.332, y: 309.087, width: 3.336, height: 6),
                                      CGRect(x: 312.51, y: 295.877, width: 1.668, height: 6)] + footLines)
    static let f4Second = Page(argument: "--clearPagesMixedDoc", index: 1, size: CGSize(width: 500.3, height: 700.7),
                               pictures: [150: "1043x1460", 200: "1390x1947", 300: "2085x2920"],
                               lines: [CGRect(x: 72, y: 645.48, width: 110.488, height: 14)] + footLines)

    /// The seeded hand boxes, as shares of the page as displayed. Each edge is
    /// chosen so that, at its case's quality, the fill stands beyond the box by
    /// the tolerance and one device pixel (`SeededEdgeGrowthTests` holds them).
    static let seedF1 = "--seedHandBoxAt=0.403775,0.461098,0.196356,0.079003"
    static let seedF2 = "--seedHandBoxAt=0.497471,0.371463,0.173173,0.112037"
    static let seedF3 = "--seedHandBoxAt=0.328951,0.524275,0.175244,0.109692"
    static let seedF4Second = "--seedHandBoxAt=0.710634,0.745098,0.176094,0.082132,1"
    /// Case 12's box under admission's floor: 0.0009 of the page wide (0.55 pt on F1) and
    /// 0.06 high, on F1's paper clear of every line and of case 1's box.
    static let seedF1UnderTheFloor = "--seedHandBoxAt=0.75,0.45,0.0009,0.06"

    /// A seed's rectangle in points of `page` as displayed.
    static func rect(of seed: String, on page: Page) -> CGRect {
        let shares = seed.dropFirst("--seedHandBoxAt=".count).split(separator: ",").compactMap { Double($0) }
        return CGRect(x: shares[0] * page.size.width, y: shares[1] * page.size.height,
                      width: shares[2] * page.size.width, height: shares[3] * page.size.height)
    }

    // MARK: - Cases

    /// Case 1: a seeded hand box at 150 agrees on every scan; selected, its outer
    /// scans give the same four edges as at rest. It also prints what the first
    /// screenshots show: the classes along the editor's middle row, and the
    /// largest step from paper outside every fill and line on the file's page.
    func testCase1SeededHandBoxAt150AndSelected() throws {
        try launch(Self.f1, [Self.seedF1], quality: 150)
        let box = Self.rect(of: Self.seedF1, on: Self.f1)
        let editor = try measureEditor(box, scans: Self.handScans, page: Self.f1)
        printClasses(editor)
        let selected = try measureSelected(box, page: Self.f1)
        for (rest, held) in zip([editor.fills[0], editor.fills[2]], selected) {
            XCTAssertTrue(rest != nil && held != nil && rest!.agrees(with: held!, within: 1 / editor.pixelsPerPoint),
                          "selected, the outer scans read \(String(describing: held)); at rest \(String(describing: rest))")
        }
        try deselect(below: box)
        let preview = try runAndMeasurePreview([box], scans: [Self.handScans], page: Self.f1, quality: 150,
                                               printLargestStep: true)
        try compare(editor, preview[0], seeded: true, page: Self.f1, quality: 150)
        exactAgreementRan(on: 1)
    }

    /// Cases 2 and 3: the same seeded box at 200 and at 300.
    func testCase2SeededHandBoxAt200() throws { try seededCase(Self.f1, Self.seedF1, quality: 200) }
    func testCase3SeededHandBoxAt300() throws { try seededCase(Self.f1, Self.seedF1, quality: 300) }

    /// Case 4: a Search box on the word, applied from the sheet, at 300.
    func testCase4SearchBoxAt300() throws {
        try launch(Self.f1, [], quality: 300)
        try searchAndApply("Wrenlowe")
        try foundCase([Self.wrenloweF1], page: Self.f1, quality: 300)
    }

    /// Cases 5 and 8: on the page turned a quarter with an offset crop, a seeded
    /// box off the centre and a Search box on the word, in one run, at 150. A
    /// seeded box absent in the editor with its line in place means the fill's
    /// map and the outline disagree about the turn: report it, do not tune it.
    /// The seeded box has no band (drawn by hand); the word stands in the page's
    /// text column, so its line has a column and the Search box keeps its band.
    func testCases5And8TurnedSeededAndSearchBoxesAt150() throws {
        try launch(Self.f2, [Self.seedF2], quality: 150)
        try searchAndApply("Wrenlowe")
        try mixedCase(seeded: Self.rect(of: Self.seedF2, on: Self.f2), found: Self.wrenloweF2, page: Self.f2, quality: 150,
                      bands: [.noBand, .kept])
    }

    /// Case 5b: a box dragged over the word on the turned page, from 6 pt outside
    /// its top-left to 6 pt outside its bottom-right, at 200.
    func testCase5bDraggedBoxOverTheTurnedWordAt200() throws {
        try launch(Self.f2, [], quality: 200)
        let word = Self.wrenloweF2
        try draggedCase(from: CGPoint(x: word.minX - 6, y: word.maxY + 6), to: CGPoint(x: word.maxX + 6, y: word.minY - 6),
                        covering: word, page: Self.f2, quality: 200)
    }

    /// Case 6, the self-test: the file at 150 and the editor at 300 differ by
    /// more than the tolerance on at least two edges, and a change of quality
    /// redraws the fill.
    func testCase6TheSelfTestSeesAChangeOfQuality() throws {
        try launch(Self.f1, [Self.seedF1], quality: 150)
        let box = Self.rect(of: Self.seedF1, on: Self.f1)
        let at150 = try measureEditor(box, scans: Self.handScans, page: Self.f1)
        let preview = try runAndMeasurePreview([box], scans: [Self.handScans], page: Self.f1, quality: 150)[0]
        try keepEditing()
        try setQuality(300)
        let at300 = try measureEditor(box, scans: Self.handScans, page: Self.f1)
        let tolerance = Self.tolerance(at300, preview)
        guard let a = preview.fills[1], let b = at300.fills[1], let c = at150.fills[1] else {
            throw failure("\(WitnessMeasure.Failure.boxNotFound): the middle scan holds no fill")
        }
        let shown = Self.corrected(a, page: Self.f1, quality: 150)
        let differing = zip(shown.sides, b.sides).filter { abs($0 - $1) > tolerance }.count
        XCTAssertGreaterThanOrEqual(differing, 2, "the file at 150 \(shown) and the editor at 300 \(b) differ on \(differing) edges")
        XCTAssertNotEqual(b.sides, c.sides, "the editor's fill did not redraw at 300: \(c) before, \(b) after")
    }

    /// Case 7: a hand box drawn by a real drag in the clear block, at 200.
    func testCase7DraggedBoxInTheClearBlockAt200() throws {
        try launch(Self.f1, [], quality: 200)
        try draggedCase(from: CGPoint(x: 290, y: 350), to: CGPoint(x: 410, y: 290), covering: nil,
                        page: Self.f1, quality: 200)
    }

    /// Case 9: a seeded box on the second page of the two-page fixture: an
    /// unturned crop that does not start at zero, a picture whose size was
    /// rounded up, a page that is not the first and not the first's size.
    func testCase9SeededBoxOnTheSecondPageAt150() throws { try seededCase(Self.f4Second, Self.seedF4Second, quality: 150) }

    /// Case 10: on the page turned three quarters, a seeded box off the centre
    /// and a Search box on the word, in one run, at 150. Neither box has a band:
    /// the seeded box is drawn by hand, and the word stands right of the page's
    /// text column (x 405-459 against 72-347) with no line above or below it, so
    /// the plan reads its line as having no column and paints the Search box
    /// with its line margin.
    func testCase10ThreeQuarterTurnSeededAndSearchBoxesAt150() throws {
        try launch(Self.f3, [Self.seedF3], quality: 150)
        try searchAndApply("Wrenlowe")
        try mixedCase(seeded: Self.rect(of: Self.seedF3, on: Self.f3), found: Self.wrenloweF3, page: Self.f3, quality: 150,
                      bands: [.noBand, .noBand])
    }

    /// Case 12: a box under admission's floor beside a box of the usual size, at 150. No run
    /// starts, and the refusal's notice is on screen for one box on the first page. A run
    /// that completes instead passes only when the file's fill holds the editor's mark for
    /// the thin box; with no fill there, it fails with `drawnNotBurned`.
    func testCase12ABoxUnderTheFloorIsRefusedByName() throws {
        try launch(Self.f1, [Self.seedF1UnderTheFloor, Self.seedF1], quality: 150)
        try underTheFloorCase(Self.rect(of: Self.seedF1UnderTheFloor, on: Self.f1),
                              beside: Self.rect(of: Self.seedF1, on: Self.f1), page: Self.f1, quality: 150)
    }

    /// Cases 13 and 14, in one run at 300: two matches side by side make one
    /// fill across both words and the space; a match that wraps makes one fill
    /// on each line, never their bounding rectangle. The pair and Oakhurst stand
    /// in the page's text column and keep their bands; Brindle stands alone right
    /// of it (x 396-433) with no line above or below, so its line has no column
    /// and it is painted with its line margin, no band.
    func testCases13And14PairAndWrapAt300() throws {
        let page = Self.f4First
        try launch(page, [], quality: 300)
        try searchAndApply("Quillon")
        try searchAndApply("Brindle Oakhurst")
        let pair = Self.quillons[0].union(Self.quillons[1])
        let expected = [pair, Self.brindle, Self.oakhurst]
        var editor: [Measured] = []
        for rect in expected { editor.append(try measureEditor(rect, scans: Self.foundScans(on: page), page: page)) }
        let shownGap = try pointsInTheGap(editor[0])
        let wrapCorner = try notPaper(at: Self.wrapCorner, .editor)
        try deselect(below: Self.brindle)
        let preview = try runAndMeasurePreview(expected, scans: Array(repeating: Self.foundScans(on: page), count: 3),
                                               page: page, quality: 300)
        // The gap first: a pair drawn as two fills has paper inside its rectangle, which reads as absent.
        let previewGap = try pointsInTheGap(preview[0])
        for (shown, file) in zip(shownGap, previewGap) {
            if !shown && !file { throw failure("pairNotJoined: the space between the pair is paper in both views") }
            if shown != file { XCTFail("gapDiffers: the space between the pair is fill in one view only") }
        }
        for (e, p) in zip(editor, preview) { try compare(e, p, seeded: false, page: page, quality: 300) }
        for (i, words) in expected.enumerated() {
            try holdsTheWord(words, editor[i], preview[i])
            try bandOnItsLine(words, preview[i], page: page, quality: 300)
        }
        let fileCorner = try notPaper(at: Self.wrapCorner, .preview)
        XCTAssertFalse(wrapCorner || fileCorner,
                       "the wrap is drawn (\(wrapCorner)) or painted (\(fileCorner)) as one rectangle across its lines")
        bandsRead([.kept, .noBand, .kept], preview[0])
        exactAgreementRan(on: 1)
    }

    /// Case 15: the run's quality is not the setting. The setting is 300 and the
    /// cap is pinned to 150; the editor and the file agree, at 150.
    func testCase15TheCapIsTheRunsQuality() throws {
        try launch(Self.f1, [Self.seedF1, "--pinRunQualityCap=150"], quality: 300)
        let box = Self.rect(of: Self.seedF1, on: Self.f1)
        let editor = try measureEditor(box, scans: Self.handScans, page: Self.f1)
        let preview = try runAndMeasurePreview([box], scans: [Self.handScans], page: Self.f1, quality: 150)
        try compare(editor, preview[0], seeded: true, page: Self.f1, quality: 150)
        exactAgreementRan(on: 1)
    }

    /// How far past its recorded line, plus the line margin and a pixel, a kept band's reported paint may
    /// reach. The run reads the line from its own text, not PDFKit's line box: the six kept bands of the
    /// found cases (4, 13+14, 5+8, 10) reach at most 0.41 pt past that bound, at 150 and at 300.
    static let lineReadSlack: CGFloat = 1

    /// A found box whose default band is kept paints a strip of the word's own line: the top and bottom of
    /// its reported paint lie within the recorded line that holds the word's middle, grown by the line
    /// margin, one picture pixel and `lineReadSlack`. Its left and right are free (painted at least as drawn).
    /// A fill that grows across the line paints over text no box holds, and fails here.
    func bandOnItsLine(_ word: CGRect, _ preview: Measured, page: Page, quality: Int) throws {
        let box = expectedEdges(preview).rect, middle = CGPoint(x: word.midX, y: word.midY)
        let own = preview.readOut.paintedPoints?.filter { $0.points.contains(CGPoint(x: box.midX, y: box.midY)) } ?? []
        guard own.count == 1, let reported = own.first else {
            throw failure("\(own.count) of the run's reported paints hold the found box's middle")
        }
        guard reported.paint.band == .kept else { return }
        let lines = page.lines.filter { $0.contains(middle) }
        guard lines.count == 1, let line = lines.first else {
            throw failure("\(lines.count) recorded lines hold the word's middle \(middle)")
        }
        let r = reported.points
        let paint = Self.corrected(PageEdges(left: r.minX, bottom: r.minY, right: r.maxX, top: r.maxY), page: page, quality: quality)
        let margin = WitnessMeasure.lineMargin(height: line.height), reach = 72 / CGFloat(quality) + Self.lineReadSlack
        let floor = line.minY - margin.bottom - reach, ceiling = line.maxY + margin.top + reach
        print(String(format: "WITNESS box %d's band on its line: paint %.3f to %.3f, allowed %.3f to %.3f",
                     reported.paint.box, paint.bottom, paint.top, floor, ceiling))
        XCTAssertTrue(paint.bottom >= floor && paint.top <= ceiling,
                      "box \(reported.paint.box)'s band leaves its line: its reported paint runs \(paint.bottom) to "
                        + "\(paint.top), the word's line \(line.minY) to \(line.maxY) allows \(floor) to \(ceiling)")
    }

    /// How many boxes of this case the exact editor-to-file agreement ran on: `compare` runs it on
    /// every box whose band the run did not keep (a box drawn by hand has none).
    var exactAgreements = 0

    /// The exact agreement ran on as many boxes as the case has with no kept band, so a read-out that
    /// calls every box kept cannot pass a case with a box drawn by hand. Case 6 compares no box: its
    /// own check is that the file at 150 and the editor at 300 differ.
    func exactAgreementRan(on expected: Int) {
        XCTAssertEqual(exactAgreements, expected, "the exact editor-to-file agreement ran on \(exactAgreements) "
                         + "box(es); this case has \(expected) with no kept band")
    }

    /// The band the run's read-out gives each box of the page, in box order, is the one the case expects: a
    /// box drawn by hand has none, and a Search box keeps its band only on a line whose column the plan reads.
    func bandsRead(_ expected: [ReadOut.Paint.Band], _ preview: Measured) {
        let read = preview.readOut.painted?.sorted { $0.box < $1.box }.map(\.band)
        XCTAssertEqual(read, expected, "the run's read-out gives the page's boxes the bands "
                         + "\(read.map { "\($0)" } ?? "none"); this case expects \(expected)")
    }

    // MARK: - The shapes of a case

    private func seededCase(_ page: Page, _ seed: String, quality: Int, extra: [String] = []) throws {
        try launch(page, [seed] + extra, quality: quality)
        let box = Self.rect(of: seed, on: page)
        let editor = try measureEditor(box, scans: Self.handScans, page: page)
        let preview = try runAndMeasurePreview([box], scans: [Self.handScans], page: page, quality: quality)
        try compare(editor, preview[0], seeded: true, page: page, quality: quality)
        exactAgreementRan(on: 1)
    }

    private func foundCase(_ words: [CGRect], page: Page, quality: Int) throws {
        var editor: [Measured] = []
        for word in words {
            editor.append(try measureEditor(word, scans: Self.foundScans(on: page), page: page,
                                            shownHeight: Self.shownHeight(found: page)))
        }
        try deselect(below: words[words.count - 1])
        let preview = try runAndMeasurePreview(words, scans: Array(repeating: Self.foundScans(on: page), count: words.count),
                                               page: page, quality: quality)
        for (i, word) in words.enumerated() {
            try compare(editor[i], preview[i], seeded: false, page: page, quality: quality)
            try holdsTheWord(word, editor[i], preview[i])
            try bandOnItsLine(word, preview[i], page: page, quality: quality)
        }
        exactAgreementRan(on: 0)
    }

    private func mixedCase(seeded: CGRect, found: CGRect, page: Page, quality: Int, bands: [ReadOut.Paint.Band]) throws {
        let hand = try measureEditor(seeded, scans: Self.handScans, page: page)
        let word = try measureEditor(found, scans: Self.foundScans(on: page), page: page,
                                     shownHeight: Self.shownHeight(found: page))
        if page.turn != 0 { tagClearOfTheRows(word, scans: Self.foundScans(on: page), turn: page.turn) }
        try deselect(below: found)
        let preview = try runAndMeasurePreview([seeded, found], scans: [Self.handScans, Self.foundScans(on: page)],
                                               page: page, quality: quality)
        try compare(hand, preview[0], seeded: true, page: page, quality: quality)
        try compare(word, preview[1], seeded: false, page: page, quality: quality)
        try holdsTheWord(found, word, preview[1])
        try bandOnItsLine(found, preview[1], page: page, quality: quality)
        bandsRead(bands, preview[1])
        exactAgreementRan(on: bands.filter { $0 != .kept }.count)
    }

    /// A box drawn by a drag between two page points, measured against the drag
    /// itself; when it covers a word, it holds the word.
    private func draggedCase(from start: CGPoint, to end: CGPoint, covering word: CGRect?, page: Page,
                             quality: Int) throws {
        let dragged = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                             width: abs(end.x - start.x), height: abs(end.y - start.y))
        let readOut = try zoom(.editor, keeping: dragged)
        try setDrawMode(true)
        let a = point(readOut.window(start)), b = point(readOut.window(end))
        a.press(forDuration: 0.05, thenDragTo: b, withVelocity: .slow, thenHoldForDuration: 0.2)
        try setDrawMode(false)
        try deselect(below: dragged)
        let editor = try measureEditor(dragged, scans: Self.handScans, page: page)
        // The box's own rectangle is where its line stands (the fill grows past it).
        if let outer = editor.lineOuter[1], let inner = editor.lineInner[1] {
            let box = zip(outer.sides, inner.sides).map { ($0 + $1) / 2 }
            let reach = Self.fingerReach / editor.readOut.scale
            XCTAssertTrue(zip(box, [dragged.minX, dragged.minY, dragged.maxX, dragged.maxY]).allSatisfy { abs($0 - $1) <= reach },
                          "\(WitnessMeasure.Failure.boxNotUnderTheFinger): the drag ran \(dragged); the box's line stands at \(box)")
        } else {
            XCTFail("\(WitnessMeasure.Failure.boxNotUnderTheFinger): the dragged box shows no line")
        }
        let preview = try runAndMeasurePreview([dragged], scans: [Self.handScans], page: page, quality: quality)
        try compare(editor, preview[0], seeded: false, page: page, quality: quality)
        if let word { try holdsTheWord(word, editor, preview[0]) }
        exactAgreementRan(on: 1)
    }

    // MARK: - Launch, search, settings and the run

    var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDown() {
        app = nil
        super.tearDown()
    }

}

/// The read-out is absent without its argument, in both views, reached for real.
nonisolated final class ReadOutIsTestOnlyUITests: XCTestCase {

    func testAbsentWithoutItsArgument() {
        let app = XCUIApplication()
        func hasReadOut() -> NSPredicate { NSPredicate(format: "value BEGINSWITH %@", "page=") }
        app.launchArguments = ["--uitesting", "--loadTestDocument", "--clearPageDoc"]
        app.launch()
        XCTAssertTrue(app.buttons["drawTool"].waitForExistence(timeout: 30), "the editor never opened")
        let canvas = app.scrollViews.allElementsBoundByIndex.max { $0.frame.height < $1.frame.height }
        XCTAssertNotNil(canvas, "the canvas was not found")
        XCTAssertFalse(app.descendants(matching: .any).matching(hasReadOut()).firstMatch.exists,
                       "the editor carries a read-out without its argument")
        app.terminate()

        app.launchArguments = ["--uitesting", "--seedVerifiedReport=secureAllPass", "--seedOutput"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["verificationResults"].waitForExistence(timeout: 30),
                      "the seeded results never appeared")
        let open = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Preview Redacted Document")).firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10), "the results offer no Preview")
        open.tap()
        let preview = app.descendants(matching: .any)["redactedPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 30), "the Preview did not open")
        XCTAssertFalse((preview.value as? String)?.hasPrefix("page=") ?? false, "the Preview carries a read-out")
        XCTAssertFalse(preview.descendants(matching: .any).matching(hasReadOut()).firstMatch.exists,
                       "the Preview carries a read-out without its argument")
    }
}
