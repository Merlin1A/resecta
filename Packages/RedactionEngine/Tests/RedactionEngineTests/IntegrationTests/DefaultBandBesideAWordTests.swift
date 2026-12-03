import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import RedactionCore
@testable import RedactionEngine

// A Search box on the first word of a typed line with a wide gap, the setting
// off, carried through the run's record as the run makes it: the plan is made
// from the page's read, the producer's net reads the page's picture before any
// fill, and the page is rasterised at 300 dpi. The plan paints the box with
// its default band, along the gap to a stop short of the line's next word.
// Kept, the band's fill leaves that word's ink all in the output. Where the
// line above's descenders lie in the band's paint above the rows the box's own
// line takes (outside every word's box the band reads), the net withdraws the
// band, and the descenders are all in the output.

@Suite("The default band beside another word's ink, through the run")
struct DefaultBandBesideAWordTests {
    static let dpi = 300

    /// A word typed at a place on the page, in points from its bottom left.
    struct Word {
        let text: String
        let x: CGFloat
        let y: CGFloat
    }

    /// The box's line: "Alpha" at the column's start, "Bravo" past a wide gap.
    static let line = [Word(text: "Alpha", x: 72, y: 700), Word(text: "Bravo", x: 300, y: 700)]
    /// Four lines below it that give the page its column.
    static let column = MatchCharactersTests.paragraph.enumerated().map { index, text in
        Word(text: text, x: 72, y: 687 - CGFloat(index) * 13)
    }
    /// The line above, one word over the gap: its descenders reach down into the
    /// band's paint, but not into the rows the box's own line takes, its block
    /// edge included. Measured at 300 dpi: the line's rows end at row 2964, the
    /// band's paint at 2970, and these descenders start at 2967.
    static let above = [Word(text: "gypsy", x: 180, y: 714.5)]

    /// A US Letter page with `words` typed in Times New Roman 11 pt.
    static func pdf(_ words: [Word]) throws -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        let font = CTFontCreateWithName("Times New Roman" as CFString, 11, nil)
        for word in words {
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: word.text, attributes: [kCTFontAttributeName as NSAttributedString.Key: font]))
            context.textPosition = CGPoint(x: word.x, y: word.y)
            CTLineDraw(line, context)
        }
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    /// An image's pixels, read in the fill bitmap's frame (origin bottom left).
    struct Pixels {
        let width: Int
        let height: Int
        let bytes: [UInt8]

        init(_ image: CGImage) {
            width = image.width
            height = image.height
            var buffer = [UInt8](repeating: 0, count: image.width * image.height * 4)
            buffer.withUnsafeMutableBytes { raw in
                let ctx = CGContext(data: raw.baseAddress, width: image.width, height: image.height,
                                    bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            bytes = buffer
        }

        /// The offset of the pixel at (x, y); memory rows run from the top.
        func offset(_ x: Int, _ y: Int) -> Int { ((height - 1 - y) * width + x) * 4 }

        /// Each pixel of `rect` on the image.
        func points(_ rect: PixelPlan.PixelRect) -> [(Int, Int)] {
            let x0 = max(0, rect.minX), x1 = min(width, rect.maxX)
            let y0 = max(0, rect.minY), y1 = min(height, rect.maxY)
            guard x0 < x1, y0 < y1 else { return [] }
            return (y0..<y1).flatMap { y in (x0..<x1).map { x in (x, y) } }
        }
    }

    /// The pixels of `rect` darker than mid grey: ink on a white page.
    static func inked(_ rect: PixelPlan.PixelRect, _ image: Pixels) -> Int {
        image.points(rect).filter { image.bytes[image.offset($0.0, $0.1)] < 128 }.count
    }

    /// The pixels of `rect` that are not the white page: any trace of ink.
    static func marked(_ rect: PixelPlan.PixelRect, _ image: Pixels) -> Int {
        image.points(rect).filter { image.bytes[image.offset($0.0, $0.1)] < 255 }.count
    }

    /// The pixels of `rect` that differ between two images of one size.
    static func differing(_ rect: PixelPlan.PixelRect, _ a: Pixels, _ b: Pixels) -> Int {
        a.points(rect).filter { x, y in
            let o = a.offset(x, y)
            return a.bytes[o..<(o + 4)] != b.bytes[o..<(o + 4)]
        }.count
    }

    struct Run {
        /// The run's output, and the same page through the producer with no box.
        let output: Pixels
        let clean: Pixels
        let withdrawn: Set<Int>
        let box: PaintedBox
        /// The box's paint with its band, and with its line margin, as the
        /// producer projects them; and the rectangle it reports it filled.
        let band: PixelPlan.PixelRect
        let margin: PixelPlan.PixelRect
        let reported: PixelPlan.PixelRect
        /// The box's own line alone, its inner with no margin, as the producer
        /// projects it: the rows a net held to the line's height would read.
        let ownLine: PixelPlan.PixelRect
        /// The next word's box, in whole pixels.
        let next: PixelPlan.PixelRect
    }

    /// "Alpha" found by Search and carried through the record with the page's
    /// read, the setting off, then rasterised with the plan the record made.
    static func run(_ words: [Word]) async throws -> Run {
        let data = try pdf(words)
        let document = try #require(PDFDocument(data: data))
        defer { withExtendedLifetime(document) {} }
        let page = try #require(document.page(at: 0))
        let found = try await MatchCharactersTests.results(.text("Alpha", options: SearchOptions()), in: document)
        try #require(found.count == 1)
        let regions = found.map { RedactionRegion(placing: $0) }
        let read = try await RunRecordPageReadTests.read(data)
        let cropBox = page.bounds(for: .cropBox)
        let confirmed = RunRecord.Page(pageIndex: 0, regions: regions.map(RunRecord.DrawnRegion.init(region:)),
                                       cropBox: cropBox.size, rotation: page.rotation, switchOn: false, read: read)
        let plan = try #require(confirmed.plan)
        try #require(plan.boxes.count == 1)
        let box = plan.boxes[0]
        let fallback = try #require(confirmed.defaultFallbacks[0], "the box is painted with its default band")
        var pageData = PDFPageData(
            page: page, pageIndex: 0, regions: regions, fillColor: .black, targetDPI: 300,
            pipelineMode: .secureRasterization, rotation: page.rotation, cropBoxBounds: cropBox,
            cgPage: page.pageRef, hasText: true, confirmedPage: confirmed)
        pageData.planSource = RunRecord.planSource
        let result = try await PageRasterizer().rasterize(pageData, dpiCap: 300)
        let bare = PDFPageData(
            page: page, pageIndex: 0, regions: [], fillColor: .black, targetDPI: 300,
            pipelineMode: .secureRasterization, rotation: page.rotation, cropBoxBounds: cropBox,
            cgPage: page.pageRef, hasText: true)
        let clean = try await PageRasterizer().rasterize(bare, dpiCap: 300)
        let raster = try #require(PixelPlan.Raster(widthSixtyFourths: plan.widthSixtyFourths,
                                                   heightSixtyFourths: plan.heightSixtyFourths, dpi: dpi))
        func projected(_ b: PaintedBox) throws -> PixelPlan.PixelRect {
            try #require(PixelPlan.project(inner: b.inner, paint: b.paint, limitAbove: b.limitAbove,
                                           limitBelow: b.limitBelow, raster: raster)).painted
        }
        let p = try #require(result.paintedBoxes[0])
        let bravo = try #require(document.findString("Bravo", withOptions: []).first).bounds(for: page)
        let s = CGFloat(dpi) / 72
        return Run(output: Pixels(result.pageOutput.image), clean: Pixels(clean.pageOutput.image),
                   withdrawn: result.defaultBandsWithdrawn, box: box,
                   band: try projected(box), margin: try projected(fallback),
                   reported: PixelPlan.PixelRect(minX: p.firstColumn, minY: p.firstRowFromBottom,
                                                 maxX: p.firstColumn + p.columns, maxY: p.firstRowFromBottom + p.rows),
                   ownLine: try #require(PixelPlan.project(inner: box.inner, paint: box.inner,
                                                           limitAbove: box.limitAbove, limitBelow: box.limitBelow,
                                                           raster: raster)).painted,
                   next: PixelPlan.PixelRect(minX: Int((bravo.minX * s).rounded(.down)),
                                             minY: Int((bravo.minY * s).rounded(.down)),
                                             maxX: Int((bravo.maxX * s).rounded(.up)),
                                             maxY: Int((bravo.maxY * s).rounded(.up))))
    }

    @Test("Kept: a Search box before a wide gap, the setting off: the band is kept along the gap, and the next word's ink is all in the output")
    func keptBandLeavesTheNextWordsInk() async throws {
        let run = try await Self.run(Self.line + Self.column)
        // The case means something: the plan took the band, it reaches along
        // the gap well past the line margin, and the next word has ink.
        try #require(run.box.defaultWidth == .taken)
        try #require(run.band.maxX > run.margin.maxX + Self.dpi / 2, "the band reaches along the gap")
        try #require(Self.inked(run.next, run.clean) > 0, "the next word has ink")
        #expect(run.withdrawn.isEmpty, "the band is kept")
        #expect(run.reported.maxX >= run.band.maxX, "the fill reaches the band's end")
        #expect(Self.differing(run.next, run.output, run.clean) == 0, "the next word's ink is all in the output")
    }

    @Test("Withdrawn: the line above's descenders lie in the band's paint, outside every word's box the band reads: the net withdraws the band, and the descenders are all in the output")
    func descendersInTheBandsPaintWithdrawIt() async throws {
        let run = try await Self.run(Self.above + Self.line + Self.column)
        // The case means something: the plan took the band (no word's box
        // lies in it), and the page shows ink in the band's paint past the
        // line margin, above the rows the box's own line takes and none in
        // those rows: a net that reads the band's whole paint sees it, and a
        // net held to the line's height does not.
        try #require(run.box.defaultWidth == .taken)
        let slot = PixelPlan.PixelRect(minX: run.margin.maxX, minY: run.band.minY,
                                       maxX: run.band.maxX, maxY: run.band.maxY)
        let lineRows = PixelPlan.PixelRect(minX: run.margin.maxX, minY: run.band.minY,
                                           maxX: run.band.maxX, maxY: run.ownLine.maxY)
        let aboveLine = PixelPlan.PixelRect(minX: run.margin.maxX, minY: run.ownLine.maxY,
                                            maxX: run.band.maxX, maxY: run.band.maxY)
        try #require(Self.marked(lineRows, run.clean) == 0, "no ink in the rows the box's own line takes")
        try #require(Self.inked(aboveLine, run.clean) > 0,
                     "the descenders reach into the band's paint above those rows")
        #expect(run.withdrawn == [0], "the band is withdrawn")
        #expect(run.reported.maxX == run.margin.maxX, "the box is filled with its line margin")
        #expect(Self.differing(slot, run.output, run.clean) == 0, "the descenders' ink is all in the output")
    }
}
