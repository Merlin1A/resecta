import Testing
import Foundation
import PDFKit
@testable import RedactionEngine

/// A never-flag term drops only the match whose text equals it. A match the
/// term drops takes no part in the overlap step, so it never wins a group and
/// takes the group's other matches with it: an earlier line the address
/// pattern's match reaches is still boxed when the assembled address that
/// would have won is on the list. On both of Scan's legs: the text layer, and
/// the page's picture read by Vision.
@Suite("A never-flag term drops its own match, not the matches it overlaps")
struct ScanNeverFlagOverlapTests {
    typealias D = ScanDuplicateAddressTests
    typealias O = ScanOverlapTailTests

    /// The assembled address's own text, on the list.
    static func neverFlagTheAddress() -> UserTermsIndex {
        UserTermsIndex(matcher: .compile(alwaysFlag: [], neverFlag: [UserTerm(pattern: D.oneLine, isRegex: false)]))
    }

    /// The counts the overlap step reports, summed over the run.
    final class Overlaps: @unchecked Sendable {
        private let lock = NSLock()
        private var counts: [PIICategory: Int] = [:]
        func add(_ more: [PIICategory: Int]) { lock.withLock { counts.merge(more, uniquingKeysWith: +) } }
        var total: [PIICategory: Int] { lock.withLock { counts } }
    }

    static func scan(_ doc: PDFDocument, terms: UserTermsIndex?, overlaps: Overlaps? = nil) async -> [SearchResult] {
        let searcher = DocumentSearcher()
        await searcher.setUserTerms(terms)
        if let overlaps { await searcher.setOverlapSink { overlaps.add($0) } }
        var options = SearchOptions()
        options.includeOCR = false
        var hits: [SearchResult] = []
        for await r in searcher.search(SendablePDFDocument(doc), mode: .piiScan(categories: [.address], options: options),
                                       progress: { _, _ in }) {
            hits.append(r)
        }
        return hits
    }

    /// The page ScanOverlapTailTests scans: "57 Oak Avenue" above the
    /// one-line address, as page content.
    static let twoLines = [D.line(72, 600, O.street), D.line(72, 500, D.oneLine)].joined(separator: "\n")

    /// The document is made here, from the page's content, so its page is
    /// this call's own when it is handed to the searcher.
    static func scanPicture(_ content: String, terms: UserTermsIndex?) async throws -> (hits: [SearchResult], read: [String]) {
        let doc = try ContentGlyphWalkTests.document(content)
        let page = try #require(doc.page(at: 0))
        let searcher = DocumentSearcher()
        await searcher.setUserTerms(terms)
        let hits = await searcher._testScanPagePIIViaOCR(page: SendablePDFPage(page), pageIndex: 0, categories: [.address])
        let read = await searcher.ocrLines(for: page, pageIndex: 0).map(\.text)
        return (hits, read)
    }

    @Test("With the address on the never-flag list, the earlier line the pattern's match reaches is still boxed")
    func earlierLineBoxedWhenTheAddressIsNeverFlagged() async throws {
        let hits = await Self.scan(try O.page(), terms: Self.neverFlagTheAddress())
        #expect(hits.contains { D.covers($0, O.streetLine) }, "the earlier line is boxed: \(O.show(hits))")
        #expect(!hits.contains { $0.matchedText == D.oneLine }, "the never-flagged address is not listed: \(O.show(hits))")
    }

    @Test("On the picture leg too, the earlier line is still boxed with the address on the never-flag list")
    func earlierLineBoxedWhenTheAddressIsNeverFlaggedOnThePictureLeg() async throws {
        // Both lines read word for word first, so a misreading is not taken
        // for the fault.
        let (hits, read) = try await Self.scanPicture(Self.twoLines, terms: Self.neverFlagTheAddress())
        try #require(read.contains(O.street) && read.contains(D.oneLine), "Vision reads both lines word for word: \(read)")
        #expect(hits.contains { D.covers($0, O.streetLine) }, "the earlier line is boxed: \(O.show(hits))")
        #expect(!hits.contains { $0.matchedText == D.oneLine }, "the never-flagged address is not listed: \(O.show(hits))")
    }

    @Test("A never-flagged address on its own line is still dropped, on both legs")
    func neverFlaggedAddressAloneIsDropped() async throws {
        let alone = D.line(72, 500, D.oneLine)
        let text = await Self.scan(try ContentGlyphWalkTests.document(alone), terms: Self.neverFlagTheAddress())
        #expect(!text.contains { D.covers($0, D.oneLineAt(500)) }, "text leg: \(O.show(text))")
        let (picture, read) = try await Self.scanPicture(alone, terms: Self.neverFlagTheAddress())
        try #require(read.contains(D.oneLine), "Vision reads the line word for word: \(read)")
        #expect(!picture.contains { D.covers($0, D.oneLineAt(500)) }, "picture leg: \(O.show(picture))")
    }

    @Test("The overlap step's count leaves out the match the user's term dropped")
    func overlapCountLeavesOutTheNeverFlaggedMatch() async throws {
        // Without terms, the assembled address and the pattern's match make
        // one group with one loser (required first, so the page is the scene).
        let plain = Overlaps()
        _ = await Self.scan(try O.page(), terms: nil, overlaps: plain)
        try #require(plain.total[.address] == 1, "one address loser without terms: \(plain.total)")
        let listed = Overlaps()
        _ = await Self.scan(try O.page(), terms: Self.neverFlagTheAddress(), overlaps: listed)
        #expect((listed.total[.address] ?? 0) == 0, "no address loser counted once the winner is never-flagged: \(listed.total)")
    }
}
