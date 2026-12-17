import Testing
import Foundation
import PDFKit
@testable import RedactionEngine

// Layer 6 contract-trip classification: a glyph-core box crossing a region
// edge with its CENTER outside the un-expanded region is a positional edge
// graze (WARN note); a core box whose center lies inside the region is an
// in-region character (FAIL). The graze is held so it never masks a later
// in-region hit or a lattice verdict on the same page.

@Suite("Layer 6 graze-vs-in-region classification")
struct Layer6GrazeClassificationTests {
    private let verifier = SandwichVerification()

    /// First non-whitespace character's read-back bounds on page 0.
    private func firstCharBounds(_ page: PDFPage) throws -> CGRect {
        let sel = try #require(page.selection(for: NSRange(location: 0, length: 1)))
        let bounds = sel.bounds(for: page)
        try #require(bounds.width > 0 && bounds.height > 0)
        return bounds
    }

    @Test("Center inside a region → in-region FAIL naming the page, no read-back position")
    func centerInsideFails() async throws {
        let data = TestFixtures.textLayerPDF(text: "SECRET CONTENT")
        let doc = try #require(PDFDocument(data: data))
        let page = try #require(doc.page(at: 0))
        let bounds = try firstCharBounds(page)
        // Region fully containing the first character.
        let region = bounds.insetBy(dx: -2, dy: -2)

        let result = try await verifier.verifySpatialExclusion(
            outputPage: page,
            regionShapes: [RegionShape(expandedBounds: region)])
        #expect(result.isFail, "center-inside must FAIL; got \(result)")
        if case .fail(let msg) = result {
            #expect(msg.contains("overlaps a redacted area on page 1"),
                    "got: \(msg)")
            #expect(!msg.contains("(position"), "no read-back offset in user copy; got: \(msg)")
        }
    }

    @Test("Core box crossing a region edge, center outside → graze WARN")
    func edgeGrazeWarns() async throws {
        let data = TestFixtures.textLayerPDF(text: "SECRET CONTENT")
        let doc = try #require(PDFDocument(data: data))
        let page = try #require(doc.page(at: 0))
        let bounds = try firstCharBounds(page)
        // Sliver region overlapping only the left 20% of the character's
        // box — the core box (vertical inset only) crosses the region's
        // right edge while the character's center stays outside.
        let sliver = CGRect(
            x: bounds.minX - 10, y: bounds.minY,
            width: 10 + bounds.width * 0.2, height: bounds.height)

        let result = try await verifier.verifySpatialExclusion(
            outputPage: page,
            regionShapes: [RegionShape(expandedBounds: sliver)])
        #expect(result.isWarn, "edge graze must WARN; got \(result)")
        if case .warn(let msg) = result {
            #expect(msg.contains("touches the edge of a redacted area on page 1"),
                    "got: \(msg)")
            #expect(msg.contains("Its content is outside the redacted area."),
                    "got: \(msg)")
            #expect(!msg.contains("(position"), "no read-back offset in user copy; got: \(msg)")
        }
    }

    @Test("A graze never masks a later in-region hit on the same page")
    func grazeDoesNotMaskInRegion() async throws {
        let data = TestFixtures.textLayerPDF(text: "SECRET CONTENT")
        let doc = try #require(PDFDocument(data: data))
        let page = try #require(doc.page(at: 0))
        let first = try firstCharBounds(page)
        // Graze the first character…
        let sliver = CGRect(
            x: first.minX - 10, y: first.minY,
            width: 10 + first.width * 0.2, height: first.height)
        // …and fully contain the third character.
        let thirdSel = try #require(page.selection(for: NSRange(location: 2, length: 1)))
        let third = thirdSel.bounds(for: page).insetBy(dx: -1, dy: -1)

        let result = try await verifier.verifySpatialExclusion(
            outputPage: page,
            regionShapes: [
                RegionShape(expandedBounds: sliver),
                RegionShape(expandedBounds: third),
            ])
        #expect(result.isFail,
                "in-region hit must win over an earlier graze; got \(result)")
    }

    @Test("No overlap → pass (classification adds no new trips)")
    func noOverlapStillPasses() async throws {
        let data = TestFixtures.textLayerPDF(text: "SECRET CONTENT")
        let doc = try #require(PDFDocument(data: data))
        let page = try #require(doc.page(at: 0))
        let result = try await verifier.verifySpatialExclusion(
            outputPage: page,
            regionShapes: [RegionShape(
                expandedBounds: CGRect(x: 0, y: 0, width: 20, height: 20))])
        #expect(result == .pass)
    }
}
