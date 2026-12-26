import Testing
import Foundation
import CoreGraphics
import PDFKit
@testable import RedactionEngine

// The bitmap a page is painted on. `rasterize` takes it from its pool, draws
// the page, fills the boxes and makes the output picture from it; on every
// way out it goes back to the pool, and what the pool holds reads zero. The
// picture handed back keeps its pixels.

@Suite("rasterize returns its bitmap to the pool, wiped", .tags(.security))
struct RasterizeBitmapReturnTests {
    typealias P = PlanPaintTests

    /// The page's one box, in points, and the ink beside it.
    static let box = CGRect(x: 60, y: 50, width: 70, height: 20)
    static let ink = [CGRect(x: 20, y: 100, width: 60, height: 10)]

    /// A picture page of ink with one box drawn by hand, its record with it.
    static func page(_ doc: PDFDocument) throws -> PDFPageData {
        let page = try #require(doc.page(at: 0))
        let region = RedactionRegion(id: UUID(), normalizedRect: P.share(box), source: .manual)
        let crop = page.bounds(for: .cropBox)
        let confirmed = RunRecord.Page(pageIndex: 0, regions: [RunRecord.DrawnRegion(region: region)], cropBox: crop.size,
                                       rotation: page.rotation, switchOn: false, read: nil, source: .switchPolicy)
        return PDFPageData(page: page, pageIndex: 0, regions: [region], fillColor: .black, targetDPI: P.dpi,
                           pipelineMode: .secureRasterization, rotation: page.rotation, cropBoxBounds: crop,
                           cgPage: page.pageRef, hasText: false, confirmedPage: confirmed)
    }

    /// Every 97th byte of the pool's bitmap for a page of this size that is
    /// not zero. The page is drawn on white, so a bitmap left as it was drawn
    /// has few zero bytes.
    static func nonZeroSamples(_ pool: BitmapContextPool, width: Int, height: Int) throws -> Int {
        let context = try #require(pool.peek(width: width, height: height), "the pool holds the page's bitmap")
        let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return stride(from: 0, to: context.bytesPerRow * context.height, by: 97).filter { bytes[$0] != 0 }.count
    }

    @Test("After a page the pool holds its one bitmap, every sampled byte zero, and the picture keeps its fill")
    func bitmapIsBackAndZeroAfterAPage() async throws {
        let doc = try #require(PDFDocument(data: P.pdf(ink: Self.ink)))
        defer { withExtendedLifetime(doc) {} }
        let rasterizer = PageRasterizer()
        #expect(rasterizer.bitmapPool.count == 0)
        let image = try await rasterizer.rasterize(Self.page(doc), dpiCap: P.dpi).pageOutput.image

        #expect(rasterizer.bitmapPool.count == 1, "the page's bitmap is back in the pool")
        #expect(try Self.nonZeroSamples(rasterizer.bitmapPool, width: image.width, height: image.height) == 0)
        let picture = try P.Bitmap(image)
        let scale = CGFloat(P.dpi) / 72
        #expect(picture.pixel(Int(Self.box.midX * scale), Int(Self.box.midY * scale), is: 0), "the fill at the box's centre")
        #expect(picture.pixel(Int(180 * scale), Int(20 * scale), is: 255), "the paper away from the box")
    }

    @Test("After a page whose fill does not read back, the pool holds its one bitmap, every sampled byte zero")
    func bitmapIsBackAndZeroAfterAThrow() async throws {
        let doc = try #require(PDFDocument(data: P.pdf(ink: Self.ink)))
        defer { withExtendedLifetime(doc) {} }
        let data = try Self.page(doc)
        let size = try #require(PageRasterizer.pagePixels(data, dpi: P.dpi))
        let rasterizer = PageRasterizer()
        let scale = CGFloat(P.dpi) / 72
        let centre = CGRect(x: Int(Self.box.midX * scale), y: Int(Self.box.midY * scale), width: 1, height: 1)
        await #expect(throws: PipelineError.self) {
            // One pixel of the fill made white again before it is read back.
            try await PageRasterizer.$afterPlanFills.withValue({ context in
                context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
                context.fill(centre)
            }) {
                _ = try await rasterizer.rasterize(data, dpiCap: P.dpi)
            }
        }
        #expect(rasterizer.bitmapPool.count == 1, "the page's bitmap is back in the pool")
        #expect(try Self.nonZeroSamples(rasterizer.bitmapPool, width: size.width, height: size.height) == 0)
    }
}
