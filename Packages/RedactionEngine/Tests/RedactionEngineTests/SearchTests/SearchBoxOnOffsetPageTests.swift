import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

/// A page of typed text whose visible area does not start at zero. A search
/// for one of its words gives a box, the page is exported with that box, and
/// the picture in the file is read. The print is black and so is the fill, so
/// a dark pixel says nothing by itself: the whole rectangle the word's ink
/// stands in must be black, the paper between its letters with it.
@Suite("Exported: a Search box on a page whose visible area is offset", .tags(.security, .critical))
struct SearchBoxOnOffsetPageTests {
    /// Where the visible area starts on the sheet. The two sides differ, so a
    /// swap of them shows too.
    static let origin = CGPoint(x: 37, y: 61)
    static let word = "MARKER", other = "ANCHOR"

    /// A page drawn as it is shown, in gray, 2 pixels to the point.
    struct Shown {
        static let scale: CGFloat = 2
        let context: CGContext
        var width: Int { context.width }
        var height: Int { context.height }

        init(_ data: Data) throws {
            let provider = try #require(CGDataProvider(data: data as CFData))
            let page = try #require(CGPDFDocument(provider)?.page(at: 1))
            let box = page.getBoxRect(.cropBox)
            let turned = page.rotationAngle % 180 != 0
            let size = turned ? CGSize(width: box.height, height: box.width) : box.size
            let w = Int((size.width * Self.scale).rounded()), h = Int((size.height * Self.scale).rounded())
            context = try #require(CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: w, height: h))
            context.scaleBy(x: Self.scale, y: Self.scale)
            context.concatenate(page.getDrawingTransform(
                .cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(page)
        }

        /// The gray of a pixel, `y` counted from the bottom.
        func gray(_ x: Int, _ y: Int) -> UInt8 {
            guard let data = context.data else { return 255 }
            return data.assumingMemoryBound(to: UInt8.self)[(height - 1 - y) * context.bytesPerRow + x]
        }

        /// The share of an area's pixels that are black.
        func black(in area: CGRect) -> Double {
            var hits = 0, all = 0
            for y in Int(area.minY)..<Int(area.maxY) {
                for x in Int(area.minX)..<Int(area.maxX) {
                    all += 1
                    if gray(x, y) < 40 { hits += 1 }
                }
            }
            return all == 0 ? 0 : Double(hits) / Double(all)
        }

        /// The smallest rectangle around the ink in one half of the page. The
        /// page's two words stand at opposite corners, so on every turn each
        /// has a half, above or below the middle, to itself.
        func ink(upper: Bool) throws -> CGRect {
            var area = CGRect.null
            for y in (upper ? height / 2 : 0)..<(upper ? height : height / 2) {
                for x in 0..<width where gray(x, y) < 128 {
                    area = area.union(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
            try #require(!area.isNull, "the half of the page has ink")
            return area
        }
    }

    @Test("The word is under solid fill in the exported picture, and the page's other word is still printed",
          arguments: [0, 90, 180, 270])
    func wordIsUnderTheFill(rotation: Int) async throws {
        let data = TestFixtures.rotatedTextPDF(rotation: rotation, cropBoxOrigin: Self.origin)
        let source = try #require(PDFDocument(data: data))
        #expect(source.page(at: 0)?.bounds(for: .cropBox).origin == Self.origin, "the visible area is offset")

        // Where each word is printed, read off the page as shown and not from
        // any box: the marker is low and right on the page as stored, so it
        // is shown high when turned a half or three quarters clockwise.
        let before = try Shown(data)
        let markerIsHigh = rotation == 180 || rotation == 270
        let marker = try before.ink(upper: markerIsHigh), anchor = try before.ink(upper: !markerIsHigh)
        let printed = before.black(in: marker), otherPrinted = before.black(in: anchor)
        try #require(printed > 0.1 && printed < 0.6, "the word's paper shows between its letters: \(printed)")

        var options = SearchOptions()
        options.includeOCR = false
        var hits: [SearchResult] = []
        for await hit in DocumentSearcher().search(
            SendablePDFDocument(source), mode: .text(Self.word, options: options), progress: { _, _ in }) {
            hits.append(hit)
        }
        try #require(hits.count == 1, "one \(Self.word) on the page")

        let url = try await TestPipeline.processAndExport(
            data, regions: [0: hits.map { RedactionRegion(id: UUID(), normalizedRect: $0.normalizedRect, source: .manual) }])
        defer { try? FileManager.default.removeItem(at: url) }
        let after = try Shown(try Data(contentsOf: url))
        try #require(after.width == before.width && after.height == before.height, "the two pages are shown at one size")

        #expect(after.black(in: marker) == 1,
                "turned \(rotation): \(after.black(in: marker)) of the rectangle \(Self.word) is printed in is black")
        #expect(abs(after.black(in: anchor) - otherPrinted) < 0.1,
                "turned \(rotation): \(Self.other) is printed as before, \(after.black(in: anchor)) black against \(otherPrinted)")
    }
}
