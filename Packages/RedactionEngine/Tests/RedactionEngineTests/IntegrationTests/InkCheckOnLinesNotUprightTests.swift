import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionCore
@testable import RedactionEngine

// A Search box on a line that does not run level, upright and left to right is
// judged by the run's ink check too. PDFKit places a mirrored word's box as if
// its letters hung below the baseline, so the capitals of a 24 pt word run
// about 12 pt past the box's top. With the switch off a line's direction is
// read from the words not selected, so a mirrored line that holds another word
// reads as not upright with the switch off as well as on.
//
// Each page is searched for SECRET and placed as the app places a Search
// result, carried through the run's record, and exported Secure with white
// paint through the production page loop: at the switch's policy, and as
// placed for the floor. SECRET's own ink is read from a twin page that draws
// SECRET alone with the same operators (any other word in render mode 3: no
// ink, the same advance). None of it may be left, and every pixel the export
// as placed covers must be covered at the switch's policy too: the check only
// adds paint. Turned lines were covered before the check judged them; an
// upright line is the control.

@Suite("A Search box on a line that does not run upright is judged by the ink check", .serialized)
struct InkCheckOnLinesNotUprightTests {

    struct Page: Sendable {
        let name: String
        let stream: String
        let twin: String
        let mirrored: Bool
    }

    static func line(_ tm: String, _ shown: String) -> String { "BT /F1 24 Tf \(tm) Tm \(shown) ET" }

    static func alone(_ name: String, _ tm: String, mirrored: Bool) -> Page {
        Page(name: name, stream: line(tm, "(SECRET) Tj"), twin: line(tm, "(SECRET) Tj"), mirrored: mirrored)
    }

    static let pages: [Page] = [
        alone("a mirrored word alone on its line", "-1 0 0 1 200 700", mirrored: true),
        Page(name: "a mirrored run: SECRET, then PUBLIC",
             stream: line("-1 0 0 1 400 700", "(SECRET PUBLIC) Tj"),
             twin: line("-1 0 0 1 400 700", "(SECRET) Tj 3 Tr ( PUBLIC) Tj"), mirrored: true),
        Page(name: "two mirrored runs on one line",
             stream: line("-1 0 0 1 200 700", "(SECRET) Tj") + " " + line("-1 0 0 1 340 700", "(PUBLIC) Tj"),
             twin: line("-1 0 0 1 200 700", "(SECRET) Tj") + " " + line("-1 0 0 1 340 700", "3 Tr (PUBLIC) Tj"),
             mirrored: true),
        alone("a quarter turn", "0 1 -1 0 300 300", mirrored: false),
        alone("half a turn", "-1 0 0 -1 200 700", mirrored: false),
        alone("three quarters of a turn", "0 -1 1 0 300 400", mirrored: false),
        alone("30 degrees", "0.866 0.5 -0.5 0.866 200 400", mirrored: false),
        Page(name: "upright: PUBLIC SECRET",
             stream: line("1 0 0 1 100 700", "(PUBLIC SECRET) Tj"),
             twin: line("1 0 0 1 100 700", "3 Tr (PUBLIC ) Tj 0 Tr (SECRET) Tj"), mirrored: false),
    ]

    struct Case: Sendable, CustomTestStringConvertible {
        let page: Page
        let dpi: Int
        let switchOn: Bool
        var testDescription: String { "\(page.name), \(dpi) dpi, switch \(switchOn ? "on" : "off")" }
    }

    /// The mirrored pages at both qualities, the others at 150 dpi; each with
    /// the switch off and on.
    static let cases: [Case] = pages.flatMap { page in
        (page.mirrored ? [150, 300] : [150]).flatMap { dpi in
            [false, true].map { Case(page: page, dpi: dpi, switchOn: $0) }
        }
    }

    @Test("The cases are twenty-two")
    func caseCount() {
        #expect(Self.cases.count == 22)
    }

    /// A one-page PDF, Helvetica as /F1, around a content stream.
    static func pdf(_ stream: String) -> Data {
        buildRawPDF(objects: [
            PDFObject(id: 1, content: "<< /Type /Catalog /Pages 2 0 R >>"),
            PDFObject(id: 2, content: "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
            PDFObject(id: 3, content: "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R "
                + "/Resources << /Font << /F1 5 0 R >> >> >>"),
            PDFObject(id: 4, content: "<< /Length \(stream.utf8.count) >>\nstream\n\(stream)\nendstream"),
            PDFObject(id: 5, content: "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"),
        ], rootId: 1)
    }

    /// The page drawn by Quartz in grey on white at `dpi`.
    static func render(_ data: Data, dpi: Int) throws -> CGContext {
        let provider = try #require(CGDataProvider(data: data as CFData))
        let page = try #require(CGPDFDocument(provider)?.page(at: 1))
        let box = page.getBoxRect(.cropBox)
        let s = CGFloat(dpi) / 72, w = Int((box.width * s).rounded()), h = Int((box.height * s).rounded())
        let ctx = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                         space: CGColorSpaceCreateDeviceGray(),
                                         bitmapInfo: CGImageAlphaInfo.none.rawValue))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: s, y: s)
        ctx.translateBy(x: -box.minX, y: -box.minY)
        ctx.drawPDFPage(page)
        return ctx
    }

    /// Whether the pixel at `index` (row-major from the top) is dark.
    static func dark(_ ctx: CGContext, _ index: Int) -> Bool {
        guard let data = ctx.data else { return false }
        return data.assumingMemoryBound(to: UInt8.self)[index] < 128
    }

    @Test("Each page: none of the searched word's ink is left, and the paint holds the paint as placed",
          arguments: cases)
    func each(_ c: Case) async throws {
        let data = Self.pdf(c.page.stream)
        let document = try #require(PDFDocument(data: data))
        defer { withExtendedLifetime(document) {} }
        let page = try #require(document.page(at: 0))
        var found: [SearchResult] = []
        for await result in DocumentSearcher().search(SendablePDFDocument(document),
                                                      mode: .text("SECRET", options: SearchOptions()),
                                                      progress: { _, _ in }) where result.pageIndex == 0 {
            found.append(result)
        }
        try #require(found.count == 1, "\(c): Search returns SECRET once")
        let regions = found.map { RedactionRegion(placing: $0) }
        let read = try #require(await RunRecord.PageRead.reads(of: SendablePDFDocument(document), pages: [0],
                                                               hasHiddenOCG: false)[0])
        let before = try Self.render(data, dpi: c.dpi)
        let word = try Self.render(Self.pdf(c.page.twin), dpi: c.dpi)
        try #require(word.width == before.width && word.height == before.height, "\(c): the twin's size")
        let count = before.width * before.height

        func export(_ source: PlanSource) async throws -> (covered: Set<Int>, left: Int, ink: Int, marked: Bool) {
            let confirmed = RunRecord.Page(pageIndex: 0, regions: regions.map(RunRecord.DrawnRegion.init(region:)),
                                           cropBox: page.bounds(for: .cropBox).size, rotation: page.rotation,
                                           switchOn: c.switchOn, read: read, source: source)
            var pageData = PDFPageData(
                page: page, pageIndex: 0, regions: regions, fillColor: .white, targetDPI: c.dpi,
                pipelineMode: .secureRasterization, rotation: page.rotation,
                cropBoxBounds: page.bounds(for: .cropBox), cgPage: page.pageRef,
                hasText: page.string?.isEmpty == false, confirmedPage: confirmed)
            pageData.planSource = source
            let out = FileManager.default.temporaryDirectory
                .appendingPathComponent("ink-check-not-upright-\(UUID().uuidString).pdf")
            defer { try? FileManager.default.removeItem(at: out) }
            _ = try await ProductionPageLoop.runRedaction(pages: [pageData], outputURL: out, dpiCap: c.dpi)
            let after = try Self.render(try Data(contentsOf: out), dpi: c.dpi)
            try #require(after.width == before.width && after.height == before.height, "\(c): the export's size")
            var covered = Set<Int>(), left = 0, ink = 0
            for i in 0..<count where Self.dark(before, i) {
                let stays = Self.dark(after, i)
                if !stays { covered.insert(i) }
                if Self.dark(word, i) {
                    ink += 1
                    if stays { left += 1 }
                }
            }
            return (covered, left, ink, confirmed.plan?.boxes.first?.inkCheckable ?? false)
        }

        let placed = try await export(.asPlaced)
        let judged = try await export(.switchPolicy)
        // Plain values, so a failure prints a count and not the pixel sets.
        let ink = judged.ink, marked = judged.marked, left = judged.left
        let lost = placed.covered.subtracting(judged.covered).count
        #expect(ink > 100, "\(c): SECRET's ink is read")
        #expect(marked, "\(c): the box is marked for the ink check")
        #expect(left == 0, "\(c): SECRET's ink left, of \(ink) px")
        #expect(lost == 0, "\(c): pixels covered as placed that are not covered")
    }
}
