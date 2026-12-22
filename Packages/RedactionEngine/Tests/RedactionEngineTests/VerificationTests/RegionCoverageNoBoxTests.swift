import Testing
import Foundation
import PDFKit
@testable import RedactionEngine

// A match of an applied scan that no box touches is left unselected only when
// it is on that request's unticked list. One that is not has no box at all — a
// box deleted after the apply — and the Search Re-check reports it at
// ATTENTION: "1 match has no redaction box on page 1". The PASS line appears
// only when every match has a box, and counts the matches a box covers. Beside
// a partly covered match the FAIL leads and the no-box clause joins it. A typed
// search is unchanged: its re-run on the output reports a match that remains,
// whether its box was deleted or its result unticked.

@Suite("Coverage check: a Scan match with no box that was not unticked reads attention", .tags(.search))
struct RegionCoverageNoBoxTests {

    private static let doc = RegionCoverageUnselectedTests.twoPhoneLines()
    private static let deletedSentence = "If you deleted the box yourself, nothing more is needed."

    private static func scanResults(_ doc: PDFDocument) async throws -> (first: SearchResult, second: SearchResult) {
        let mode = SearchMode.piiScan(categories: [.phone], options: SearchOptions(includeOCR: false))
        var found: [SearchResult] = []
        for await r in DocumentSearcher().search(SendablePDFDocument(doc), mode: mode, progress: { _, _ in }) { found.append(r) }
        let first = try #require(found.first { $0.matchedText.contains("0100") }, "\(found.map(\.matchedText))")
        let second = try #require(found.first { $0.matchedText.contains("0199") }, "\(found.map(\.matchedText))")
        return (first, second)
    }

    private static func typedResult(_ doc: PDFDocument, _ text: String) async throws -> SearchResult {
        var found: [SearchResult] = []
        let mode = SearchMode.text(text, options: SearchOptions(includeOCR: false))
        for await r in DocumentSearcher().search(SendablePDFDocument(doc), mode: mode, progress: { _, _ in }) { found.append(r) }
        return try #require(found.first, "typed search for \(text) found nothing")
    }

    private static func box(over result: SearchResult, source: RedactionRegion.Source = .detectedPII(kind: .phone),
                            widthFraction: CGFloat = 1) -> RedactionRegion {
        var rect = result.normalizedRect
        rect.size.width *= widthFraction
        return RedactionRegion(id: UUID(), normalizedRect: widthFraction < 1 ? rect : rect.insetBy(dx: -0.004, dy: -0.002),
                               source: source)
    }

    private static func scanRequest(deselected: [SearchResult], applied: Int) -> SearchRecheckRequest {
        SearchRecheckRequest(
            record: AppliedSearchRecord(query: AppliedSearchQuery(kind: .piiScan(categories: [.phone]), options: SearchOptions(includeOCR: false)),
                                        foundCount: 2),
            appliedCount: applied, appliedPages: [0], origin: .applied, deselected: deselected)
    }

    private static func typedRequest(_ text: String, deselected: [SearchResult]) -> SearchRecheckRequest {
        SearchRecheckRequest(
            record: AppliedSearchRecord(query: AppliedSearchQuery(kind: .text(text), options: SearchOptions(includeOCR: false)),
                                        foundCount: 1),
            appliedCount: deselected.isEmpty ? 1 : 0, appliedPages: [0], origin: .applied, deselected: deselected)
    }

    // MARK: - A scan

    @Test("A scan with one box deleted: the coverage check counts one match with no box on page 1, and the Re-check reads ATTENTION with the line; the detail ends with the deleted-box sentence")
    func scanBoxDeleted() async throws {
        let doc = try #require(PDFDocument(data: Self.doc))
        let (first, _) = try await Self.scanResults(doc)
        let source = SendablePDFDocument(doc)
        let regions = [0: [Self.box(over: first)]]
        let request = Self.scanRequest(deselected: [], applied: 1)

        let coverage = try await RegionCoverage.check(source: source, requests: [request], regions: regions)
        #expect(coverage.shortfalls.isEmpty, "\(coverage)")
        #expect(coverage.comparedMatches == 2 && coverage.untouchedMatches == 1, "\(coverage)")
        #expect(coverage.unboxedScanMatches == 1 && coverage.unboxedPages == [0], "\(coverage)")

        let layer = try await SearchRecheck().run(outputDocument: source, requests: [request], sourceDocument: source, regions: regions)
        guard case .attention(let message) = layer.status else { Issue.record("expected ATTENTION, got \(layer.status)"); return }
        #expect(message == "1 match has no redaction box on page 1")
        #expect(layer.copyOverride?.short == "1 match has no redaction box on page 1")
        #expect(layer.copyOverride?.detail == "\(SearchRecheck.detailLead) \(SearchRecheck.coverageLead) 1 match has no redaction box on page 1. \(Self.deletedSentence)")
        #expect(layer.pageReferences == [0])
    }

    @Test("A scan with the same match unticked: no attention, and the PASS line counts the one match a box covers")
    func scanMatchUnticked() async throws {
        let doc = try #require(PDFDocument(data: Self.doc))
        let (first, second) = try await Self.scanResults(doc)
        let source = SendablePDFDocument(doc)
        let regions = [0: [Self.box(over: first)]]
        let request = Self.scanRequest(deselected: [second], applied: 1)

        let coverage = try await RegionCoverage.check(source: source, requests: [request], regions: regions)
        #expect(coverage.untouchedMatches == 1 && coverage.unboxedScanMatches == 0 && coverage.unboxedPages.isEmpty, "\(coverage)")

        let layer = try await SearchRecheck().run(outputDocument: source, requests: [request], sourceDocument: source, regions: regions)
        #expect(layer.status == .pass, "got \(layer.status)")
        #expect(layer.copyOverride?.short == "No typed searches to re-run; the applied scan's 1 match was compared with its box on the original pages — it is covered.")

        let both = try await SearchRecheck().run(outputDocument: source, requests: [Self.scanRequest(deselected: [], applied: 2)],
                                                 sourceDocument: source, regions: [0: [Self.box(over: first), Self.box(over: second)]])
        #expect(both.status == .pass, "got \(both.status)")
        #expect(both.copyOverride?.short == "No typed searches to re-run; the applied scan's 2 matches were compared with their boxes on the original pages — all are covered.")
    }

    /// Both matches were left unticked and the one box is drawn by hand
    /// elsewhere, so the coverage check compared two and covered none. A search
    /// that listed nothing asks about its own word only, and must not turn that
    /// into a pass.
    @Test("A scan with no match covered could not be verified, alone and beside a search that listed nothing")
    func scanCoversNothingBesideAnEmptySearch() async throws {
        let doc = try #require(PDFDocument(data: Self.doc))
        let (first, second) = try await Self.scanResults(doc)
        let source = SendablePDFDocument(doc)
        let hand = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.6, y: 0.1, width: 0.2, height: 0.05), source: .manual)
        let scan = Self.scanRequest(deselected: [first, second], applied: 1)
        let empty = try #require(SearchRecheckRequest.forSearchThatListedNothing(
            AppliedSearchQuery(kind: .text("Dunmore"), options: SearchOptions(includeOCR: false))))

        let coverage = try await RegionCoverage.check(source: source, requests: [scan], regions: [0: [hand]])
        try #require(coverage.comparedMatches == 2 && coverage.untouchedMatches == 2 && coverage.unboxedScanMatches == 0, "\(coverage)")

        for requests in [[scan], [scan, empty], [empty, scan]] {
            let layer = try await SearchRecheck().run(outputDocument: source, requests: requests, sourceDocument: source, regions: [0: [hand]])
            #expect(layer.status.isWarn, "\(requests.map(\.origin)): \(layer.status)")
            let message = TestFixtures.message(of: layer.status) ?? ""
            #expect(message.lowercased().contains(SearchRecheck.coverageNoMatchClause), "\(message)")
        }

        // With one match covered the empty search adds no warning.
        let covered = try await SearchRecheck().run(
            outputDocument: source, requests: [Self.scanRequest(deselected: [second], applied: 1), empty],
            sourceDocument: source, regions: [0: [Self.box(over: first)]])
        #expect(covered.status == .pass, "\(covered.status)")
    }

    /// The match was read and its box is elsewhere: the failure says so, and
    /// no sentence beside it may say that the re-run read no match.
    @Test("A scan whose one box stands clear of its match fails, alone and beside a search that listed nothing, and says nothing else")
    func scanBoxClearOfItsMatchBesideAnEmptySearch() async throws {
        let doc = try #require(PDFDocument(data: Self.doc))
        let (first, second) = try await Self.scanResults(doc)
        let source = SendablePDFDocument(doc)
        let moved = RedactionRegion(id: UUID(), normalizedRect: Self.box(over: second).normalizedRect.offsetBy(dx: 0, dy: -0.4),
                                    source: .detectedPII(kind: .phone))
        let scan = Self.scanRequest(deselected: [first], applied: 1)
        let empty = try #require(SearchRecheckRequest.forSearchThatListedNothing(
            AppliedSearchQuery(kind: .text("Dunmore"), options: SearchOptions(includeOCR: false))))

        let coverage = try await RegionCoverage.check(source: source, requests: [scan], regions: [0: [moved]])
        try #require(coverage.shortfalls.count == 1 && coverage.comparedMatches == 2 && coverage.untouchedMatches == 2
            && coverage.unboxedScanMatches == 0, "\(coverage)")

        for requests in [[scan], [scan, empty]] {
            let layer = try await SearchRecheck().run(outputDocument: source, requests: requests, sourceDocument: source, regions: [0: [moved]])
            #expect(layer.status.isFail, "\(requests.map(\.origin)): \(layer.status)")
            #expect(layer.partSentence == nil, "\(requests.map(\.origin)): \(layer.partSentence ?? "")")
        }
    }

    // MARK: - A typed search

    @Test("A typed search with its box deleted: no no-box count; the output re-run's remaining line stands alone, as before")
    func typedBoxDeleted() async throws {
        let doc = try #require(PDFDocument(data: Self.doc))
        let (first, _) = try await Self.scanResults(doc)
        _ = try await Self.typedResult(doc, "555-0199")
        let source = SendablePDFDocument(doc)
        // The page keeps a box (the first phone's), so its matches are compared.
        let regions = [0: [Self.box(over: first, source: .manual)]]
        let request = Self.typedRequest("555-0199", deselected: [])

        let coverage = try await RegionCoverage.check(source: source, requests: [request], regions: regions)
        #expect(coverage.unboxedScanMatches == 0 && coverage.unboxedPages.isEmpty, "\(coverage)")

        let layer = try await SearchRecheck().run(outputDocument: source, requests: [request], sourceDocument: source, regions: regions)
        guard case .attention(let message) = layer.status else { Issue.record("expected ATTENTION, got \(layer.status)"); return }
        #expect(message == "Re-ran 1 search — 1 match remains on page 1")
        #expect(layer.copyOverride?.detail.contains(Self.deletedSentence) == false, "\(layer.copyOverride?.detail ?? "")")
    }

    @Test("A typed search with the same match unticked: no no-box count; the output re-run still reports the match that remains, as before")
    func typedMatchUnticked() async throws {
        let doc = try #require(PDFDocument(data: Self.doc))
        let (first, _) = try await Self.scanResults(doc)
        let typed = try await Self.typedResult(doc, "555-0199")
        let source = SendablePDFDocument(doc)
        let regions = [0: [Self.box(over: first, source: .manual)]]
        let request = Self.typedRequest("555-0199", deselected: [typed])

        let coverage = try await RegionCoverage.check(source: source, requests: [request], regions: regions)
        #expect(coverage.unboxedScanMatches == 0, "\(coverage)")

        let layer = try await SearchRecheck().run(outputDocument: source, requests: [request], sourceDocument: source, regions: regions)
        #expect(TestFixtures.message(of: layer.status) == "Re-ran 1 search — 1 match remains on page 1", "got \(layer.status)")
        #expect(layer.copyOverride?.detail.contains(Self.deletedSentence) == false)
    }

    // MARK: - Both together

    @Test("A partly covered match beside a match with no box: the FAIL leads and the no-box clause joins it")
    func partlyCoveredBesideNoBox() async throws {
        let doc = try #require(PDFDocument(data: Self.doc))
        let (first, _) = try await Self.scanResults(doc)
        let source = SendablePDFDocument(doc)
        let regions = [0: [Self.box(over: first, widthFraction: 0.6)]]
        let request = Self.scanRequest(deselected: [], applied: 1)

        let layer = try await SearchRecheck().run(outputDocument: source, requests: [request], sourceDocument: source, regions: regions)
        guard case .fail(let message) = layer.status else { Issue.record("expected FAIL, got \(layer.status)"); return }
        #expect(message == "1 match is only partly covered by its redaction box on page 1; 1 match has no redaction box on page 1")
        #expect(layer.copyOverride?.detail.hasSuffix(Self.deletedSentence) == true)
        #expect(layer.pageReferences == [0])
    }

    @Test("fold: Scan matches with no box read ATTENTION alone beside a typed search with none remaining, join its remaining line when it has one, and nothing moves when there are none")
    func foldNoBox() {
        let requests = [TestFixtures.textRequest("Delia")]
        func observation(_ page: Int, remaining: Int) -> SearchRecheck.PageObservation {
            SearchRecheck.PageObservation(
                pageIndex: page, route: .textLayer, regexTimedOut: false,
                counts: [0: .init(remaining: remaining, hitCap: false, perTerm: [:], timedOut: false)],
                textLayerRead: true)
        }
        let alone = SearchRecheck.fold(requests: requests, observations: [observation(0, remaining: 0), observation(1, remaining: 0)],
                                       pageCount: 2, unboxed: SearchRecheck.Unboxed(count: 3, pages: [0, 1]))
        #expect(alone.status == .attention(""))
        #expect(TestFixtures.message(of: alone.status) == "3 matches have no redaction box on 2 pages: 1, 2")
        #expect(alone.queryLines?.count == 1 && alone.pageReferences == [0, 1])
        #expect(alone.copyOverride?.detail.hasSuffix(Self.deletedSentence) == true)

        let beside = SearchRecheck.fold(requests: requests, observations: [observation(0, remaining: 1), observation(1, remaining: 0)],
                                        pageCount: 2, unboxed: SearchRecheck.Unboxed(count: 1, pages: [1]))
        #expect(TestFixtures.message(of: beside.status)
                == "Re-ran 1 search — 1 match remains on page 1; 1 match has no redaction box on page 2")
        #expect(beside.pageReferences == [0, 1])
        #expect(beside.copyOverride?.detail.hasSuffix(Self.deletedSentence) == true)

        let none = SearchRecheck.fold(requests: requests, observations: [observation(0, remaining: 0), observation(1, remaining: 0)],
                                      pageCount: 2)
        #expect(none.status == .pass)
    }
}
