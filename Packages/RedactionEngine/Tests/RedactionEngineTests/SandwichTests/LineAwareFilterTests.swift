import Testing
import Foundation
import PDFKit
import CoreGraphics
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
@testable import RedactionEngine

// The line-aware character filter, writer↔verifier spatial
// contract, and the Layer-7 count domain.
//
// The filter's safety-margin halo (±3pt) is larger than the inter-line gap
// of dense tabular layouts (measured 0.22–0.25pt on the sample statement),
// so a single-line region used to reach into neighboring lines it never
// touched — blanking spans there and swallowing whole label blocks at block
// scale. The filter gates the halo on the region's un-expanded rect
// intersecting the character's LINE BAND while keeping an unconditional 0pt
// floor; within a region's own lines the halo is unchanged. Layer 6 enforces
// the same two tiers on read-back characters, skipping synthesized
// whitespace, and Layer 7 counts non-whitespace on both sides.
//
// The sample-statement fixture is FULLY SYNTHETIC with a public value set
// (see TestHelpers), so test diagnostics MAY reference matched text (the
// synthetic-fixture logging exemption). Production logging rules (never
// document content, file paths, or redaction coordinates) are unchanged.

@Suite("Line-aware filter and verifier lockstep", .tags(.sandwich), .serialized)
struct LineAwareFilterTests {

    // MARK: - Geometry helpers (pure CharacterInfo — no PDFKit variance)

    /// A line of 10pt-wide, 10pt-tall characters at `y`, one per index.
    private func makeLine(
        _ text: String, lineIndex: Int, y: CGFloat,
        startX: CGFloat = 100, charWidth: CGFloat = 10, height: CGFloat = 10
    ) -> [CharacterInfo] {
        text.enumerated().map { (i, char) in
            CharacterInfo(
                character: String(char),
                bounds: CGRect(x: startX + CGFloat(i) * charWidth, y: y,
                               width: charWidth, height: height),
                stringIndex: i,
                lineIndex: lineIndex
            )
        }
    }

    /// Two lines with a 0.25pt inter-line gap (the F2 table geometry):
    /// line A "AAAAAAAAAA" at y 400–410 (lineIndex 0), line B "BBBBBBBBBB"
    /// at y 410.25–420.25 (lineIndex 1). Chars sit at x 100+10i.
    private func twoCloseLines() -> [CharacterInfo] {
        makeLine("AAAAAAAAAA", lineIndex: 0, y: 400)
            + makeLine("BBBBBBBBBB", lineIndex: 1, y: 410.25)
    }

    /// Region over line-A chars 3–5 (x 131–159, y 400–410): overlaps A3–A5
    /// at 0pt; its ±3pt halo reaches A2/A6 on the same line AND crosses the
    /// 0.25pt gap into line B (y-expanded to 413).
    private let lineARegion = CGRect(x: 131, y: 400, width: 28, height: 10)

    // MARK: - Line-aware filter: rect overload

    @Test("Halo does not cross a sub-point line gap (rect)")
    func haloDoesNotCrossLineGapRect() async throws {
        let chars = twoCloseLines()
        let result = try await filterCharacters(
            characters: chars, redactionRects: [lineARegion]
        )
        let survivorsByLine = Dictionary(grouping: result.surviving, by: \.lineIndex)

        // Line B survives whole: the region's un-expanded rect (maxY 410)
        // does not touch line B's band (minY 410.25), so the halo tier is
        // gated off there — even though every B char above the region
        // intersects the y-expanded rect.
        #expect(survivorsByLine[1]?.count == 10,
                "all line-B characters must survive a line-A region")

        // Line A keeps today's halo: A3–A5 excluded at 0pt, A2/A6 excluded
        // in the 3pt halo (gap 1pt), A0/A1/A7–A9 survive (gap ≥ 11pt).
        let lineAIndexes = Set(survivorsByLine[0]?.map(\.stringIndex) ?? [])
        #expect(lineAIndexes == [0, 1, 7, 8, 9],
                "line-A survivors must be exactly the out-of-halo characters; got \(lineAIndexes.sorted())")
    }

    @Test("Region spanning both bands excludes on both (rect)")
    func regionSpanningBothBandsExcludesBoth() async throws {
        let chars = twoCloseLines()
        // Same x-range, but y 405–415 genuinely crosses the gap: both
        // lines' bands intersect the un-expanded rect, so floor + halo
        // apply on both lines.
        let spanning = CGRect(x: 131, y: 405, width: 28, height: 10)
        let result = try await filterCharacters(
            characters: chars, redactionRects: [spanning]
        )
        let survivorsByLine = Dictionary(grouping: result.surviving, by: \.lineIndex)
        let lineAIndexes = Set(survivorsByLine[0]?.map(\.stringIndex) ?? [])
        let lineBIndexes = Set(survivorsByLine[1]?.map(\.stringIndex) ?? [])
        #expect(lineAIndexes == [0, 1, 7, 8, 9],
                "spanning region must exclude line-A chars 2–6; got \(lineAIndexes.sorted())")
        #expect(lineBIndexes == [0, 1, 7, 8, 9],
                "spanning region must exclude line-B chars 2–6; got \(lineBIndexes.sorted())")
    }

    @Test("Default lineIndex keeps the whole-page halo (rect)")
    func defaultLineIndexKeepsWholePageHalo() async throws {
        // The same two-line geometry constructed WITHOUT line information:
        // every char shares lineIndex 0, the band is the whole page, and
        // the halo applies everywhere — the pre-PD-7 exclusion set. Pins
        // the compatibility contract for callers that construct
        // CharacterInfo directly.
        let chars = makeLine("AAAAAAAAAA", lineIndex: 0, y: 400)
            + makeLine("BBBBBBBBBB", lineIndex: 0, y: 410.25)
        let result = try await filterCharacters(
            characters: chars, redactionRects: [lineARegion]
        )
        let survivorsByLine = Dictionary(
            grouping: result.surviving, by: \.bounds.minY)
        let lineBIndexes = Set(survivorsByLine[410.25]?.map(\.stringIndex) ?? [])
        #expect(lineBIndexes == [0, 1, 7, 8, 9],
                "without line info the halo must keep its whole-page reach; got \(lineBIndexes.sorted())")
    }

    @Test("Multiple regions keep floor/halo rects paired (rect)")
    func multipleRegionsKeepRectsPaired() async throws {
        // One region per line, at different x — exercises the minY sort
        // that pairs each expanded rect with its un-expanded source.
        let chars = twoCloseLines()
        let onA = CGRect(x: 131, y: 400, width: 8, height: 10)     // A3
        let onB = CGRect(x: 171, y: 410.25, width: 8, height: 10)  // B7
        let result = try await filterCharacters(
            characters: chars, redactionRects: [onB, onA]  // unsorted input
        )
        let survivorsByLine = Dictionary(grouping: result.surviving, by: \.lineIndex)
        let lineAIndexes = Set(survivorsByLine[0]?.map(\.stringIndex) ?? [])
        let lineBIndexes = Set(survivorsByLine[1]?.map(\.stringIndex) ?? [])
        // A: 0pt on A3, halo on A2/A4 (1pt gaps); B: 0pt on B7, halo B6/B8.
        #expect(lineAIndexes == [0, 1, 5, 6, 7, 8, 9],
                "line-A region must exclude A2–A4 only; got \(lineAIndexes.sorted())")
        #expect(lineBIndexes == [0, 1, 2, 3, 4, 5, 9],
                "line-B region must exclude B6–B8 only; got \(lineBIndexes.sorted())")
    }

    // MARK: - Extractor line partition (PDFKit-real)

    @Test("Extractor stamps the newline partition", .timeLimit(.minutes(1)))
    func extractorStampsNewlinePartition() async throws {
        // Two raw text runs on separate baselines: PDFKit synthesizes a
        // line separator between them in `page.string`; the extractor's
        // lineIndex must partition the entries accordingly.
        let stream = """
            BT /F1 12 Tf 100 700 Td (LINEONE) Tj ET
            BT /F1 12 Tf 100 680 Td (LINETWO) Tj ET
            """
        let data = buildRawPDF(objects: [
            PDFObject(id: 1, content: "<< /Type /Catalog /Pages 2 0 R >>"),
            PDFObject(id: 2, content: "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
            PDFObject(id: 3, content: """
                << /Type /Page /Parent 2 0 R \
                /MediaBox [0 0 612 792] \
                /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>
                """),
            PDFObject(id: 4, content: "<< /Length \(stream.utf8.count) >>\nstream\n\(stream)\nendstream"),
            PDFObject(id: 5, content: "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"),
        ], rootId: 1)
        let doc = try #require(PDFDocument(data: data))
        let page = try #require(doc.page(at: 0))
        let pageText = try #require(page.string)
        let hasSeparator = pageText.contains(where: \.isNewline)
        #expect(hasSeparator,
                "fixture must produce a synthesized line separator")

        let entries = try await TextLayerExtractor().extractCharacters(from: page)
        let lineOne = entries.filter { entry in
            "LINEONE".contains(entry.character)
                && entry.bounds.minY > 690
        }
        let lineTwo = entries.filter { entry in
            "LINETWO".contains(entry.character)
                && entry.bounds.minY < 690
        }
        #expect(!lineOne.isEmpty && !lineTwo.isEmpty,
                "both runs must extract")
        #expect(Set(lineOne.map(\.lineIndex)).count == 1,
                "first run must share one lineIndex")
        #expect(Set(lineTwo.map(\.lineIndex)).count == 1,
                "second run must share one lineIndex")
        #expect(lineOne.first?.lineIndex != lineTwo.first?.lineIndex,
                "runs on different baselines must carry different lineIndexes")
    }

    @Test("Sample p1 lineIndex matches the page.string newline count",
          .timeLimit(.minutes(1)))
    func sampleLineIndexMatchesNewlineCount() async throws {
        let data = try TestFixtures.sampleStatementPDF()
        let doc = try #require(PDFDocument(data: data))
        let page = try #require(doc.page(at: 0))
        let entries = try await TextLayerExtractor().extractCharacters(from: page)
        let pageText = try #require(page.string)

        // Composed walk mirroring the extractor: count line-separator units.
        let ns = pageText as NSString
        var separators = 0
        var offset = 0
        while offset < ns.length {
            let range = ns.rangeOfComposedCharacterSequence(at: offset)
            if ns.substring(with: range).contains(where: \.isNewline) {
                separators += 1
            }
            offset += max(range.length, 1)
        }
        let maxLine = entries.map(\.lineIndex).max() ?? -1
        #expect(maxLine <= separators,
                "lineIndex can never exceed the separator count")
        // The last text run follows the final mid-page separator; PDFKit
        // may or may not synthesize a trailing separator after it.
        #expect(maxLine >= separators - 1,
                "every mid-page separator must advance the partition (max \(maxLine), separators \(separators))")
    }
}
