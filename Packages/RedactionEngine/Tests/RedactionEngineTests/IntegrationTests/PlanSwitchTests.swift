import Testing
import Foundation
import CoreGraphics
import PDFKit
@testable import RedactionEngine

// The plan switch built (nothing moves): the run's plan source is "as
// placed", one function reads it beside the user's switch, and the producer
// runs the ink check where growth runs only when a test hands it a plan made
// under the switch's policy. At "as placed" nothing of the check runs.
//
// One 216 × 144 pt page at 300 dpi, written as a picture unless a test names
// the mode: a line of text, and three black bars on a row below it. Four
// hand-made boxes:
// 0, a Search box over the left of a bar that runs 12 pt past its right edge;
// 1, a Search box holding a bar whole; 2, one box holding two Search regions
// over one bar; 3, a hand-drawn box over paper.

@Suite("The plan switch built on hand-made plans")
struct PlanSwitchTests {
    static let width: CGFloat = 216
    static let height: CGFloat = 144
    static let dpi = 300
    /// The line height the check is handed, 12 pt in sixty-fourths.
    static let lineHeight = 12 * 64

    static let bars = [CGRect(x: 40, y: 40, width: 30, height: 8),
                       CGRect(x: 100, y: 40, width: 10, height: 8),
                       CGRect(x: 130, y: 40, width: 20, height: 8)]
    /// Each box's rectangle in points, and its regions' rectangles.
    typealias Box = (rect: CGRect, regions: [CGRect], search: Bool)
    static let boxes: [Box] = [
        (CGRect(x: 36, y: 38, width: 22, height: 12), [CGRect(x: 36, y: 38, width: 22, height: 12)], true),
        (CGRect(x: 96, y: 38, width: 18, height: 12), [CGRect(x: 96, y: 38, width: 18, height: 12)], true),
        (CGRect(x: 126, y: 38, width: 28, height: 12),
         [CGRect(x: 126, y: 38, width: 14, height: 12), CGRect(x: 140, y: 38, width: 14, height: 12)], true),
        (CGRect(x: 160, y: 38, width: 40, height: 12), [CGRect(x: 160, y: 38, width: 40, height: 12)], false),
    ]

    static func pdf(bars: [CGRect] = bars) -> Data {
        let stream = "BT /F1 12 Tf 10 100 Td (Ordinary twelve point line) Tj ET 0 g "
            + bars.map { "\($0.minX) \($0.minY) \($0.width) \($0.height) re f" }.joined(separator: " ")
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(width) \(height)] /Contents 4 0 R "
                + "/Resources << /Font << /F1 5 0 R >> >> >>",
            "<< /Length \(stream.utf8.count) >>\nstream\n\(stream)\nendstream",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
        ]
        var out = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (i, object) in objects.enumerated() {
            offsets.append(out.utf8.count)
            out += "\(i + 1) 0 obj\n\(object)\nendobj\n"
        }
        let xref = out.utf8.count
        out += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets { out += String(format: "%010d 00000 n \n", offset) }
        out += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        return Data(out.utf8)
    }

    static func rect64(_ r: CGRect) -> PageRect64 {
        PageRect64(minX: Int(r.minX * 64), minY: Int(r.minY * 64), maxX: Int(r.maxX * 64), maxY: Int(r.maxY * 64))
    }
    static func share(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX / width, y: r.minY / height, width: r.width / width, height: r.height / height)
    }
    /// The pixels of a rectangle in points on the page's raster, rounded outward.
    static func pixels(_ r: CGRect) -> PixelPlan.PixelRect {
        let k = CGFloat(dpi) / 72
        return PixelPlan.PixelRect(minX: Int((r.minX * k).rounded(.down)), minY: Int((r.minY * k).rounded(.down)),
                                   maxX: Int((r.maxX * k).rounded(.up)), maxY: Int((r.maxY * k).rounded(.up)))
    }

    struct Run {
        let result: RasterizeResult
        let bitmap: PlanPaintTests.Bitmap
        let plan: PaintPlan
        let raster: PixelPlan.Raster
        var regions: [UUID: RedactionRegion] = [:]
        func projection(_ i: Int) throws -> PixelPlan.PixelRect {
            let box = plan.boxes[i]
            return try #require(PixelPlan.project(inner: box.inner, paint: box.paint, limitAbove: box.limitAbove,
                                                  limitBelow: box.limitBelow, raster: raster)).painted
        }
        func reported(_ i: Int) throws -> PixelPlan.PixelRect {
            let p = try #require(result.paintedBoxes[i])
            return PixelPlan.PixelRect(minX: p.firstColumn, minY: p.firstRowFromBottom,
                                       maxX: p.firstColumn + p.columns, maxY: p.firstRowFromBottom + p.rows)
        }
    }

    /// The page rasterized under `source` with a hand-made plan of the four
    /// boxes, each box as placed, and the check's inputs for `inputsFor`.
    /// Each Search box is marked checkable, as the plan marks one placed from
    /// typed text, except those in `uncheckable` (as for a box placed from
    /// the page's picture). The page runs in `mode`, a picture page unless named.
    static func run(mode: PipelineMode = .secureRasterization, source: PlanSource, inputsFor: Set<Int>, uncheckable: Set<Int> = [],
                    bars: [CGRect] = bars, boxes: [Box] = boxes,
                    dpi: Int = PlanSwitchTests.dpi, shownDPI: Int? = nil,
                    limitAbove: CGFloat? = nil) async throws -> Run {
        let doc = try #require(PDFDocument(data: pdf(bars: bars)))
        defer { withExtendedLifetime(doc) {} }
        let page = try #require(doc.page(at: 0))
        var regions: [RedactionRegion] = []
        var drawn: [RunRecord.DrawnRegion] = []
        var planBoxes: [PaintedBox] = []
        for (index, box) in boxes.enumerated() {
            var ids: Set<UUID> = []
            for r in box.regions {
                let id = UUID()
                ids.insert(id)
                let region = RedactionRegion(id: id, normalizedRect: share(r),
                                             source: box.search ? .searchMatch(term: "x") : .manual)
                regions.append(region)
                drawn.append(RunRecord.DrawnRegion(region: region))
            }
            let r = rect64(box.rect)
            planBoxes.append(PaintedBox(regionIDs: ids, inner: r, paint: r, tight: r,
                                        limitAbove: limitAbove.map { Int($0 * 64) }, limitBelow: nil,
                                        exposure: GeometryPolicy.release.asPlaced.exposure, treatment: .notAsked,
                                        bandMade: false, inkEnlargedCovered: false, inkEnlargedToCap: false,
                                        asDrawn: false, inkCheckable: box.search && !uncheckable.contains(index)))
        }
        let plan = PaintPlan(widthSixtyFourths: Int(width) * 64, heightSixtyFourths: Int(height) * 64,
                             boxes: planBoxes)
        var data = PDFPageData(
            page: page, pageIndex: 0, regions: regions, fillColor: .black, targetDPI: dpi,
            pipelineMode: mode, rotation: page.rotation,
            cropBoxBounds: page.bounds(for: .cropBox), cgPage: page.pageRef,
            hasText: page.string?.isEmpty == false,
            confirmedPage: RunRecord.Page(pageIndex: 0, regions: drawn, plan: plan, shownDPI: shownDPI))
        data.planSource = source
        for i in inputsFor { data.inkCheckInputs[i] = InkCheckInputs(lineHeight: lineHeight, others: []) }
        let result = try await PageRasterizer().rasterize(data, dpiCap: dpi)
        let raster = try #require(PixelPlan.Raster(widthSixtyFourths: plan.widthSixtyFourths,
                                                   heightSixtyFourths: plan.heightSixtyFourths, dpi: dpi))
        var run = Run(result: result, bitmap: try PlanPaintTests.Bitmap(result.pageOutput.image), plan: plan,
                      raster: raster)
        for region in regions { run.regions[region.id] = region }
        return run
    }

    // MARK: - The source and the choice

    @Test("The run's plan source is the switch's policy, under which the user's switch is read; under \"as placed\" it is not")
    func sourceAndChoice() {
        #expect(RunRecord.planSource == .switchPolicy)
        for (source, on, wantSource, wantOn) in [(PlanSource.asPlaced, true, PlanSource.asPlaced, false),
                                                 (.asPlaced, false, .asPlaced, false),
                                                 (.switchPolicy, true, .switchPolicy, true),
                                                 (.switchPolicy, false, .switchPolicy, false)] {
            let choice = RunRecord.planChoice(source: source, switchOn: on)
            #expect(choice.source == wantSource && choice.switchOn == wantOn, "\(source) \(on)")
        }
        let doc = PDFDocument(data: Self.pdf())
        let page = doc?.page(at: 0)
        #expect(PDFPageData(page: page ?? PDFPage(), pageIndex: 0, regions: [], fillColor: .black, targetDPI: 300,
                            pipelineMode: .secureRasterization, rotation: 0).planSource == .switchPolicy)
    }

    @Test("Handed \"as placed\", the record's page makes the same plan with the switch on or off; under the run's source a box drawn by hand keeps those rectangles")
    func pageInitIgnoresTheSwitch() throws {
        let drawn = Self.boxes.flatMap(\.regions).map {
            RunRecord.DrawnRegion(id: UUID(), normalizedRect: Self.share($0), kind: .drawnByHand)
        }
        let size = CGSize(width: Self.width, height: Self.height)
        func plan(_ on: Bool, _ source: PlanSource) throws -> PaintPlan {
            try #require(RunRecord.Page(pageIndex: 0, regions: drawn, cropBox: size, rotation: 0, switchOn: on,
                                        read: nil, source: source).plan)
        }
        let on = try plan(true, .asPlaced), off = try plan(false, .asPlaced)
        let asPlaced = PaintPlan.asPlaced(
            regions: drawn.map { d in
                let r = d.normalizedRect
                return (d.id, PointRect(minX: Double(r.minX), minY: Double(r.minY),
                                        maxX: Double(r.maxX), maxY: Double(r.maxY)))
            },
            widthSixtyFourths: Int(Self.width) * 64, heightSixtyFourths: Int(Self.height) * 64)
        #expect(on == off)
        #expect(on.boxes == asPlaced.boxes)
        #expect(on.boxes.allSatisfy { !$0.bandMade && !$0.inkEnlargedCovered && !$0.inkEnlargedToCap })
        // Under the run's source a box drawn by hand is painted as drawn: the
        // same rectangles, switch on or off, never judged.
        for switchOn in [false, true] {
            let run = try plan(switchOn, RunRecord.planSource)
            #expect(run.boxes.map(\.paint) == asPlaced.boxes.map(\.paint))
            #expect(run.boxes.map(\.inner) == asPlaced.boxes.map(\.inner))
            #expect(run.boxes.allSatisfy { $0.asDrawn && !$0.inkCheckable && !$0.bandMade })
        }
    }

    // MARK: - The check where growth runs

    @Test("At the switch's policy each box paints the plan's rectangle, and the box the check widens covers its ink")
    func switchPaintsThePlan() async throws {
        let run = try await Self.run(source: .switchPolicy, inputsFor: [0, 1, 2])
        #expect(run.result.inkVerdicts[0] == .escaped)
        #expect(run.result.inkVerdicts[1] == .clear)
        #expect(run.result.inkVerdicts[2] == .clear)
        #expect(run.result.inkVerdicts[3] == nil, "a hand-drawn box is never checked")
        // The tight, the merged and the hand-drawn box: exactly the plan's rectangle.
        for i in 1...3 { #expect(try run.reported(i) == run.projection(i), "box \(i)") }
        // The widened box: larger than placed, to the right only, over all of its bar.
        let widened = try run.reported(0), placed = try run.projection(0)
        #expect(widened.maxX > placed.maxX)
        #expect(widened.minX == placed.minX && widened.minY == placed.minY && widened.maxY == placed.maxY)
        #expect(run.bitmap.misses(Self.pixels(Self.bars[0]), level: 0) == 0)
        // A picture page has no text layer to drop, so widening gives it no reason.
        #expect(run.result.fallbackReason == nil, "a picture page is given no fallback reason")
        #expect(run.result.pageOutput.textLayerEntries == nil)
    }

    @Test("A Searchable page drops its text layer when a box on it is widened, and only then")
    func searchablePageDropsItsTextLayerWhenABoxIsWidened() async throws {
        let mode = PipelineMode.searchableRedaction
        let run = try await Self.run(mode: mode, source: .switchPolicy, inputsFor: [0, 1, 2])
        // Its page is written as a picture, for the new reason.
        #expect(run.result.fallbackReason == .inkEscapesBox)
        #expect(run.result.pageOutput.textLayerEntries == nil)
        // The drop clears every field the writer reads, its laid-out lines
        // too; the same page as placed keeps them, so the drop is what clears them.
        let asPlaced = try await Self.run(mode: mode, source: .asPlaced, inputsFor: [0, 1, 2])
        #expect(asPlaced.result.pageOutput.hiddenTextLines != nil, "the page as placed has hidden text laid out")
        #expect(run.result.pageOutput.hiddenTextLines == nil, "the widened page writes no hidden text lines")
        // At "as placed" the check's inputs, handed in, change nothing.
        #expect(asPlaced.result.fallbackReason == nil)
        #expect((asPlaced.result.pageOutput.textLayerEntries?.count ?? 0) > 0)
        // Nothing to read for the boxes: the page keeps what it has as placed.
        let bare = try await Self.run(mode: mode, source: .switchPolicy, inputsFor: [])
        let placed = try await Self.run(mode: mode, source: .asPlaced, inputsFor: [])
        #expect(bare.result.fallbackReason == placed.result.fallbackReason)
        #expect(bare.result.fallbackReason != .inkEscapesBox)
        // No box the plan marks checkable: none is widened.
        let picture = try await Self.run(mode: mode, source: .switchPolicy, inputsFor: [0, 1, 2], uncheckable: [0, 1, 2])
        #expect(picture.result.fallbackReason != .inkEscapesBox)
    }

    @Test("A box the check has nothing to read for paints as at \"as placed\", growth and all, marked not judged")
    func noInputsPaintsAsPlaced() async throws {
        let bare = try await Self.run(source: .switchPolicy, inputsFor: [])
        let placed = try await Self.run(source: .asPlaced, inputsFor: [])
        for i in 0...3 { #expect(try bare.reported(i) == placed.reported(i), "box \(i)") }
        #expect(bare.result.inkVerdicts == [0: .indeterminate, 1: .indeterminate, 2: .indeterminate])
    }

    @Test("A box the plan does not mark checkable, as one placed from the page's picture, is never judged and paints as at \"as placed\"")
    func uncheckableBoxNeverJudged() async throws {
        let picture = try await Self.run(source: .switchPolicy, inputsFor: [0, 1, 2], uncheckable: [0, 1, 2])
        let placed = try await Self.run(source: .asPlaced, inputsFor: [])
        #expect(picture.result.inkVerdicts.isEmpty, "\(picture.result.inkVerdicts)")
        for i in 0...3 { #expect(try picture.reported(i) == placed.reported(i), "box \(i)") }
        // The same page with its Search boxes checkable: box 0 is judged and widened.
        let typed = try await Self.run(source: .switchPolicy, inputsFor: [0, 1, 2])
        #expect(typed.result.inkVerdicts[0] == .escaped)
    }

    @Test("At \"as placed\" the check never runs, even with its inputs handed in")
    func asPlacedNeverChecks() async throws {
        let handed = try await Self.run(source: .asPlaced, inputsFor: [0, 1, 2])
        let bare = try await Self.run(source: .asPlaced, inputsFor: [])
        #expect(handed.result.inkVerdicts.isEmpty)
        for i in 0...3 { #expect(try handed.reported(i) == bare.reported(i), "box \(i)") }
    }

    // MARK: - A judged box never paints less than as placed

    /// Letters 6 pt wide with 1 pt between them, from `x0` to `x1` on rows
    /// 40-48 pt, each tied to the next by a 1 pt bridge at its top and its
    /// bottom by turns: one piece of ink that no straight run follows far.
    static func letters(_ x0: CGFloat, _ x1: CGFloat) -> [CGRect] {
        var out: [CGRect] = [], x = x0, i = 0
        while x < x1 {
            let right = min(x + 6, x1)
            out.append(CGRect(x: x, y: 40, width: right - x, height: 8))
            if right + 1 < x1 { out.append(CGRect(x: right, y: i % 2 == 0 ? 47 : 40, width: 1, height: 1)) }
            x = right + 1
            i += 1
        }
        return out
    }

    /// One Search box at 36-58 pt across a 12 pt line, whose ink to the right
    /// sets what the check reads. At 300 dpi the box is painted to pixel
    /// 248, the 8 px block line that encloses 58 pt; its margin's edge, where
    /// growth starts, is pixel 243. A bar inside the box; a bar to 60.2 pt,
    /// 3 px past the paint (inside the 1 pt allowance, 4.17 px);
    /// a bar 12 pt past; letters 62 pt past (past the 24 pt cap); a bar that
    /// only starts at the box's right edge (under 1 % of the box is ink).
    /// Growth at "as placed" follows the ink that crosses the edge up to 3 pt
    /// out, so on the residual and the absent page the judged rectangle
    /// alone would paint less.
    static let judgedPages: [(verdict: InkCheck.Verdict, ink: [CGRect])] = [
        (.clear, [CGRect(x: 40, y: 40, width: 14, height: 8)]),
        (.residual, [CGRect(x: 40, y: 40, width: 20.2, height: 8)]),
        (.escaped, [CGRect(x: 40, y: 40, width: 30, height: 8)]),
        (.pastCap, letters(40, 120)),
        (.absent, [CGRect(x: 57.9, y: 40, width: 30, height: 8)]),
    ]

    @Test("A judged box paints at least its \"as placed\" paint, growth included, for each verdict",
          arguments: judgedPages.map(\.verdict))
    func judgedBoxKeepsTheAsPlacedPaint(verdict: InkCheck.Verdict) async throws {
        let ink = try #require(Self.judgedPages.first { $0.verdict == verdict }).ink
        let box: Box = (CGRect(x: 36, y: 38, width: 22, height: 12), [CGRect(x: 36, y: 38, width: 22, height: 12)], true)
        let judged = try await Self.run(mode: .secureRasterization, source: .switchPolicy, inputsFor: [0], bars: ink, boxes: [box])
        let placed = try await Self.run(mode: .secureRasterization, source: .asPlaced, inputsFor: [], bars: ink, boxes: [box])
        #expect(judged.result.inkVerdicts[0] == verdict)
        let j = try judged.reported(0), a = try placed.reported(0)
        #expect(j.minX <= a.minX && j.minY <= a.minY && j.maxX >= a.maxX && j.maxY >= a.maxY,
                "judged \(j) does not hold as placed \(a)")
        // The pixels the page as placed fills are filled on the judged page too.
        #expect(judged.bitmap.misses(a, level: 0) == 0)
        if verdict == .residual || verdict == .absent {
            #expect(a != (try placed.projection(0)), "growth reaches past the box on this page")
        }
    }

    @Test("A judged box under the switch's policy, shown at one quality and run at another: its paint holds what was shown",
          arguments: zip([300, 150], [150, 300]))
    func judgedBoxHoldsWhatWasShown(shown: Int, ran: Int) async throws {
        let box = Self.boxes[1]
        let judged = try await Self.run(mode: .secureRasterization, source: .switchPolicy, inputsFor: [0], boxes: [box], dpi: ran, shownDPI: shown)
        let verdict = try #require(judged.result.inkVerdicts[0], "the box is judged")
        #expect(verdict != .indeterminate)
        let carried = try #require(PageRasterizer.shownFill(box: judged.plan.boxes[0], regions: judged.regions,
                                                            raster: judged.raster, shownDPI: shown))
        let painted = try judged.reported(0)
        #expect(painted.joined(with: carried) == painted, "judged \(painted) does not hold the shown \(carried)")
        #expect(judged.bitmap.misses(carried, level: 0) == 0)
        let plain = try await Self.run(mode: .secureRasterization, source: .switchPolicy, inputsFor: [0], boxes: [box], dpi: ran)
        let alone = try plain.reported(0)
        if shown < ran {
            // Shown at the lower quality, the same box run with nothing shown
            // falls short of it: the join is what holds it.
            #expect(alone.joined(with: carried) != alone, "precondition: \(alone) alone does not hold \(carried)")
        } else {
            // On this page 150's pixels nest in 300's, so run at 150 the box
            // already holds what 300 showed: the join changes nothing, and
            // this argument cannot see it. The paper's case as written.
            #expect(alone == painted, "the grids nest: the join changes nothing")
        }
    }

    /// One Search box at 36-58 pt across rows 38-50 pt, held above by a line
    /// at its own top (a line whose letters reach into the box sets the limit
    /// there), with ink inside it and a detached mark above it, rows 50.2 to
    /// 53.2 pt. At 300 dpi the held edge is pixel 208, "as placed" starts its
    /// growth at pixel 210 (the top rounded up, plus one), and the box's
    /// block paints to 216: the mark's lowest row, 209, lies between the two
    /// edges, so only growth from where "as placed" starts reaches it.
    static let markAbove = [CGRect(x: 40, y: 40, width: 14, height: 8), CGRect(x: 44, y: 50.2, width: 4, height: 3)]

    @Test("A box held by a limit above still paints its \"as placed\" growth: a detached mark above it is covered, judged or not",
          arguments: [true, false])
    func limitedSideKeepsTheAsPlacedGrowth(judged: Bool) async throws {
        let box: Box = (CGRect(x: 36, y: 38, width: 22, height: 12), [CGRect(x: 36, y: 38, width: 22, height: 12)], true)
        let held = try await Self.run(mode: .secureRasterization, source: .switchPolicy, inputsFor: judged ? [0] : [], bars: Self.markAbove,
                                                                  boxes: [box], limitAbove: 50)
        let placed = try await Self.run(mode: .secureRasterization, source: .asPlaced, inputsFor: [], bars: Self.markAbove, boxes: [box])
        #expect((held.result.inkVerdicts[0] != .indeterminate) == judged, "\(held.result.inkVerdicts)")
        let a = try placed.reported(0)
        #expect(a.maxY > (try placed.projection(0)).maxY, "growth at \"as placed\" reaches the mark: \(a)")
        #expect(held.bitmap.misses(a, level: 0) == 0, "the pixels \"as placed\" fills are filled with the limit too")
    }

    /// One Search region at 36-58 pt from 20 pt to 30.470703125 pt, a top
    /// that is no whole sixty-fourth: its own "as placed" box rounds it up to
    /// 1951/64 pt, 127.02 px at 300 dpi, so today's paint reaches row 129
    /// (that edge, plus one) while the region's fill stops at 128. Its box
    /// holds that rectangle and is held above at its own top, 1951/64 pt:
    /// the margin is held at row 127 and the block line is 128, so the box
    /// alone paints to 128 and leaves row 128, which today paints. A bar
    /// 0.18 pt tall lies in that row, touching neither 127 nor 129, so no
    /// growth reaches it; ink inside the box below.
    static let roundedTop: CGFloat = 1950.125 / 64
    static let barInTheRow = [CGRect(x: 40, y: 22, width: 14, height: 6), CGRect(x: 44, y: 30.75, width: 4, height: 0.18)]

    @Test("A box held at a top today's paint rounds up past a pixel line still paints every pixel today paints, judged or not",
          arguments: [true, false])
    func limitedSideKeepsTodaysPaintedRow(judged: Bool) async throws {
        let region = CGRect(x: 36, y: 20, width: 22, height: Self.roundedTop - 20)
        let held64: CGFloat = 1951 / 64
        let box: Box = (CGRect(x: 36, y: 20, width: 22, height: held64 - 20), [region], true)
        let held = try await Self.run(mode: .secureRasterization, source: .switchPolicy, inputsFor: judged ? [0] : [], bars: Self.barInTheRow,
                                                                  boxes: [box], limitAbove: held64)
        let placed = try await Self.run(mode: .secureRasterization, source: .asPlaced, inputsFor: [], bars: Self.barInTheRow, boxes: [box])
        #expect((held.result.inkVerdicts[0] != .indeterminate) == judged, "\(held.result.inkVerdicts)")
        let a = try placed.reported(0)
        #expect(a.maxY == 129, "today's paint reaches row 129: \(a)")
        // The box alone, held at its top, stops a row short of today's paint.
        #expect((try held.projection(0)).maxY == 128, "precondition: the held box alone paints to 128")
        #expect(held.bitmap.misses(a, level: 0) == 0, "the pixels today fills are filled with the limit too")
        #expect(held.bitmap.misses(PixelPlan.PixelRect(minX: 183, minY: 128, maxX: 200, maxY: 129), level: 0) == 0,
                "the bar in row 128 is covered")
    }

    @Test("A judged box keeps today's growth in its floor until the differential count passes")
    func judgedBoxKeepsGrowthForNow() {
        #expect(PageRasterizer.judgedBoxKeepsGrowth)
    }

    // MARK: - The record carries the verdicts

    @Test("The record carries each judged box's verdict, and a box the check widened or whose ink ran past the cap is in its list",
          arguments: judgedPages.map(\.verdict))
    func recordCarriesTheVerdicts(verdict: InkCheck.Verdict) async throws {
        let ink = try #require(Self.judgedPages.first { $0.verdict == verdict }).ink
        let box: Box = (CGRect(x: 36, y: 38, width: 22, height: 12), [CGRect(x: 36, y: 38, width: 22, height: 12)], true)
        let judged = try await Self.run(mode: .secureRasterization, source: .switchPolicy, inputsFor: [0], bars: ink, boxes: [box])
        var produced = RunRecord.Produced()
        produced.record(judged.result, pageIndex: 3)
        let position = RunRecord.BoxPosition(pageIndex: 3, box: 0)
        #expect(produced.inkVerdicts == [position: verdict])
        #expect(produced.boxesWidenedForInk == (verdict == .escaped ? [position] : []))
        #expect(produced.boxesWithInkPastTheCap == (verdict == .pastCap ? [position] : []))
    }

    @Test("At \"as placed\" the record carries no verdict and both lists are empty")
    func recordCarriesNoVerdictAsPlaced() async throws {
        let placed = try await Self.run(mode: .secureRasterization, source: .asPlaced, inputsFor: [0, 1, 2])
        var produced = RunRecord.Produced()
        produced.record(placed.result, pageIndex: 0)
        #expect(produced.inkVerdicts.isEmpty)
        #expect(produced.boxesWidenedForInk.isEmpty && produced.boxesWithInkPastTheCap.isEmpty)
    }
}
