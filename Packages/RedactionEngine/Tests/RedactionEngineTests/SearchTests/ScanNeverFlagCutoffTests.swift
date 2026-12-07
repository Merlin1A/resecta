import Testing
import Foundation
import PDFKit
@testable import RedactionEngine

/// With a never-flag term set, a match the term's own match overlapped is
/// judged by its own score alone: the term's match is left out before the
/// overlap step, as if it had never been read. So the address pattern's
/// match, which reaches an earlier line and loses its group only to the
/// assembled address, is boxed when the assembled address is on the list
/// and its own score clears the address cutoff, and not boxed when it does
/// not.
@Suite("With a never-flag term, a match it overlapped stands on its own score")
struct ScanNeverFlagCutoffTests {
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

    static func scan(_ doc: PDFDocument, terms: UserTermsIndex?, addressCutoff: Double? = nil,
                     overlaps: Overlaps? = nil) async -> [SearchResult] {
        let searcher = DocumentSearcher()
        await searcher.setUserTerms(terms)
        if let addressCutoff {
            await searcher.setThresholdVector(PresetThresholdVector(thresholdsByWireName: ["address": addressCutoff]))
        }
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

    /// The pattern's match's own score, read where it boxes the earlier line
    /// with the assembled address on the list and no cutoff set. Required
    /// first: without terms, the two make one group with one loser, so the
    /// pattern's match touched only the assembled address.
    static func patternScore() async throws -> Double {
        let plain = Overlaps()
        _ = await scan(try O.page(), terms: nil, overlaps: plain)
        try #require(plain.total[.address] == 1, "one address loser without terms: \(plain.total)")
        let hits = await scan(try O.page(), terms: neverFlagTheAddress())
        let pattern = try #require(hits.first { D.covers($0, O.streetLine) }, "the earlier line is boxed: \(O.show(hits))")
        return try #require(pattern.piiConfidence, "the pattern's match carries its score")
    }

    @Test("A never-flag term equal to the assembled address leaves the earlier line it overlaps boxed")
    func earlierLineBoxedWhenTheAssembledAddressIsNeverFlagged() async throws {
        let hits = await Self.scan(try O.page(), terms: Self.neverFlagTheAddress())
        #expect(hits.contains { D.covers($0, O.streetLine) }, "the earlier line is boxed: \(O.show(hits))")
        #expect(!hits.contains { $0.matchedText == D.oneLine }, "the never-flagged address is not listed: \(O.show(hits))")
    }

    @Test("Below the address cutoff, the match that touched only the never-flagged address is not boxed")
    func belowCutoffMatchIsNotBoxed() async throws {
        let score = try await Self.patternScore()
        let hits = await Self.scan(try O.page(), terms: Self.neverFlagTheAddress(), addressCutoff: score + 0.05)
        #expect(!hits.contains { D.covers($0, O.streetLine) }, "the earlier line is not boxed under a cutoff of \(score + 0.05): \(O.show(hits))")
        #expect(!hits.contains { $0.matchedText == D.oneLine }, "the never-flagged address is not listed: \(O.show(hits))")
    }

    @Test("At or above the address cutoff, that match is boxed")
    func aboveCutoffMatchIsBoxed() async throws {
        let score = try await Self.patternScore()
        let hits = await Self.scan(try O.page(), terms: Self.neverFlagTheAddress(), addressCutoff: score - 0.05)
        #expect(hits.contains { D.covers($0, O.streetLine) }, "the earlier line is boxed under a cutoff of \(score - 0.05): \(O.show(hits))")
        #expect(!hits.contains { $0.matchedText == D.oneLine }, "the never-flagged address is not listed: \(O.show(hits))")
    }
}
