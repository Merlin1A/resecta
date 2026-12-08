import Testing
import Foundation
import PDFKit
@testable import RedactionEngine

// A Scan match whose own box is gone but which a neighbour's box grazes is
// excused from the shortfall only when it was left unticked; one that was not
// has no box of its own and joins the no-box count with its page. A typed
// match keeps the excuse. The PASS line counts only the matches a box covers:
// an excused match is compared, never counted as covered. One unboxed match
// both of two applied scans' re-runs return counts once per place on the page. A skipped
// page's Scan match is left alone only when the boxes there cover it.

@Suite("Coverage check: a Scan match only a neighbour's box grazes has no box of its own", .tags(.search))
struct RegionCoverageNoBoxNeighbourTests {

    private static let deletedSentence = "If you deleted the box yourself, nothing more is needed."

    private static func phones(_ doc: PDFDocument) async throws -> (first: SearchResult, second: SearchResult) {
        let mode = SearchMode.piiScan(categories: [.phone], options: SearchOptions(includeOCR: false))
        var found: [SearchResult] = []
        for await r in DocumentSearcher().search(SendablePDFDocument(doc), mode: mode, progress: { _, _ in }) { found.append(r) }
        let first = try #require(found.first { $0.matchedText.contains("0100") }, "\(found.map(\.matchedText))")
        let second = try #require(found.first { $0.matchedText.contains("0199") }, "\(found.map(\.matchedText))")
        return (first, second)
    }

    /// The first phone's box, reaching down onto the second line's top
    /// sample row only: it covers the first phone and grazes the second.
    private static func lineBox(_ first: SearchResult, _ second: SearchResult,
                                source: RedactionRegion.Source = .detectedPII(kind: .phone)) -> RedactionRegion {
        let f = first.normalizedRect, s = second.normalizedRect
        let reach = s.maxY - s.height * 0.12
        return RedactionRegion(id: UUID(), normalizedRect: CGRect(x: min(f.minX, s.minX) - 0.01, y: reach,
                               width: max(f.maxX, s.maxX) - min(f.minX, s.minX) + 0.02, height: f.maxY + 0.002 - reach),
                               source: source)
    }

    private static func scanRequest(_ categories: Set<PIICategory> = [.phone], deselected: [SearchResult],
                                     appliedPages: Set<Int> = [0]) -> SearchRecheckRequest {
        SearchRecheckRequest(
            record: AppliedSearchRecord(query: AppliedSearchQuery(kind: .piiScan(categories: categories), options: SearchOptions(includeOCR: false)),
                                        foundCount: 2),
            appliedCount: 1, appliedPages: appliedPages, origin: .applied, deselected: deselected)
    }

    @Test("Grazed by the neighbour's box, its own box deleted: no shortfall, one match with no box on page 1, ATTENTION with the line")
    func grazedBoxDeleted() async throws {
        let doc = try #require(PDFDocument(data: RegionCoverageUnselectedTests.twoPhoneLines()))
        let (first, second) = try await Self.phones(doc)
        try #require(first.normalizedRect.minY > second.normalizedRect.maxY, "the first line sits above the second")
        let source = SendablePDFDocument(doc)
        let regions = [0: [Self.lineBox(first, second)]]
        let request = Self.scanRequest(deselected: [])

        let coverage = try await RegionCoverage.check(source: source, requests: [request], regions: regions)
        #expect(coverage.shortfalls.isEmpty && coverage.comparedMatches == 2 && coverage.untouchedMatches == 0, "\(coverage)")
        #expect(coverage.excusedMatches == 1, "the second phone is grazed, not covered: \(coverage)")
        #expect(coverage.unboxedScanMatches == 1 && coverage.unboxedPages == [0], "\(coverage)")

        let layer = try await SearchRecheck().run(outputDocument: source, requests: [request], sourceDocument: source, regions: regions)
        guard case .attention(let message) = layer.status else { Issue.record("expected ATTENTION, got \(layer.status)"); return }
        #expect(message == "1 match has no redaction box on page 1")
        #expect(layer.copyOverride?.detail.hasSuffix(Self.deletedSentence) == true)
        #expect(layer.pageReferences == [0])
    }

    @Test("The same grazed match unticked: excused, no match with no box, and PASS counts only the one match a box covers")
    func grazedUnticked() async throws {
        let doc = try #require(PDFDocument(data: RegionCoverageUnselectedTests.twoPhoneLines()))
        let (first, second) = try await Self.phones(doc)
        let source = SendablePDFDocument(doc)
        let regions = [0: [Self.lineBox(first, second)]]
        let request = Self.scanRequest(deselected: [second])

        let coverage = try await RegionCoverage.check(source: source, requests: [request], regions: regions)
        #expect(coverage.shortfalls.isEmpty && coverage.comparedMatches == 2 && coverage.excusedMatches == 1, "\(coverage)")
        #expect(coverage.unboxedScanMatches == 0 && coverage.unboxedPages.isEmpty, "\(coverage)")

        let layer = try await SearchRecheck().run(outputDocument: source, requests: [request], sourceDocument: source, regions: regions)
        #expect(layer.status == .pass, "got \(layer.status)")
        #expect(layer.copyOverride?.short == "No typed searches to re-run; the applied scan's 1 match was compared with its box on the original pages — it is covered.")
    }

    @Test("A typed match a neighbour's box grazes keeps the excuse: no shortfall and no match with no box")
    func typedGrazedKeepsExcuse() async throws {
        let doc = try #require(PDFDocument(data: RegionCoverageUnselectedTests.twoPhoneLines()))
        let (first, second) = try await Self.phones(doc)
        let source = SendablePDFDocument(doc)
        let regions = [0: [Self.lineBox(first, second, source: .manual)]]
        let request = SearchRecheckRequest(
            record: AppliedSearchRecord(query: AppliedSearchQuery(kind: .text("555-01"), options: SearchOptions(includeOCR: false)),
                                        foundCount: 2),
            appliedCount: 1, appliedPages: [0], origin: .applied, deselected: [])

        let coverage = try await RegionCoverage.check(source: source, requests: [request], regions: regions)
        #expect(coverage.comparedMatches == 2 && coverage.excusedMatches == 1, "\(coverage)")
        #expect(coverage.shortfalls.isEmpty && coverage.unboxedScanMatches == 0 && coverage.unboxedPages.isEmpty, "\(coverage)")
    }

    @Test("One match with no box that both of two applied scans' re-runs return counts once, on its page")
    func twoScansOneUnboxedMatch() async throws {
        let doc = try #require(PDFDocument(data: RegionCoverageUnselectedTests.twoPhoneLines()))
        let (first, _) = try await Self.phones(doc)
        let source = SendablePDFDocument(doc)
        let regions = [0: [RedactionRegion(id: UUID(), normalizedRect: first.normalizedRect.insetBy(dx: -0.004, dy: -0.002),
                                           source: .detectedPII(kind: .phone))]]
        let requests = [Self.scanRequest([.phone], deselected: []), Self.scanRequest([.phone, .email], deselected: [])]

        let coverage = try await RegionCoverage.check(source: source, requests: requests, regions: regions)
        #expect(coverage.comparedMatches == 4 && coverage.untouchedMatches == 2, "both scans' re-runs return both phones: \(coverage)")
        #expect(coverage.unboxedScanMatches == 1 && coverage.unboxedPages == [0], "\(coverage)")

        let layer = try await SearchRecheck().run(outputDocument: source, requests: requests, sourceDocument: source, regions: regions)
        guard case .attention(let message) = layer.status else { Issue.record("expected ATTENTION, got \(layer.status)"); return }
        #expect(message == "1 match has no redaction box on page 1")
    }

    @Test("On a skipped page, a box grazing the match is not its box: one match with no box on page 2; a box that covers it is")
    func skippedPageGrazed() async throws {
        let doc = try #require(PDFDocument(data: RegionCoverageNoBoxPageTests.phonePerPage()))
        let mode = SearchMode.piiScan(categories: [.phone], options: SearchOptions(includeOCR: false))
        var found: [SearchResult] = []
        for await r in DocumentSearcher().search(SendablePDFDocument(doc), mode: mode, progress: { _, _ in }) { found.append(r) }
        let first = try #require(found.first { $0.pageIndex == 0 }, "\(found.map(\.matchedText))")
        let second = try #require(found.first { $0.pageIndex == 1 }, "\(found.map(\.matchedText))")
        let source = SendablePDFDocument(doc)
        let own = RedactionRegion(id: UUID(), normalizedRect: first.normalizedRect.insetBy(dx: -0.004, dy: -0.002),
                                  source: .detectedPII(kind: .phone))
        var half = second.normalizedRect.insetBy(dx: -0.004, dy: -0.002)
        half.size.width *= 0.5
        let grazing = RedactionRegion(id: UUID(), normalizedRect: half, source: .manual)
        let request = Self.scanRequest(deselected: [])

        let coverage = try await RegionCoverage.check(source: source, requests: [request], regions: [0: [own], 1: [grazing]])
        #expect(coverage.unboxedScanMatches == 1 && coverage.unboxedPages == [1], "\(coverage)")
        let layer = try await SearchRecheck().run(outputDocument: source, requests: [request], sourceDocument: source,
                                                  regions: [0: [own], 1: [grazing]])
        guard case .attention(let message) = layer.status else { Issue.record("expected ATTENTION, got \(layer.status)"); return }
        #expect(message == "1 match has no redaction box on page 2")
        #expect(layer.pageReferences == [1])

        let unticked = try await RegionCoverage.check(source: source, requests: [Self.scanRequest(deselected: [second])],
                                                      regions: [0: [own], 1: [grazing]])
        #expect(unticked.unboxedScanMatches == 0, "\(unticked)")
        let whole = RedactionRegion(id: UUID(), normalizedRect: second.normalizedRect.insetBy(dx: -0.004, dy: -0.002), source: .manual)
        let covered = try await RegionCoverage.check(source: source, requests: [request], regions: [0: [own], 1: [whole]])
        #expect(covered.unboxedScanMatches == 0, "\(covered)")
    }

    @Test("fold: beside a match that remains, the no-box clause follows the could-not-be-checked clause, joined with a semicolon")
    func foldClauseOrder() {
        let requests = [TestFixtures.textRequest("Delia")]
        let observations = [
            SearchRecheck.PageObservation(
                pageIndex: 0, route: .textLayer, regexTimedOut: false,
                counts: [0: .init(remaining: 1, hitCap: false, perTerm: [:], timedOut: false)], textLayerRead: true),
            SearchRecheck.PageObservation(
                pageIndex: 1, route: .textLayer, regexTimedOut: false,
                counts: [0: .init(remaining: 0, hitCap: false, perTerm: [:], timedOut: true)], textLayerRead: true),
        ]
        let folded = SearchRecheck.fold(requests: requests, observations: observations, pageCount: 2,
                                        unboxed: SearchRecheck.Unboxed(count: 1, pages: [1]))
        #expect(TestFixtures.message(of: folded.status)
                == "Re-ran 1 search — 1 match remains on page 1, 1 page could not be checked: 2 (the pattern took too long); 1 match has no redaction box on page 2")
        #expect(folded.copyOverride?.detail.hasSuffix(Self.deletedSentence) == true)
    }
}
