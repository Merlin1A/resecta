import Testing
import Foundation
import CoreGraphics
import CoreText
import PDFKit
@testable import RedactionEngine

// The Search Re-check's coverage check re-runs an applied Scan on the
// original pages. Its re-run lists exactly the matches Scan listed before
// Scan's uncorrected reading of a recognised line: a match only that
// reading lists could excuse a box that drifted off its own match, and its
// extra results could move the result limit past a later page's match.
// Vision-backed: the pages are pictures of text with no text layer. The
// correction leaves "Home Phone: (208) 555-0147" as it is, and reads
// "Call 515-555-0181" as SIS-SSS-OIBI, so only the uncorrected reading
// lists that number (ScanUncorrectedReadingTests.lines).
//
// A limit, on the safe side: a box placed over a match only the
// uncorrected reading lists has no match in the re-run, so the check reads
// it as drifted and reports it (a FAIL on an export whose box is right).
// driftedBoxOverAnUncorrectedOnlyMatch is that layout.

@Suite("The coverage check's re-run leaves out Scan's uncorrected reading", .serialized)
struct ScanUncorrectedCoverageTests {

    /// A picture page of text lines, top to bottom.
    static func linesImage(_ lines: [String]) throws -> CGImage {
        let width = 1200, height = 1500
        let ctx = try #require(createBitmapContext(width: width, height: height))
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        ctx.textMatrix = .identity
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 64, nil)
        for (i, text) in lines.enumerated() {
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: text, attributes: [kCTFontAttributeName as NSAttributedString.Key: font]))
            ctx.textPosition = CGPoint(x: CGFloat(width) * 0.04, y: CGFloat(height) * (0.7 - 0.2 * CGFloat(i)))
            CTLineDraw(line, ctx)
        }
        return try #require(ctx.makeImage())
    }

    static func phoneScan(pages: Set<Int>) -> SearchRecheckRequest {
        SearchRecheckRequest(
            record: AppliedSearchRecord(
                query: AppliedSearchQuery(kind: .piiScan(categories: [.phone]), options: SearchOptions()),
                foundCount: 1),
            appliedCount: 1, appliedPages: pages, origin: .applied)
    }

    /// Scan for phones as the app runs it (the uncorrected reading on).
    static func scan(_ doc: PDFDocument) async -> [SearchResult] {
        let stream = DocumentSearcher().search(
            SendablePDFDocument(doc),
            mode: .piiScan(categories: [.phone], options: SearchOptions(includeOCR: true)),
            progress: { _, _ in })
        var out: [SearchResult] = []
        for await result in stream { out.append(result) }
        return out
    }

    @Test("A phone's box drifted onto a number only the uncorrected reading lists: the drift is still reported")
    func driftedBoxOverAnUncorrectedOnlyMatch() async throws {
        let image = try Self.linesImage(["Home Phone: (208) 555-0147", "Call 515-555-0181"])
        let (doc, url) = try await TestFixtures.imagePagesPDF([image], size: CGSize(width: 1200, height: 1500))
        defer { try? FileManager.default.removeItem(at: url) }
        let hits = await Self.scan(doc)
        print("[SCAN-COVERAGE] scan: \(hits.map { "\($0.matchedText) \($0.normalizedRect)" })")
        _ = try #require(hits.first { $0.matchedText.contains("208") }, "the corrected reading lists the first phone")
        let only = try #require(hits.first { $0.matchedText.contains("515") }, "only the uncorrected reading lists the second")
        // The box placed for the first phone, drifted down onto the second line.
        let drifted = RedactionRegion(id: UUID(), normalizedRect: only.normalizedRect.insetBy(dx: -0.005, dy: -0.005),
                                      source: .detectedPII(kind: .phone))
        let coverage = try await RegionCoverage.check(
            source: SendablePDFDocument(doc), requests: [Self.phoneScan(pages: [0])], regions: [0: [drifted]])
        print("[SCAN-COVERAGE] drifted: \(coverage.shortfalls) compared \(coverage.comparedMatches)")
        #expect(!coverage.shortfalls.isEmpty, "the drifted box is reported, as before the uncorrected reading")
        #expect(coverage.comparedMatches == 1, "the re-run compares the corrected reading's match only")
    }

    @Test("Scan's uncorrected-only additions take no place under the result limit: at a limit of the first page's two results, the later page's phone is still listed and boxed, and its partly covered box is compared and reported")
    func laterPageMatchPastTheLimit() async throws {
        let first = try Self.linesImage(["Home Phone: (208) 555-0147", "Call 515-555-0181"])
        let second = try Self.linesImage(["Home Phone: (208) 555-0147"])
        let (doc, url) = try await TestFixtures.imagePagesPDF([first, second], size: CGSize(width: 1200, height: 1500))
        defer { try? FileManager.default.removeItem(at: url) }
        let all = await Self.scan(doc)
        print("[SCAN-COVERAGE] scan: \(all.map { "p\($0.pageIndex) \($0.matchedText)" })")
        let later = try #require(all.first { $0.pageIndex == 1 && $0.matchedText.contains("208") })
        let firstPage = all.filter { $0.pageIndex == 0 }.count
        try #require(firstPage == 2, "the first page lists the corrected phone and the uncorrected-only one")
        // A limit of the first page's two results. The uncorrected-only
        // addition counts apart from the limit, so the corrected reading's
        // results alone fill it: page 2's phone takes the place it has
        // without the uncorrected reading, listed and boxed.
        let cap = firstPage
        let capped = await DocumentSearcher.$resultCapOverride.withValue(cap) { await Self.scan(doc) }
        let listedLater = capped.first { $0.pageIndex == 1 && $0.matchedText.contains("208") }
        #expect(listedLater != nil, "at this limit Scan still reaches page 2 and lists its phone")
        #expect(listedLater?.hasBox == true, "and gives it a box")
        #expect(capped.contains { $0.pageIndex == 0 && $0.matchedText.contains("515") && $0.isUncorrectedReadingAddition },
                "the addition is listed too, marked")
        // The later match 60% covered by its box.
        let rect = later.normalizedRect
        let box = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: rect.minX, y: rect.minY, width: rect.width * 0.6, height: rect.height),
                                  source: .detectedPII(kind: .phone))
        let coverage = try await DocumentSearcher.$resultCapOverride.withValue(cap) {
            try await RegionCoverage.check(
                source: SendablePDFDocument(doc), requests: [Self.phoneScan(pages: [1])], regions: [1: [box]])
        }
        print("[SCAN-COVERAGE] later page: \(coverage.shortfalls) compared \(coverage.comparedMatches)")
        #expect(coverage.shortfalls.map(\.pageIndex) == [1], "the partly covered match on page 2 is compared and reported")
    }

    /// One page's results as Scan hands them to its capped emission, built
    /// here: corrected-reading matches, uncorrected-reading additions and
    /// matches listed beside the rest, one of each kind over two lines.
    @Test("Scan's capped emission counts matches, each kind under its own limit: at a limit of three, a match over two lines counts once, an addition never takes a counted place, and the first new match of each kind past its limit is dropped")
    func scanEmissionCountsMatchesByKind() async {
        func piece(_ text: String, occurrence: UUID? = nil, addition: Bool = false, beside: Bool = false) -> SearchResult {
            var r = SearchResult(pageIndex: 0, normalizedRect: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.01), matchedText: text,
                                 contextSnippet: text, source: .ocr(confidence: 0.9), term: "Phone", piiCategory: .phone,
                                 occurrenceID: occurrence)
            r.isUncorrectedReadingAddition = addition
            return r.addedBeside(beside)
        }
        let addedPair = UUID(), countedPair = UUID(), besidePair = UUID()
        let page = [
            piece("c1"), piece("a1", occurrence: addedPair, addition: true), piece("a1", occurrence: addedPair, addition: true),
            piece("c2", occurrence: countedPair), piece("c2", occurrence: countedPair), piece("c3"),
            piece("b1", beside: true), piece("b2", occurrence: besidePair, beside: true), piece("b2", occurrence: besidePair, beside: true),
            piece("a2", addition: true), piece("c4"), piece("a3", addition: true), piece("a4", addition: true),
            piece("b3", addition: true, beside: true), piece("b4", beside: true),
        ]
        let (stream, continuation) = AsyncStream<SearchResult>.makeStream()
        var total = 0, additions = 0, added = 0, withoutAccents = 0
        let searcher = DocumentSearcher()
        await DocumentSearcher.$resultCapOverride.withValue(3) {
            await searcher.emitCappedScan(page, into: continuation, total: &total, additions: &additions, added: &added, withoutAccents: &withoutAccents)
        }
        continuation.finish()
        var listed: [String] = []
        for await result in stream { listed.append(result.matchedText) }
        #expect(listed == ["c1", "a1", "a1", "c2", "c2", "c3", "b1", "b2", "b2", "a2", "a3", "b3"], "\(listed)")
        #expect(total == 3 && additions == 3 && added == 3, "matches counted: \(total), additions: \(additions), beside: \(added)")
    }
}
