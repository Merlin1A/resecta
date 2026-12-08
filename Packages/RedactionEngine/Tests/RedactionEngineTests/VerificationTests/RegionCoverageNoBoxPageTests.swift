import Testing
import Foundation
import PDFKit
@testable import RedactionEngine

// A scan match on a page the compare skips is still judged for a box. The app
// builds a request's applied pages from the live boxes that cite it, so a box
// deleted after the apply that was the scan's only box on its page takes the
// page out: its match is not compared for cover, but with no box touching it
// and not left unticked it is a match with no box, on that page. A wrapped
// match counts once.

@Suite("Coverage check: a Scan match alone on its page, its box deleted, reads attention", .tags(.search))
struct RegionCoverageNoBoxPageTests {

    private static let deletedSentence = "If you deleted the box yourself, nothing more is needed."

    /// One phone on each of two pages.
    static func phonePerPage() -> Data {
        let a = "BT /F1 12 Tf 72 700 Td (Home \\(217\\) 555-0100) Tj ET"
        let b = "BT /F1 12 Tf 72 700 Td (Cell \\(217\\) 555-0199) Tj ET"
        return buildRawPDF(objects: [
            PDFObject(id: 1, content: "<< /Type /Catalog /Pages 2 0 R >>"),
            PDFObject(id: 2, content: "<< /Type /Pages /Kids [3 0 R 6 0 R] /Count 2 >>"),
            PDFObject(id: 3, content: "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>"),
            PDFObject(id: 4, content: "<< /Length \(a.utf8.count) >>\nstream\n\(a)\nendstream"),
            PDFObject(id: 5, content: "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"),
            PDFObject(id: 6, content: "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 7 0 R /Resources << /Font << /F1 5 0 R >> >> >>"),
            PDFObject(id: 7, content: "<< /Length \(b.utf8.count) >>\nstream\n\(b)\nendstream"),
        ], rootId: 1)
    }

    private static func phones(_ doc: PDFDocument) async throws -> (first: SearchResult, second: SearchResult) {
        let mode = SearchMode.piiScan(categories: [.phone], options: SearchOptions(includeOCR: false))
        var found: [SearchResult] = []
        for await r in DocumentSearcher().search(SendablePDFDocument(doc), mode: mode, progress: { _, _ in }) { found.append(r) }
        let first = try #require(found.first { $0.pageIndex == 0 }, "\(found.map(\.matchedText))")
        let second = try #require(found.first { $0.pageIndex == 1 }, "\(found.map(\.matchedText))")
        return (first, second)
    }

    private static func box(over result: SearchResult, source: RedactionRegion.Source = .detectedPII(kind: .phone)) -> RedactionRegion {
        RedactionRegion(id: UUID(), normalizedRect: result.normalizedRect.insetBy(dx: -0.004, dy: -0.002), source: source)
    }

    /// The applied scan as the app builds it from the live boxes: page 2's
    /// box deleted, so its applied pages are page 1's alone.
    private static func scanRequest(deselected: [SearchResult], appliedPages: Set<Int> = [0]) -> SearchRecheckRequest {
        SearchRecheckRequest(
            record: AppliedSearchRecord(query: AppliedSearchQuery(kind: .piiScan(categories: [.phone]), options: SearchOptions(includeOCR: false)),
                                        foundCount: 2),
            appliedCount: 1, appliedPages: appliedPages, origin: .applied, deselected: deselected)
    }

    @Test("The box on the single-match page deleted: one match with no box on page 2, ATTENTION with the line naming page 2; the same with page 2 still listed but holding no box")
    func singleMatchPageBoxDeleted() async throws {
        let doc = try #require(PDFDocument(data: Self.phonePerPage()))
        let (first, _) = try await Self.phones(doc)
        let source = SendablePDFDocument(doc)
        let regions = [0: [Self.box(over: first)]]
        for pages in [Set([0]), Set([0, 1])] {
            let request = Self.scanRequest(deselected: [], appliedPages: pages)
            let coverage = try await RegionCoverage.check(source: source, requests: [request], regions: regions)
            #expect(coverage.shortfalls.isEmpty && coverage.comparedMatches == 1 && coverage.untouchedMatches == 0, "\(pages): \(coverage)")
            #expect(coverage.unboxedScanMatches == 1 && coverage.unboxedPages == [1], "\(pages): \(coverage)")
            let layer = try await SearchRecheck().run(outputDocument: source, requests: [request], sourceDocument: source, regions: regions)
            guard case .attention(let message) = layer.status else { Issue.record("\(pages): expected ATTENTION, got \(layer.status)"); continue }
            #expect(message == "1 match has no redaction box on page 2")
            #expect(layer.pageReferences == [1])
            #expect(layer.copyOverride?.detail.hasSuffix(Self.deletedSentence) == true)
        }
    }

    @Test("The same match unticked: no match with no box, and PASS counts the one covered match")
    func singleMatchPageUnticked() async throws {
        let doc = try #require(PDFDocument(data: Self.phonePerPage()))
        let (first, second) = try await Self.phones(doc)
        let source = SendablePDFDocument(doc)
        let regions = [0: [Self.box(over: first)]]
        let request = Self.scanRequest(deselected: [second])
        let coverage = try await RegionCoverage.check(source: source, requests: [request], regions: regions)
        #expect(coverage.unboxedScanMatches == 0 && coverage.unboxedPages.isEmpty, "\(coverage)")
        let layer = try await SearchRecheck().run(outputDocument: source, requests: [request], sourceDocument: source, regions: regions)
        #expect(layer.status == .pass, "got \(layer.status)")
        #expect(layer.copyOverride?.short == "No typed searches to re-run; the applied scan's 1 match was compared with its box on the original pages — it is covered.")
    }

    @Test("A hand-drawn box over the match on a page the scan no longer cites is a box: PASS")
    func handDrawnBoxOverIt() async throws {
        let doc = try #require(PDFDocument(data: Self.phonePerPage()))
        let (first, second) = try await Self.phones(doc)
        let source = SendablePDFDocument(doc)
        let regions = [0: [Self.box(over: first)], 1: [Self.box(over: second, source: .manual)]]
        let request = Self.scanRequest(deselected: [])
        let coverage = try await RegionCoverage.check(source: source, requests: [request], regions: regions)
        #expect(coverage.unboxedScanMatches == 0, "\(coverage)")
        let layer = try await SearchRecheck().run(outputDocument: source, requests: [request], sourceDocument: source, regions: regions)
        #expect(layer.status == .pass, "got \(layer.status)")
    }

    @Test("A wrapped match counts once: its line pieces share an occurrence id, on one page or across two; a match with a piece left unticked does not count; pieces with no occurrence each count, once per place on the page")
    func wrappedMatchCountedOnce() {
        let wrapped = UUID(), other = UUID(), unticked = UUID()
        let lineA = CGRect(x: 0.6, y: 0.70, width: 0.3, height: 0.02), lineB = CGRect(x: 0.1, y: 0.67, width: 0.2, height: 0.02)
        let one = RegionCoverage.tallyUnboxed([(3, wrapped, lineA), (3, wrapped, lineB)], unselected: [])
        #expect(one.count == 1 && one.pages == [3])
        let across = RegionCoverage.tallyUnboxed([(2, wrapped, lineA), (3, wrapped, lineB), (5, other, lineA)], unselected: [])
        #expect(across.count == 2 && across.pages == [2, 3, 5])
        let left = RegionCoverage.tallyUnboxed([(1, unticked, lineA), (2, unticked, lineB), (4, nil, lineA), (4, nil, lineB)],
                                               unselected: [unticked])
        #expect(left.count == 2 && left.pages == [4])
        let samePlace = RegionCoverage.tallyUnboxed([(4, nil, lineA), (4, UUID(), lineA.insetBy(dx: 0.001, dy: 0)), (6, nil, lineA)],
                                                    unselected: [])
        #expect(samePlace.count == 2 && samePlace.pages == [4, 6])
    }
}
