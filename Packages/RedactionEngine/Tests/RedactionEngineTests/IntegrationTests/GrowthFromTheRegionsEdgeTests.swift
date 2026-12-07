import CoreGraphics
import Foundation
import Testing
@testable import RedactionCore
@testable import RedactionEngine

// A box grows over the ink that crosses its regions' own edges, as far as
// the limit of its margin's edge, and no further. A box placed from a scan
// takes a fixed margin with no limit lines, so the next line's print can
// start inside that margin: ink that crosses only the margin's edge is not
// grown over. What the run paints today for each region ("as placed", its
// growth included) is still joined.
//
// The page is one picture, 216 × 144 pt at 300 dpi (900 × 600 px), grey
// levels: 255 where nothing is printed, 0 on the ink. Every region is placed
// by Search from the page's picture, so it grows on ink and, at the switch's
// policy, takes the fixed margin. The fill is white, so ink kept is dark and
// ink covered is white. Each case reads its pixel lines from a run of the
// same box on a blank page first.

@Suite("A box grows from its regions' own edges, as far as its margin's limit")
struct GrowthFromTheRegionsEdgeTests {
    typealias P = PlanPaintTests

    /// The box: one Search region, 40.1 × 12.2 pt.
    static let box = CGRect(x: 60.2, y: 60.3, width: 40.1, height: 12.2)

    /// One page that is one picture at 300 dpi, as a scanner makes it: grey,
    /// 255 everywhere but `ink` (pixel rectangles, rows from the bottom), 0.
    static func scan(ink: [PixelPlan.PixelRect]) -> Data {
        let w = Int(P.width) * P.dpi / 72, h = Int(P.height) * P.dpi / 72
        var pixels = [UInt8](repeating: 255, count: w * h)
        for r in ink {
            for y in max(0, r.minY)..<min(h, r.maxY) {
                for x in max(0, r.minX)..<min(w, r.maxX) { pixels[(h - 1 - y) * w + x] = 0 }
            }
        }
        let content = "q \(Int(P.width)) 0 0 \(Int(P.height)) 0 0 cm /Im1 Do Q"
        let objects: [[UInt8]] = [
            Array("<< /Type /Catalog /Pages 2 0 R >>".utf8),
            Array("<< /Type /Pages /Kids [3 0 R] /Count 1 >>".utf8),
            Array(("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(Int(P.width)) \(Int(P.height))] "
                   + "/Resources << /XObject << /Im1 5 0 R >> >> /Contents 4 0 R >>").utf8),
            Array("<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream".utf8),
            Array(("<< /Type /XObject /Subtype /Image /Width \(w) /Height \(h) /ColorSpace /DeviceGray "
                   + "/BitsPerComponent 8 /Length \(pixels.count) >>\nstream\n").utf8) + pixels
                + Array("\nendstream".utf8),
        ]
        var out = Data("%PDF-1.4\n".utf8)
        var offsets: [Int] = []
        for (i, object) in objects.enumerated() {
            offsets.append(out.count)
            out.append(contentsOf: Array("\(i + 1) 0 obj\n".utf8) + object + Array("\nendobj\n".utf8))
        }
        let xref = out.count
        var tail = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets { tail += String(format: "%010d 00000 n \n", offset) }
        tail += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        out.append(contentsOf: Array(tail.utf8))
        return out
    }

    /// The box run on the scan at the switch's policy, the switch off.
    static func run(ink: [PixelPlan.PixelRect], recordOffset: CGFloat = 0) async throws -> P.Run {
        try await P.run(boxes: [box], text: true, fill: .white, recordOffset: recordOffset, source: .switchPolicy,
                        pageData: scan(ink: ink))
    }

    /// The pixels of `rect` that are not dark (any channel 128 or more).
    static func notDark(_ b: P.Bitmap, _ rect: PixelPlan.PixelRect) -> Int {
        var n = 0
        for y in max(0, rect.minY)..<min(b.height, rect.maxY) {
            for x in max(0, rect.minX)..<min(b.width, rect.maxX) {
                let off = (b.height - 1 - y) * b.bytesPerRow + x * 4
                if b.bytes[off] >= 128 || b.bytes[off + 1] >= 128 || b.bytes[off + 2] >= 128 { n += 1 }
            }
        }
        return n
    }

    /// The pixels of `rect` that are dark (every channel under 128).
    static func dark(_ b: P.Bitmap, _ rect: PixelPlan.PixelRect) -> Int {
        let w = max(0, min(b.width, rect.maxX) - max(0, rect.minX))
        let h = max(0, min(b.height, rect.maxY) - max(0, rect.minY))
        return w * h - notDark(b, rect)
    }

    /// The pixel lines of the box on a blank scan: the region's own fill,
    /// the box's margin's edge and painted rectangle, and the two limits.
    struct Lines {
        let region: PixelPlan.PixelRect
        let margin: PixelPlan.PixelRect
        let painted: PixelPlan.PixelRect
        /// The limit of the region's own fill.
        let regionLimit: Int
        /// The limit of the box's margin's edge.
        let marginLimit: Int
        /// The word's own ink, inside the region's fill.
        var word: PixelPlan.PixelRect {
            PixelPlan.PixelRect(minX: region.minX + 8, minY: region.minY + 8, maxX: region.maxX - 8, maxY: region.maxY - 8)
        }
        /// A stroke of the word from inside its rectangle down to row `bottom`.
        func stroke(to bottom: Int) -> PixelPlan.PixelRect {
            PixelPlan.PixelRect(minX: region.minX + 40, minY: bottom, maxX: region.minX + 48, maxY: region.minY + 12)
        }
    }

    static func lines() async throws -> Lines {
        let probe = try await run(ink: [])
        let first = try #require(probe.regions.first)
        let region = try #require(probe.regionPath(first))
        let projection = try probe.projection(0)
        let margin = projection.marginEdge
        // The precondition every case stands on: a fixed margin below the
        // region, with no limit line holding it.
        let placed = try #require(probe.plan.boxes.first)
        try #require(placed.limitAbove == nil && placed.limitBelow == nil, "the box has no limit lines")
        try #require(margin.minY + 4 <= region.minY, "the margin stands below the region's fill: \(margin) \(region)")
        return Lines(region: region, margin: margin, painted: projection.painted,
                     regionLimit: inkGrowthLimit(for: region.bitmapRect),
                     marginLimit: inkGrowthLimit(for: margin.bitmapRect))
    }

    @Test("A box placed from a scan, its margin over the top of the next line's print: the box does not grow into that line, and the line keeps its ink below the margin's fill")
    func nextLineAtTheMarginDoesNotGrowTheBox() async throws {
        let l = try await Self.lines()
        // The next line: from 12 rows below the margin's edge up to 3 rows
        // below the region's fill, across the word's columns. It crosses the
        // margin's edge and never reaches the region's fill.
        let next = PixelPlan.PixelRect(minX: l.word.minX, minY: l.margin.minY - 12, maxX: l.word.maxX,
                                       maxY: l.region.minY - 2)
        try #require(next.minY < l.painted.minY && l.margin.minY < next.maxY, "the line crosses the margin's edge")
        try #require(l.margin.minY - 12 >= l.margin.minY - l.marginLimit, "growth from the margin's edge would reach it all")
        let run = try await Self.run(ink: [l.word, next])
        let expected = try run.expected(0)
        #expect(try run.reported(0) == expected, "no growth: the paint is the margin's fill with its region")
        #expect(run.bitmap.misses(expected, level: 255) == 0, "that rectangle is the fill")
        let below = PixelPlan.PixelRect(minX: next.minX, minY: next.minY, maxX: next.maxX, maxY: l.painted.minY)
        #expect(Self.notDark(run.bitmap, below) == 0, "the next line keeps its ink below the margin's fill")
    }

    @Test("A box placed from a scan, its word's stroke running past its rectangle within the limit: the box grows over the stroke")
    func ownStrokePastTheRectangleGrows() async throws {
        let l = try await Self.lines()
        let stroke = l.stroke(to: l.region.minY - 10)
        try #require(stroke.minY < l.painted.minY, "the stroke runs past the margin's fill")
        let run = try await Self.run(ink: [l.word, stroke])
        let reported = try run.reported(0)
        #expect(reported.minY == stroke.minY, "the box grew down to the stroke's end: \(reported)")
        #expect(run.bitmap.misses(stroke, level: 255) == 0, "no pixel of the stroke keeps its ink")
        #expect(run.bitmap.misses(reported, level: 255) == 0, "the grown rectangle is the fill")
    }

    @Test("A stroke reaching past the rectangle further than the region's own limit, within the margin's: the box grows over all of it")
    func strokeWithinTheMarginsLimitGrows() async throws {
        let l = try await Self.lines()
        let stroke = l.stroke(to: l.region.minY - l.marginLimit)
        // Neither the region's own limit nor today's growth (from the region's
        // "as placed" edge, with that edge's limit) reaches the stroke's end.
        let today = try await P.run(boxes: [Self.box], text: true, fill: .white, source: .asPlaced,
                                    pageData: Self.scan(ink: []))
        let bare = try today.projection(0).marginEdge
        try #require(l.marginLimit >= l.regionLimit + 2, "the two limits differ: \(l.marginLimit) \(l.regionLimit)")
        try #require(stroke.minY < l.region.minY - l.regionLimit && stroke.minY < bare.minY - inkGrowthLimit(for: bare.bitmapRect),
                     "the region's own limit stops short of the stroke's end")
        let run = try await Self.run(ink: [l.word, stroke])
        let reported = try run.reported(0)
        #expect(reported.minY == stroke.minY, "the box grew down to the stroke's end: \(reported)")
        #expect(run.bitmap.misses(stroke, level: 255) == 0, "no pixel of the stroke keeps its ink")
    }

    @Test("A box whose record stands apart from the page's region: what the run paints today at the record's own rectangle, growth included, is kept")
    func todaysGrowthAtTheRecordIsKept() async throws {
        let l = try await Self.lines()
        let offset: CGFloat = 60
        let dx = Int(offset) * P.dpi / 72
        let probe = try await Self.run(ink: [], recordOffset: offset)
        let margin = try probe.projection(0).marginEdge
        try #require(margin.minX > l.region.maxX + l.marginLimit, "the region's growth window stops short of the record")
        // The word and its stroke at the record's rectangle, the stroke past
        // the box's margin's fill.
        let word = PixelPlan.PixelRect(minX: l.word.minX + dx, minY: l.word.minY, maxX: l.word.maxX + dx, maxY: l.word.maxY)
        let base = l.stroke(to: l.region.minY - 10)
        let stroke = PixelPlan.PixelRect(minX: base.minX + dx, minY: base.minY, maxX: base.maxX + dx, maxY: base.maxY)
        let painted = try probe.projection(0).painted
        try #require(stroke.minY < painted.minY, "the stroke runs past the margin's fill")
        let run = try await Self.run(ink: [word, stroke], recordOffset: offset)
        #expect(try run.reported(0).minY == stroke.minY, "the box grew down to the stroke's end")
        #expect(run.bitmap.misses(stroke, level: 255) == 0, "no pixel of the stroke keeps its ink")
    }

    @Test("A stroke reaching further than the margin's limit: the growth from the region's fill stops at that limit, and the stroke past it keeps its ink")
    func growthStopsAtTheMarginsLimit() async throws {
        let l = try await Self.lines()
        let stop = l.region.minY - l.marginLimit
        let stroke = l.stroke(to: stop - 12)
        // Neither the margin's fill nor today's growth (from the region's
        // "as placed" edge, with that edge's limit) reaches the stop.
        let today = try await P.run(boxes: [Self.box], text: true, fill: .white, source: .asPlaced,
                                    pageData: Self.scan(ink: []))
        let bare = try today.projection(0).marginEdge
        try #require(stop < l.painted.minY && stop < bare.minY - inkGrowthLimit(for: bare.bitmapRect),
                     "only the growth from the region's fill reaches the stop")
        let run = try await Self.run(ink: [l.word, stroke])
        #expect(try run.reported(0).minY == stop, "the box grew down to the margin's limit and no further")
        let past = PixelPlan.PixelRect(minX: stroke.minX, minY: stroke.minY, maxX: stroke.maxX, maxY: stop)
        #expect(Self.notDark(run.bitmap, past) == 0, "the stroke past the limit keeps its ink")
    }

    // MARK: - A region past the page's left or bottom edge

    /// A Search region drawn 30 pt past the page's left edge, 33 × 25 pt, so
    /// 3 pt of it lies on the page. The run's region is slid onto the page
    /// whole (`clampedToNormalized`) while the record holds it as drawn, so
    /// the box's margin edge is cut by the page to a sliver. The word sits in
    /// the part on the page, and a stroke of it runs 6 pt down out of the
    /// region. `pastBottom` is the same case turned a quarter: the region
    /// 30 pt past the bottom edge, the stroke running 6 pt out to the left.
    /// The page is drawn (`PlanPaintTests.pdf(ink:)`), its box at "as placed".
    struct PastTheEdge {
        let box: CGRect
        let word: CGRect
        let stroke: CGRect
        /// The stroke's part out of the region, in raster pixels.
        let outside: PixelPlan.PixelRect

        static let pastLeft = PastTheEdge(
            box: CGRect(x: -30, y: 60, width: 33, height: 25),
            word: CGRect(x: 0.4, y: 62, width: 2.2, height: 21),
            stroke: CGRect(x: 1.0, y: 54, width: 1.0, height: 8.5),
            outside: PixelPlan.PixelRect(minX: 0, minY: 54 * P.dpi / 72, maxX: 12, maxY: 60 * P.dpi / 72))
        static let pastBottom = PastTheEdge(
            box: CGRect(x: 60, y: -30, width: 25, height: 33),
            word: CGRect(x: 62, y: 0.4, width: 21, height: 2.2),
            stroke: CGRect(x: 54, y: 1.0, width: 8.5, height: 1.0),
            outside: PixelPlan.PixelRect(minX: 54 * P.dpi / 72, minY: 0, maxX: 60 * P.dpi / 72, maxY: 12))
    }

    static func pastTheEdge(_ c: PastTheEdge) async throws {
        // The stroke is printed: the same page with its box far from it.
        let far = CGRect(x: 150, y: 100, width: 30, height: 20)
        let page = try await P.run(boxes: [far], text: true, ink: [c.word, c.stroke], fill: .white)
        try #require(dark(page.bitmap, c.outside) > 0, "the stroke out of the region is printed")
        let run = try await P.run(boxes: [c.box], text: true, ink: [c.word, c.stroke], fill: .white)
        // The case is the one in question: the margin's edge, cut by the page,
        // has a lower limit than the region's slid fill.
        let first = try #require(run.regions.first)
        let region = try #require(run.regionPath(first))
        let bitmap = CGRect(x: 0, y: 0, width: run.bitmap.width, height: run.bitmap.height)
        let margin = try run.projection(0).marginEdge.bitmapRect.intersection(bitmap)
        try #require(!margin.isEmpty && inkGrowthLimit(for: margin) < inkGrowthLimit(for: region.bitmapRect),
                     "the margin's edge on the page is a sliver: \(margin) \(region)")
        #expect(dark(run.bitmap, c.outside) == 0, "no pixel of the stroke out of the region keeps its ink")
    }

    @Test("A region drawn past the page's left edge, slid onto the page for the run while its margin's edge is cut to a sliver: the box grows over its word's stroke as far as the region's own limit")
    func regionPastTheLeftEdgeGrowsAsFarAsItsOwnLimit() async throws {
        try await Self.pastTheEdge(.pastLeft)
    }

    @Test("A region drawn past the page's bottom edge, slid onto the page for the run while its margin's edge is cut to a sliver: the box grows over its word's stroke as far as the region's own limit")
    func regionPastTheBottomEdgeGrowsAsFarAsItsOwnLimit() async throws {
        try await Self.pastTheEdge(.pastBottom)
    }
}
