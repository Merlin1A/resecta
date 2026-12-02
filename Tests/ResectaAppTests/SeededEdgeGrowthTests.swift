import Testing
import Foundation
import PDFKit
import UIKit
import RedactionEngine
@testable import ResectaApp

// The facts a screen test that compares the editor with the file it makes
// stands on, held where they can be computed. The reader of a written
// page's picture size is the one the canvas read-out uses
// (`FitFlooredPDFView.pictureSize(of:)`): the run writes each page as one
// picture drawn into the page, so the picture's size in pixels says the
// quality the page was painted at.
//
// Each seeded hand box's edges are chosen so that, at its case's quality,
// the fill the run makes stands beyond the box on every side by the
// tolerance and one device pixel: five device pixels at four times fit on a
// 3x phone 402 points wide. With the pixel step missing on one side, the
// editor's fill ends under the line, where the scan reads it inside the
// line, while the file shows the growth; the growth must be large enough to
// be seen. The fill is the engine's own (`DrawnPlan`), made as the editor
// makes it. The screen test carries each seed, each picture size and the
// scan's constants as literals, and this suite reads its source for them.

@Suite("Seeded edge growth")
@MainActor
struct SeededEdgeGrowthTests {

    /// One page of `pageSize` points, with an opaque picture of `pixels`
    /// drawn over the whole page when given, as a PDF document.
    static func writtenPage(pixels: (width: Int, height: Int)?, pageSize: CGSize) throws -> PDFPage {
        var picture: CGImage?
        if let pixels {
            let bitmap = try #require(CGContext(
                data: nil, width: pixels.width, height: pixels.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            bitmap.setFillColor(gray: 0.5, alpha: 1)
            bitmap.fill(CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height))
            picture = bitmap.makeImage()
        }
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize))
        let data = renderer.pdfData { context in
            context.beginPage()
            if let picture { UIImage(cgImage: picture).draw(in: CGRect(origin: .zero, size: pageSize)) }
        }
        return try #require(PDFDocument(data: data)?.page(at: 0))
    }

    @Test("The picture size is read from a written page, and a page with no picture reads as none")
    func thePictureSizeIsReadFromAWrittenPage() throws {
        let letter = CGSize(width: 612, height: 792)
        let painted = try Self.writtenPage(pixels: (1275, 1650), pageSize: letter)
        let size = try #require(FitFlooredPDFView.pictureSize(of: painted), "the page's one picture was not read")
        #expect(size.width == 1275 && size.height == 1650, "read \(size.width) x \(size.height)")
        let blank = try Self.writtenPage(pixels: nil, pageSize: letter)
        #expect(FitFlooredPDFView.pictureSize(of: blank) == nil)
    }

    // MARK: - Every seeded edge clears the floor

    /// A seeded box: its page as stored (the crop box's size and the turn),
    /// its seed, and the qualities its cases read it at.
    struct Seeded: CustomTestStringConvertible, Sendable {
        let name: String
        let seed: String
        let cropBox: CGSize
        let rotation: Int
        let qualities: [Int]
        /// Whether the screen test carries the seed (the box beside the mark is
        /// for a case that runs only in Searchable Redaction).
        let inScreenTest: Bool
        var testDescription: String { name }

        /// The page as displayed.
        var shown: CGSize { rotation % 180 == 0 ? cropBox : CGSize(width: cropBox.height, height: cropBox.width) }
        var numbers: [Double] { seed.dropFirst("--seedHandBoxAt=".count).split(separator: ",").compactMap { Double($0) } }
        var share: CGRect { CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]) }
        var pageIndex: Int { numbers.count > 4 ? Int(numbers[4]) : 0 }
        /// The box in points of the page as displayed, from its bottom-left.
        var rect: CGRect {
            CGRect(x: share.minX * shown.width, y: share.minY * shown.height,
                   width: share.width * shown.width, height: share.height * shown.height)
        }
    }

    nonisolated static let letter = CGSize(width: 612, height: 792)

    nonisolated static let seeded = [
        Seeded(name: "the unturned page (cases 1, 2, 3, 6 and 15)",
               seed: "--seedHandBoxAt=0.403775,0.461098,0.196356,0.079003", cropBox: letter, rotation: 0,
               qualities: [150, 200, 300], inScreenTest: true),
        Seeded(name: "the page turned a quarter (case 5)",
               seed: "--seedHandBoxAt=0.497471,0.371463,0.173173,0.112037", cropBox: CGSize(width: 540, height: 684),
               rotation: 90, qualities: [150], inScreenTest: true),
        Seeded(name: "the page turned three quarters (case 10)",
               seed: "--seedHandBoxAt=0.328951,0.524275,0.175244,0.109692", cropBox: CGSize(width: 552, height: 696),
               rotation: 270, qualities: [150], inScreenTest: true),
        Seeded(name: "the second page of two (case 9)",
               seed: "--seedHandBoxAt=0.710634,0.745098,0.176094,0.082132,1", cropBox: CGSize(width: 500.3, height: 700.7),
               rotation: 0, qualities: [150], inScreenTest: true),
        Seeded(name: "the box beside the mark (case 11)",
               seed: "--seedHandBoxAt=0.311225,0.339179,0.197369,0.076162", cropBox: letter, rotation: 0,
               qualities: [150], inScreenTest: false),
    ]

    /// One device pixel, in points of a page `width` wide as displayed, at four
    /// times fit on a 3x phone 402 points wide.
    static func devicePixel(_ width: CGFloat) -> CGFloat { width / (402 * 4 * 3) }

    /// The fill the run makes before ink growth for `c`'s box at `quality`, in
    /// points of the page as displayed: the engine's own, made as the editor
    /// makes it, then turned from the raster's pixels (drawn at quality / 72
    /// from the bottom-left).
    static func fill(_ c: Seeded, quality: Int) throws -> CGRect {
        let region = RedactionRegion(id: UUID(), normalizedRect: c.share, source: .manual)
        let plan = DrawnPlan(pageIndex: c.pageIndex, regions: [region], cropBox: c.cropBox, rotation: c.rotation,
                             switchOn: false, exportDPI: quality, fillColor: .black)
        let box = try #require(plan.boxes.first, "\(c.name): the plan has no box")
        try #require(box.fill.count == 1, "\(c.name) at \(quality): the box's fill is \(box.fill)")
        let k = 72 / CGFloat(quality)
        let f = box.fill[0]
        return CGRect(x: f.minX * k, y: f.minY * k, width: f.width * k, height: f.height * k)
    }

    @Test("Every seeded edge has its fill beyond it by the tolerance and a device pixel, at each quality",
          arguments: seeded)
    func everySeededEdgeClearsTheFloor(_ c: Seeded) throws {
        let floor = 5 * Self.devicePixel(c.shown.width)
        for quality in c.qualities {
            let fill = try Self.fill(c, quality: quality)
            let r = c.rect
            let growth = [r.minX - fill.minX, r.minY - fill.minY, fill.maxX - r.maxX, fill.maxY - r.maxY]
            #expect(growth.allSatisfy { $0 >= floor },
                    "\(c.name) at \(quality): the fill \(fill) grows \(growth) past \(r); the floor is \(floor)")
        }
    }

    @Test("The mark lies wholly inside the fill of the box beside it, a point clear of the box's own rectangle")
    func theMarkLiesInTheRing() throws {
        let c = Self.seeded[4]
        let fill = try Self.fill(c, quality: 150)
        // The mark's box as PDFKit reports it (the screen test carries it, pinned by the fixtures' suite).
        let mark = CGRect(x: 312.51, y: 295.877, width: 1.668, height: 6)
        #expect(fill.contains(mark), "the mark \(mark) is not inside the fill \(fill)")
        #expect(mark.minX - c.rect.maxX >= 1.0 && mark.minY > c.rect.minY && mark.maxY < c.rect.maxY,
                "the mark \(mark) is not a point clear of the box \(c.rect) on its right")
    }

    @Test("The screen test carries each seed, each picture size, the device and the scan's constants")
    func theScreenTestCarriesTheTable() throws {
        let source = try String(contentsOf: UITestClearPageFixtureTests.screenTest, encoding: .utf8)
        for c in Self.seeded where c.inScreenTest {
            #expect(source.contains("\"\(c.seed)\""), "the screen test does not carry \(c.seed)")
        }
        // Each page's picture at each quality: ⌈S × q ÷ 4608⌉ a side, S the
        // engine's side in whole sixty-fourths of a point.
        let pages: [(CGSize, Int)] = [(Self.letter, 0), (CGSize(width: 540, height: 684), 90),
                                      (CGSize(width: 552, height: 696), 270), (CGSize(width: 500.3, height: 700.7), 0)]
        for (cropBox, rotation) in pages {
            for quality in [150, 200, 300] {
                let plan = DrawnPlan(pageIndex: 0, regions: [], cropBox: cropBox, rotation: rotation,
                                     switchOn: false, exportDPI: quality, fillColor: .black)
                let w = try #require(plan.widthSixtyFourths), h = try #require(plan.heightSixtyFourths)
                let size = "\((w * quality + 4607) / 4608)x\((h * quality + 4607) / 4608)"
                #expect(source.contains("\(quality): \"\(size)\""),
                        "the screen test does not carry \(size) for \(cropBox) turned \(rotation) at \(quality)")
            }
        }
        for constant in ["static let deviceWidth: CGFloat = 402", "static let deviceScale: CGFloat = 3",
                         "static let zoom: CGFloat = 4", "static let tolerancePixels: CGFloat = 2",
                         "static let windowMargin: CGFloat = 20",
                         "CGRect(x: 312.51, y: 295.877, width: 1.668, height: 6)"] {
            #expect(source.contains(constant), "the screen test does not carry \(constant)")
        }
    }

    /// The screen test reads each box at four times fit and more, with the scan
    /// window's 20 points round it, inside a band as wide as the 402-point
    /// window: the box must fit with a tenth to spare, which the pinch closes
    /// on. The fit is taken by width, the most it can be on these pages.
    @Test("Every seeded box the screen test reads fits the screen's width at four times fit, with a tenth to spare",
          arguments: seeded.filter(\.inScreenTest))
    func everySeededBoxFitsTheScreen(_ c: Seeded) {
        let shown = c.rect.width * 4 * 402 / c.shown.width
        #expect((402 - 2 * 20) / shown >= 1.1, "\(c.name): the box is \(shown) screen points wide at four times fit")
    }

    /// From the look's own tokens, over white paper: how far red falls past the
    /// larger of the other two channels, as a share of red's own fall.
    static func fall(_ tone: ResectaTokens.Canvas.Tone) -> Double {
        let d = [tone.red, tone.green, tone.blue].map { Double((1 - $0) * tone.alpha) }
        return (d[0] - max(d[1], d[2])) / d[0]
    }

    @Test("The scan's cut stands between the look's line and its fill, with room")
    func theScanTellsTheLineFromTheFill() throws {
        typealias Canvas = ResectaTokens.Canvas
        #expect(Self.fall(Canvas.line.tone) >= 0.30, "the line's share is \(Self.fall(Canvas.line.tone))")
        for tone in [Canvas.veil, Canvas.edge.tone, Canvas.ink, Canvas.Tone(red: 0, green: 0, blue: 0, alpha: 1)] {
            #expect(Self.fall(tone) <= 0.10, "a fill colour's share is \(Self.fall(tone))")
        }
        let support = UITestClearPageFixtureTests.screenTest.deletingLastPathComponent()
            .appendingPathComponent("Support/CanvasPixelProbe.swift")
        let probe = try String(contentsOf: support, encoding: .utf8)
        #expect(probe.contains("5 * (d.r - max(d.g, d.b)) > d.r ? .line : .fill"), "the probe's cut is not a fifth")
        let source = try String(contentsOf: UITestClearPageFixtureTests.screenTest, encoding: .utf8)
        #expect(source.contains("static let editorStep = 20") && source.contains("static let previewStep = 64"),
                "the screen test's two steps are not 20 and 64")
    }
}
