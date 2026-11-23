import Testing
import Foundation
import PDFKit
@testable import RedactionEngine

// The coverage check's re-run on a page text recognition reads no line on:
// the searcher reports the read as `.ocr` with an empty read over ink, which
// the search's own account counts as not read (`AccountOfWhatWasRead`). The
// check counts such a page under a box as unread (a Needs review naming the
// page), never as a page with no match. A page recognition reads words on
// stays read.

@Suite("Search Re-check coverage: an empty read over ink", .tags(.search))
struct RegionCoverageEmptyReadTests {

    /// Over the right 60 % of the scanned fixture's picture (50, 520, 300 x
    /// 150 on a 612 x 792 page), as `RegionCoverageNotAnalysedPageTests`
    /// places it; on the drawn-shape page it only puts the page in question.
    static func box() -> RedactionRegion {
        RegionCoverageNotAnalysedPageTests.box()
    }

    @Test("Recognition on: a page whose read returns no line over ink is unread under a box; a page it reads words on is not")
    func emptyReadOverInkIsUnread() async throws {
        try #require(PageInk.setting == nil, "while no floor is set an empty read is ink; a set floor changes this test")
        let shape = try #require(PDFDocument(data: TestFixtures.imageOnlyPDF()))
        try #require(TextLayerDetector.detectTextLayer(try #require(shape.page(at: 0))) == .none)
        let empty = try await RegionCoverage.check(
            source: SendablePDFDocument(shape),
            requests: [TestFixtures.textRequest("SEED", options: SearchOptions())],
            regions: [0: [Self.box()]])
        #expect(empty.unreadPages == [0], "recognition read no line over the drawn shape: unread, never passed; got \(empty)")
        #expect(empty.shortfalls.isEmpty, "\(empty)")
        #expect(empty.comparedMatches == 0, "\(empty)")

        let scanned = try #require(PDFDocument(data: TestFixtures.sparseHeaderScannedPagePDF(header: "Hdr", body: "SEED")))
        let read = try await RegionCoverage.check(
            source: SendablePDFDocument(scanned),
            requests: [TestFixtures.textRequest("SEED", options: SearchOptions())],
            regions: [0: [Self.box()]])
        #expect(read.unreadPages.isEmpty, "recognition read the word: the page is read; got \(read)")
        #expect(read.comparedMatches > 0, "\(read)")
    }
}
