import Testing
import Foundation
import PDFKit
@testable import RedactionEngine

// A typed match that wraps onto a line set in a font whose letters have no
// width: that line's selection bounds have no area, so the search gives it no
// box and the match's one box covers only its first line, while the second
// line's letters still print. The coverage check counts that match short, on
// its page; the same page in an ordinary font passes.

@Suite("Coverage check: a match line that holds a printed character and got no box reads short", .tags(.search))
struct RegionCoverageDroppedLineTests {

    static let helvetica = "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"
    /// Helvetica whose /Widths are all 0: a line set in it has selection bounds 0 wide.
    static let zeroWidthHelvetica = "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding /FirstChar 32 /LastChar 126 /Widths [\(Array(repeating: "0", count: 95).joined(separator: " "))] >>"

    /// "JOHN" ends line 1; "SMITH" starts line 2, in `F2` when `zeroWidth`.
    /// Without `names`, the page as a correct export's text reads: the two
    /// names gone, the words beside them kept.
    static func page(zeroWidth: Bool, names: Bool = true) -> Data {
        let f2 = zeroWidth ? "F2" : "F1"
        let john = names ? " BT /F1 12 Tf 400 700 Td (JOHN) Tj ET" : ""
        let smith = names ? " BT /\(f2) 12 Tf 72 686 Td (SMITH) Tj ET" : ""
        let stream = "BT /F1 12 Tf 72 700 Td (CLIENT) Tj ET\(john)\(smith) BT /F1 12 Tf 300 686 Td (SIGNED) Tj ET"
        return buildRawPDF(objects: [
            PDFObject(id: 1, content: "<< /Type /Catalog /Pages 2 0 R >>"),
            PDFObject(id: 2, content: "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
            PDFObject(id: 3, content: "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R\(zeroWidth ? " /F2 6 0 R" : "") >> >> >>"),
            PDFObject(id: 4, content: "<< /Length \(stream.utf8.count) >>\nstream\n\(stream)\nendstream"),
            PDFObject(id: 5, content: helvetica),
        ] + (zeroWidth ? [PDFObject(id: 6, content: zeroWidthHelvetica)] : []), rootId: 1)
    }

    /// The typed search's results, each given its own box as an apply places
    /// it, then the coverage check on the page and the Search Re-check of an
    /// output whose text no longer holds the name, so the row's verdict is
    /// the coverage check's.
    private static func judge(zeroWidth: Bool) async throws -> (results: [SearchResult], coverage: RegionCoverage.Outcome, status: VerificationStatus) {
        let doc = try #require(PDFDocument(data: Self.page(zeroWidth: zeroWidth)))
        let source = SendablePDFDocument(doc)
        let query = AppliedSearchQuery(kind: .text("JOHN SMITH"), options: SearchOptions())
        var results: [SearchResult] = []
        for await r in DocumentSearcher().search(source, mode: query.searchMode, progress: { _, _ in }) { results.append(r) }
        let boxes = results.filter(\.hasBox).map {
            RedactionRegion(id: UUID(), normalizedRect: $0.normalizedRect, source: .searchMatch(term: "JOHN SMITH"))
        }
        let regions = [0: boxes]
        let req = SearchRecheckRequest(record: AppliedSearchRecord(query: query, foundCount: 1),
                                       appliedCount: 1, appliedPages: [0], origin: .applied, deselected: [])
        let coverage = try await RegionCoverage.check(source: source, requests: [req], regions: regions)
        let output = try #require(PDFDocument(data: Self.page(zeroWidth: zeroWidth, names: false)))
        let layer = try await SearchRecheck().run(outputDocument: SendablePDFDocument(output), requests: [req], sourceDocument: source, regions: regions)
        print("PROBE dropped-line zeroWidth=\(zeroWidth) results=\(results.count) drops=\(results.map(\.dropsALine)) shortfalls=\(coverage.shortfalls.count) status=\(layer.status)")
        return (results, coverage, layer.status)
    }

    @Test("SMITH on a zero-width line gets no box: the match is short on page 1 and the row reads FAIL with the page")
    func zeroWidthSecondLineReadsShort() async throws {
        let (results, coverage, status) = try await Self.judge(zeroWidth: true)
        #expect(results.count == 1 && results.allSatisfy(\.dropsALine), "reach: \(results.map(\.matchedText))")
        #expect(coverage.shortfalls.map(\.pageIndex) == [0], "\(coverage)")
        guard case .fail(let line) = status else { Issue.record("got \(status)"); return }
        #expect(line.contains("1 match is only partly covered by its redaction box on page 1"), "\(line)")
    }

    @Test("The same page with SMITH in ordinary Helvetica: both lines boxed, no shortfall, PASS")
    func ordinarySecondLinePasses() async throws {
        let (results, coverage, status) = try await Self.judge(zeroWidth: false)
        #expect(results.count == 2 && !results.contains(where: \.dropsALine), "control: \(results.map(\.matchedText))")
        #expect(coverage.shortfalls.isEmpty, "\(coverage)")
        #expect(status == .pass, "got \(status)")
    }

    @Test("A match boxed on two lines whose third line got no box: one shortfall for the occurrence, on its page")
    func occurrenceWithADroppedLineReadsShort() {
        let occurrence = UUID()
        let rects = [CGRect(x: 0.6, y: 0.8, width: 0.1, height: 0.02), CGRect(x: 0.1, y: 0.77, width: 0.1, height: 0.02)]
        let pieces = rects.map { RegionCoverage.PlacedPiece(page: 2, match: RegionCoverage.PageMatch(
            requestIndex: 0, rect: $0, term: "JOHN Q SMITH", occurrence: occurrence, dropsALine: true)) }
        let boxes = [2: rects.map { RedactionRegion(id: UUID(), normalizedRect: $0.insetBy(dx: -0.002, dy: -0.002), source: .searchMatch(term: "JOHN Q SMITH")) }]
        let judged = RegionCoverage.occurrenceShortfalls(pieces: pieces, regions: boxes)
        #expect(judged.shortfalls.map(\.pageIndex) == [2], "\(judged.shortfalls)")
        #expect(judged.settled == [occurrence])
        let whole = pieces.map { RegionCoverage.PlacedPiece(page: 2, match: RegionCoverage.PageMatch(
            requestIndex: 0, rect: $0.match.rect, term: "JOHN Q SMITH", occurrence: occurrence)) }
        #expect(RegionCoverage.occurrenceShortfalls(pieces: whole, regions: boxes).shortfalls.isEmpty)
    }
}
