import Testing
import Foundation
import PDFKit
@testable import RedactionEngine

// The coverage check after a second Scan, given the unticked list the app hands
// over: the neighbour left unticked, and not the second Scan's copy of the value
// a box already covers (`RedactionState.runDeselectionParts(after:applying:)`;
// the app's `RunDeselectionSecondScanTests` hold it to that). The box then has
// its own match to speak for it, and a correct page passes.

@Suite("Coverage check: after a second Scan the box speaks for its own match beside an unticked neighbour", .tags(.search))
struct RegionCoverageSecondScanTests {

    /// Two tight lines on a text page carrying the same phone number.
    static func samePhoneTwice() -> Data {
        let stream = "BT /F1 12 Tf 18 TL 72 700 Td (Home \\(217\\) 555-0100) Tj T* (Cell \\(217\\) 555-0100) Tj ET"
        return buildRawPDF(objects: [
            PDFObject(id: 1, content: "<< /Type /Catalog /Pages 2 0 R >>"),
            PDFObject(id: 2, content: "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
            PDFObject(id: 3, content: "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>"),
            PDFObject(id: 4, content: "<< /Length \(stream.utf8.count) >>\nstream\n\(stream)\nendstream"),
            PDFObject(id: 5, content: "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"),
        ], rootId: 1)
    }

    private static func phones(_ data: Data) async throws -> (doc: PDFDocument, upper: SearchResult, lower: SearchResult) {
        let doc = try #require(PDFDocument(data: data))
        let mode = SearchMode.piiScan(categories: [.phone], options: SearchOptions(includeOCR: false))
        var found: [SearchResult] = []
        for await r in DocumentSearcher().search(SendablePDFDocument(doc), mode: mode, progress: { _, _ in }) { found.append(r) }
        try #require(found.count == 2, "\(found.map(\.matchedText))")
        let sorted = found.sorted { $0.normalizedRect.minY > $1.normalizedRect.minY }
        return (doc, sorted[0], sorted[1])
    }

    private static func ownBox(_ result: SearchResult) -> RedactionRegion {
        RedactionRegion(id: UUID(), normalizedRect: result.normalizedRect.insetBy(dx: -0.004, dy: -0.002), source: .detectedPII(kind: .phone))
    }

    /// The upper phone's box, reaching down onto the lower line's top sample
    /// row only: it covers the upper phone and grazes the lower one.
    private static func lineBox(_ upper: SearchResult, _ lower: SearchResult) -> RedactionRegion {
        let f = upper.normalizedRect, s = lower.normalizedRect
        let reach = s.maxY - s.height * 0.12
        return RedactionRegion(id: UUID(), normalizedRect: CGRect(x: min(f.minX, s.minX) - 0.01, y: reach,
                               width: max(f.maxX, s.maxX) - min(f.minX, s.minX) + 0.02, height: f.maxY + 0.002 - reach),
                               source: .detectedPII(kind: .phone))
    }

    private static func request(deselected: [SearchResult]) -> SearchRecheckRequest {
        SearchRecheckRequest(
            record: AppliedSearchRecord(query: AppliedSearchQuery(kind: .piiScan(categories: [.phone]), options: SearchOptions(includeOCR: false)),
                                        foundCount: 2),
            appliedCount: 1, appliedPages: [0], origin: .applied, deselected: deselected)
    }

    private static func judge(_ data: Data, label: String, boxes: (SearchResult, SearchResult) -> [RedactionRegion],
                              deselected: (SearchResult, SearchResult) -> [SearchResult]) async throws {
        let (doc, upper, lower) = try await Self.phones(data)
        let source = SendablePDFDocument(doc)
        let regions = [0: boxes(upper, lower)]
        let req = Self.request(deselected: deselected(upper, lower))
        let coverage = try await RegionCoverage.check(source: source, requests: [req], regions: regions)
        let layer = try await SearchRecheck().run(outputDocument: source, requests: [req], sourceDocument: source, regions: regions)
        #expect(coverage.shortfalls.isEmpty, "\(label): \(coverage)")
        #expect(layer.status == .pass, "\(label): got \(layer.status)")
    }

    @Test("The upper phone boxed and the lower left unticked: no shortfall, PASS")
    func boxedBesideAnUntickedNeighbour() async throws {
        try await Self.judge(RegionCoverageUnselectedTests.twoPhoneLines(), label: "drift",
                             boxes: { u, _ in [Self.ownBox(u)] }, deselected: { _, l in [l] })
    }

    @Test("The same with the upper phone's box grazing the unticked lower one: the graze stays excused, no shortfall, PASS")
    func boxGrazingAnUntickedNeighbour() async throws {
        try await Self.judge(RegionCoverageUnselectedTests.twoPhoneLines(), label: "graze",
                             boxes: { u, l in [Self.lineBox(u, l)] }, deselected: { _, l in [l] })
    }

    @Test("The same number twice, the upper boxed and the lower unticked: the unticked result pairs with the lower, PASS")
    func sameNumberUntickedPairsTheUnboxedOne() async throws {
        try await Self.judge(Self.samePhoneTwice(), label: "same-text",
                             boxes: { u, _ in [Self.ownBox(u)] }, deselected: { _, l in [l] })
    }
}
