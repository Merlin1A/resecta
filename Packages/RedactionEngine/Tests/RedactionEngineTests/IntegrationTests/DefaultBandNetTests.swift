import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionCore
@testable import RedactionEngine

// A box painted with its default band, from 38 to 180 pt along a 12 pt line,
// whose line margin stops at 62 pt. The producer reads the page's picture
// before any fill: ink in the band that its line margin does not hold
// withdraws the band, and the box is painted with its line margin.

@Suite("The default band's net on the page's picture")
struct DefaultBandNetTests {
    typealias S = PlanSwitchTests

    static let regionRect = CGRect(x: 40, y: 38, width: 20, height: 12)
    static let bandRect = CGRect(x: 38, y: 37, width: 142, height: 14)
    static let marginRect = CGRect(x: 38, y: 37, width: 24, height: 14)

    static func box(_ id: UUID, paint: CGRect, width: DefaultWidth) -> PaintedBox {
        PaintedBox(regionIDs: [id], inner: S.rect64(regionRect), paint: S.rect64(paint), tight: S.rect64(regionRect),
                   limitAbove: nil, limitBelow: nil, exposure: GeometryPolicy.release.asPlaced.exposure,
                   treatment: .notAsked, bandMade: width == .taken, inkEnlargedCovered: false,
                   inkEnlargedToCap: false, asDrawn: false, defaultWidth: width)
    }

    struct Painted {
        let result: RasterizeResult
        let reported: PixelPlan.PixelRect
        let band: PixelPlan.PixelRect
        let margin: PixelPlan.PixelRect
        /// The box's fill as the editor's kept plan draws it, and as the plan
        /// makes it, in the fill bitmap's frame (origin bottom-left).
        let shownFill: CGRect
        let bandFill: CGRect
    }

    static func run(marks: [CGRect]) async throws -> Painted {
        let doc = try #require(PDFDocument(data: S.pdf(bars: marks)))
        defer { withExtendedLifetime(doc) {} }
        let page = try #require(doc.page(at: 0))
        let id = UUID()
        let region = RedactionRegion(id: id, normalizedRect: S.share(regionRect), source: .manual)
        let banded = box(id, paint: bandRect, width: .taken)
        let lineMargin = box(id, paint: marginRect, width: .notTaken(.inkInSlot))
        let plan = PaintPlan(widthSixtyFourths: Int(S.width) * 64, heightSixtyFourths: Int(S.height) * 64,
                             boxes: [banded])
        var data = PDFPageData(
            page: page, pageIndex: 0, regions: [region], fillColor: .black, targetDPI: S.dpi,
            pipelineMode: .secureRasterization, rotation: page.rotation,
            cropBoxBounds: page.bounds(for: .cropBox), cgPage: page.pageRef, hasText: true,
            confirmedPage: RunRecord.Page(pageIndex: 0, regions: [RunRecord.DrawnRegion(region: region)], plan: plan,
                                          defaultFallbacks: [0: lineMargin]))
        data.planSource = .switchPolicy
        let result = try await PageRasterizer().rasterize(data, dpiCap: S.dpi)
        let raster = try #require(PixelPlan.Raster(widthSixtyFourths: plan.widthSixtyFourths,
                                                   heightSixtyFourths: plan.heightSixtyFourths, dpi: S.dpi))
        func projected(_ b: PaintedBox) throws -> PixelPlan.PixelRect {
            try #require(PixelPlan.project(inner: b.inner, paint: b.paint, limitAbove: b.limitAbove,
                                           limitBelow: b.limitBelow, raster: raster)).painted
        }
        let p = try #require(result.paintedBoxes[0])
        let cropBox = page.bounds(for: .cropBox).size
        let shown = DrawnPlan.boxFills(plan: DrawnPlan.shown(plan, fallbacks: [0: lineMargin]), regions: [region],
                                       cropBox: cropBox, rotation: page.rotation, dpi: S.dpi)
        let made = DrawnPlan.boxFills(plan: plan, regions: [region], cropBox: cropBox, rotation: page.rotation,
                                      dpi: S.dpi)
        return Painted(result: result,
                       reported: PixelPlan.PixelRect(minX: p.firstColumn, minY: p.firstRowFromBottom,
                                                     maxX: p.firstColumn + p.columns, maxY: p.firstRowFromBottom + p.rows),
                       band: try projected(banded), margin: try projected(lineMargin),
                       shownFill: try #require(shown.first?.first), bandFill: try #require(made.first?.first))
    }

    /// The pixels of `rect` (fill bitmap frame, origin bottom-left) that the
    /// run's output does not fill black.
    static func unpainted(_ rect: CGRect, in image: CGImage) -> Int {
        let w = image.width, h = image.height
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        buffer.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        let cut = rect.integral.intersection(CGRect(x: 0, y: 0, width: w, height: h))
        var bare = 0
        for y in Int(cut.minY)..<Int(cut.maxY) {
            let row = h - 1 - y // memory rows run from the top
            for x in Int(cut.minX)..<Int(cut.maxX) where buffer[(row * w + x) * 4] >= 64 { bare += 1 }
        }
        return bare
    }

    @Test("A blank slot keeps the default band")
    func blankSlotKeepsTheBand() async throws {
        let painted = try await Self.run(marks: [CGRect(x: 44, y: 41, width: 12, height: 6)])
        #expect(painted.result.defaultBandsWithdrawn.isEmpty)
        #expect(painted.reported == painted.band)
    }

    @Test("A mark in the slot the page's painting did not place withdraws the band: the box is painted with its line margin")
    func markInTheSlotWithdrawsTheBand() async throws {
        let painted = try await Self.run(marks: [CGRect(x: 44, y: 41, width: 12, height: 6),
                                                CGRect(x: 120, y: 42, width: 2, height: 4)])
        #expect(painted.result.defaultBandsWithdrawn == [0])
        #expect(painted.reported == painted.margin)
        var produced = RunRecord.Produced()
        produced.record(painted.result, pageIndex: 2)
        #expect(produced.defaultBandsWithdrawn == [RunRecord.BoxPosition(pageIndex: 2, box: 0)])
    }

    #if DEBUG
    @Test("The record's screen read-out gives each box the rectangle the producer reports, and what became of its band")
    func screenPaintReadsTheReport() async throws {
        let blank = [CGRect(x: 44, y: 41, width: 12, height: 6)]
        for marks in [blank, blank + [CGRect(x: 120, y: 42, width: 2, height: 4)]] {
            let painted = try await Self.run(marks: marks)
            var produced = RunRecord.Produced()
            produced.record(painted.result, pageIndex: 2)
            let r = painted.reported
            // The page's plan as confirmed: its one box with the given default width, or no plan at all.
            func read(_ width: DefaultWidth?, page: Int = 2) -> [RunRecord.ScreenPaint] {
                let plan = width.map {
                    PaintPlan(widthSixtyFourths: Int(S.width) * 64, heightSixtyFourths: Int(S.height) * 64,
                              boxes: [Self.box(UUID(), paint: Self.bandRect, width: $0)])
                }
                let confirmed = RunRecord.Page(pageIndex: 2, regions: [], plan: plan, defaultFallbacks: [:])
                return RunRecord(confirmed: RunRecord.Confirmed(fillColor: .black, exportDPI: S.dpi, pages: [confirmed]),
                                 produced: produced).screenPaint(onPage: page)
            }
            func paint(_ band: RunRecord.ScreenPaint.Band) -> [RunRecord.ScreenPaint] {
                [RunRecord.ScreenPaint(box: 0, firstColumn: r.minX, firstRowFromBottom: r.minY, columns: r.maxX - r.minX,
                                       rows: r.maxY - r.minY, band: band)]
            }
            if marks.count == 2 {
                #expect(read(.taken) == paint(.withdrawn))
            } else {
                #expect(read(.taken) == paint(.kept))
                #expect(read(.notAsked) == paint(.noBand))
                #expect(read(.notTaken(.inkInSlot)) == paint(.noBand))
                #expect(read(nil) == paint(.noBand))
            }
            #expect(read(.taken, page: 1).isEmpty)
        }
    }
    #endif

    @Test("The box check judges a withdrawn box by the line margin the record made with its plan, and any other by its band")
    func boxCheckReadsTheWithdrawal() throws {
        let id = UUID()
        let banded = Self.box(id, paint: Self.bandRect, width: .taken)
        let lineMargin = Self.box(id, paint: Self.marginRect, width: .notTaken(.inkInSlot))
        let plan = PaintPlan(widthSixtyFourths: Int(S.width) * 64, heightSixtyFourths: Int(S.height) * 64,
                             boxes: [banded])
        let page = RunRecord.Page(pageIndex: 0, regions: [], plan: plan, defaultFallbacks: [0: lineMargin])
        var produced = RunRecord.Produced()
        let kept = RunRecord(confirmed: RunRecord.Confirmed(fillColor: .black, exportDPI: S.dpi, pages: [page]),
                             produced: produced)
        #expect(try #require(BoxCheckInput(record: kept)).pages[0].boxes == [banded])
        produced.defaultBandsWithdrawn = [RunRecord.BoxPosition(pageIndex: 0, box: 0)]
        let withdrawn = RunRecord(confirmed: RunRecord.Confirmed(fillColor: .black, exportDPI: S.dpi, pages: [page]),
                                  produced: produced)
        #expect(try #require(BoxCheckInput(record: withdrawn)).pages[0].boxes == [lineMargin])
    }

    @Test("What the editor shows of a box painted with its default band is painted, the band withdrawn or not",
          arguments: [false, true])
    func shownBandIsPainted(markInSlot: Bool) async throws {
        var marks = [CGRect(x: 44, y: 41, width: 12, height: 6)]
        if markInSlot { marks.append(CGRect(x: 120, y: 42, width: 2, height: 4)) }
        let painted = try await Self.run(marks: marks)
        let image = painted.result.pageOutput.image
        #expect(painted.result.defaultBandsWithdrawn == (markInSlot ? [0] : []))
        #expect(!painted.shownFill.isEmpty)
        #expect(Self.unpainted(painted.shownFill, in: image) == 0, "every pixel the editor shows is filled")
        if markInSlot {
            // The case means something: the band as made is not all painted,
            // so a kept plan drawing it would show more than the run fills.
            #expect(Self.unpainted(painted.bandFill, in: image) > 0)
        }
    }
}
