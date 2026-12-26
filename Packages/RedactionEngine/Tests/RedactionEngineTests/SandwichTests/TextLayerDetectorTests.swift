import Testing
import PDFKit
@testable import RedactionEngine

// Tests for text layer detection and fallback triggers.

@Suite("Text Layer Detection")
struct TextLayerDetectorTests {

    // MARK: - detectTextLayer()

    @Test("Rich text layer detected for page with substantial text")
    func richTextLayerDetected() throws {
        let data = TestFixtures.textLayerPDF(text: "This is a substantial amount of text for testing")
        let doc = try #require(PDFDocument(data: data))
        let page = try #require(doc.page(at: 0))

        let status = TextLayerDetector.detectTextLayer(page)
        #expect(status == .rich)
    }

    @Test("Sparse text layer for fewer than 10 meaningful characters")
    func sparseTextLayerDetected() throws {
        let data = TestFixtures.textLayerPDF(text: "Hi")
        let doc = try #require(PDFDocument(data: data))
        let page = try #require(doc.page(at: 0))

        let status = TextLayerDetector.detectTextLayer(page)
        #expect(status == .sparse)
    }

    @Test("No text layer for image-only PDF")
    func noTextLayerForImageOnly() throws {
        let data = TestFixtures.imageOnlyPDF()
        let doc = try #require(PDFDocument(data: data))
        let page = try #require(doc.page(at: 0))

        let status = TextLayerDetector.detectTextLayer(page)
        #expect(status == .none)
    }

    @Test("No text layer for blank page")
    func noTextLayerForBlankPage() throws {
        let data = TestFixtures.blankPage()
        let doc = try #require(PDFDocument(data: data))
        let page = try #require(doc.page(at: 0))

        let status = TextLayerDetector.detectTextLayer(page)
        #expect(status == .none)
    }

    // MARK: - Fallback Triggers

    @Test("No fallback for normal English text")
    func noFallbackForEnglishText() throws {
        let data = TestFixtures.textLayerPDF(
            text: "The quick brown fox jumps over the lazy dog"
        )
        let doc = try #require(PDFDocument(data: data))
        let page = try #require(doc.page(at: 0))

        let reason = TextLayerDetector.checkFallbackTriggers(page)
        #expect(reason == nil)
    }

    @Test("Fallback for blank page with no text")
    func fallbackForNoText() throws {
        let data = TestFixtures.blankPage()
        let doc = try #require(PDFDocument(data: data))
        let page = try #require(doc.page(at: 0))

        let reason = TextLayerDetector.checkFallbackTriggers(page)
        #expect(reason == .noExtractableText)
    }

    // MARK: - Character diversity floor
    //
    // The former unique/total < 0.05 ratio was length-confounded: the
    // distinct-character set saturates (~70 for Latin text) while the total
    // keeps growing, so every normal page ≳1,400 characters tripped
    // .unresolvedEncoding and silently rasterized (sample doc p2: 71/2254,
    // p3: 67/3005). The floor keys on the absolute distinct count instead.

    private func triggerReason(forText text: String, fontSize: CGFloat = 12) throws
        -> TextLayerDetector.FallbackReason? {
        let data = TestFixtures.textLayerPDF(text: text, fontSize: fontSize)
        let doc = try #require(PDFDocument(data: data))
        let page = try #require(doc.page(at: 0))
        return TextLayerDetector.checkFallbackTriggers(page)
    }

    @Test("Search reads a garbled text layer by OCR, and ordinary text as text")
    func unreadableForSearch() throws {
        func unreadable(_ text: String) throws -> Bool {
            let page = try #require(PDFDocument(data: TestFixtures.textLayerPDF(text: text, fontSize: 12))?.page(at: 0))
            return TextLayerDetector.unreadableForSearch(page)
        }
        #expect(try unreadable(String(repeating: "ababa cbcbc ", count: 6)), "an unresolved encoding")
        #expect(try !unreadable("Dear Counsel, please see enclosed the records you requested on Monday"), "ordinary text")
    }

    // MARK: - Which pages Search reads by OCR
    //
    // A page that holds text is read by OCR when more than one character in a
    // hundred is unreadable, when its characters have boxes of no size, or
    // when its layer is garbled. Being right-to-left or vertical is not such a
    // reason: a readable page of either kind is searched in its own text.

    private static let hebrewWord = "\u{05E9}\u{05DC}\u{05D5}\u{05DD}"
    /// Eleven Hebrew words and a year, invented.
    private static let hebrewLine = "\u{05D4}\u{05D7}\u{05E9}\u{05D1}\u{05D5}\u{05DF} \u{05E9}\u{05DC} \u{05D3}\u{05DC}\u{05D9}\u{05D4} \u{05DB}\u{05D4}\u{05DF} "
        + "\u{05E0}\u{05E1}\u{05D2}\u{05E8} \u{05D1}\u{05D9}\u{05D5}\u{05DD} \u{05E9}\u{05E0}\u{05D9} \u{05D1}\u{05D1}\u{05D5}\u{05E7}\u{05E8} "
        + "\u{05D1}\u{05E1}\u{05E0}\u{05D9}\u{05E3} \u{05D4}\u{05E8}\u{05D0}\u{05E9}\u{05D9} \u{05E9}\u{05DC}\u{05D4} 2026"

    private static func holdsHebrew(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x0590...0x05FF).contains($0.value) }
    }

    /// Long enough for the garbled-layer rule to be asked, and not garbled:
    /// 50 characters or more, 10 or more of them distinct.
    private static func isReadable(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count >= 50 && Set(trimmed).count >= 10
    }

    @Test("A readable right-to-left page is searched as text, not by OCR")
    func rightToLeftPageIsReadAsText() throws {
        let doc = try #require(PDFDocument(data: TestFixtures.textLayerPDF(text: Self.hebrewLine, fontSize: 12)))
        let page = try #require(doc.page(at: 0))
        let text = try #require(page.string)
        try #require(Self.holdsHebrew(text) && Self.isReadable(text), "the page's text is readable Hebrew: \(text)")
        #expect(TextLayerDetector.checkFallbackTriggers(page) == .rtlText)
        #expect(!TextLayerDetector.unreadableForSearch(page), "searched as text")
    }

    @Test("A readable page with a vertical font is searched as text, not by OCR")
    func verticalPageIsReadAsText() throws {
        let vertical = "<< /Type /Font /Subtype /Type0 /BaseFont /Helvetica /Encoding /Identity-H /DescendantFonts "
            + "[<< /Type /Font /Subtype /CIDFontType2 /BaseFont /Helvetica /CIDSystemInfo "
            + "<< /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> /DW 600 /WMode 1 >>] >>"
        let line = "Quarterly statement for the account of Delia Hartwell"
        let doc = try ContentGlyphWalkTests.document("BT /F1 12 Tf 72 700 Td (\(line)) Tj ET",
                                                     resources: "/Font << /F1 5 0 R /F2 6 0 R >>",
                                                     extra: [PDFObject(id: 6, content: vertical)])
        let page = try #require(doc.page(at: 0))
        let text = try #require(page.string)
        try #require(Self.isReadable(text), "the page's text is readable: \(text)")
        #expect(TextLayerDetector.checkFallbackTriggers(page) == .verticalText)
        #expect(!TextLayerDetector.unreadableForSearch(page), "searched as text")
    }

    @Test("A right-to-left page with unreadable characters is read by OCR")
    func unreadableCharactersOutrankRightToLeft() throws {
        // Named fonts and a map from code to text, so the unreadable
        // characters are the page's own: 2 of its 16.
        let word = Self.hebrewWord
        let doc = try #require(PDFDocument(data: TestFixtures.joinedGlyphPDF(
            lines: ["\(word) \u{FFFD}\(word) \(word)\u{FFFD}"])))
        let page = try #require(doc.page(at: 0))
        let text = try #require(page.string)
        try #require(Self.holdsHebrew(text) && text.unicodeScalars.contains("\u{FFFD}"), "both are in the page's text: \(text)")
        #expect(TextLayerDetector.checkFallbackTriggers(page) == .cjkEncodingFailure)
        #expect(TextLayerDetector.unreadableForSearch(page), "read by OCR")
    }

    @Test("A page whose characters all have a box of no size is read by OCR")
    func zeroSizeBoxesAreReadByOCR() throws {
        // One line on two pages; on the second it is drawn under a zero text matrix.
        let line = "Quarterly statement for the account of Delia Hartwell"
        let doc = try #require(PDFDocument(data: NoBoxHitTests.pageWithUnboxableWord(visible: line, hidden: line)))
        let page = try #require(doc.page(at: 1))
        let text = try #require(page.string)
        try #require(text.contains(line) && Self.isReadable(text), "the page's text is readable: \(text)")
        #expect(TextLayerDetector.checkFallbackTriggers(page) == .zeroSizeBounds)
        #expect(TextLayerDetector.unreadableForSearch(page), "read by OCR")
        let ordinary = try #require(doc.page(at: 0))
        #expect(TextLayerDetector.checkFallbackTriggers(ordinary) == nil, "the same line at a size has no reason")
    }

    @Test("Repeated-glyph garbage trips unresolvedEncoding (floor target)")
    func repeatedGlyphGarbageTrips() throws {
        // 4 distinct characters over ≥50 — the extraction-failure signature.
        let garbage = String(repeating: "ababa cbcbc ", count: 6) // 72 chars
        #expect(try triggerReason(forText: garbage) == .unresolvedEncoding)
    }

    @Test("Repeated-glyph garbage still trips at page-filling length")
    func repeatedGlyphGarbageTripsLong() throws {
        // 40 lines × 50 chars = 2,049 chars, 4 distinct (a, b, space, newline).
        let line = String(repeating: "abab ", count: 10)
        let garbage = Array(repeating: line, count: 40).joined(separator: "\n")
        #expect(try triggerReason(forText: garbage, fontSize: 10) == .unresolvedEncoding)
    }

    @Test("Exactly 9 distinct characters trips the floor")
    func nineDistinctTrips() throws {
        // Single line, no whitespace: 54 chars, 9 distinct.
        let text = String(repeating: "012345678", count: 6)
        #expect(try triggerReason(forText: text) == .unresolvedEncoding)
    }

    @Test("Exactly 10 distinct characters passes the floor")
    func tenDistinctPasses() throws {
        // Single line, no whitespace: 60 chars, 10 distinct — the
        // digit-heavy-table population starts here.
        let text = String(repeating: "0123456789", count: 6)
        #expect(try triggerReason(forText: text) == nil)
    }

    @Test("Digit-heavy table text passes the floor")
    func digitTableTextPasses() throws {
        let table = String(repeating: "0123456789., $ ", count: 5) // 14 distinct
        #expect(try triggerReason(forText: table) == nil)
    }

    @Test("Long natural text passes (RC-9 regression: the ratio tripped it)")
    func longNaturalTextPasses() throws {
        // 50 lines ≈ 2,299 chars; distinct ≈ 30 → old ratio 0.013 < 0.05
        // rasterized this page. The floor keeps it searchable.
        let text = Array(
            repeating: "The quick brown fox jumps over the lazy dog.",
            count: 50
        ).joined(separator: "\n")
        #expect(try triggerReason(forText: text) == nil)
    }

    @Test("Short low-diversity text is not assessed (<50 chars)")
    func shortTextNotAssessed() throws {
        let text = String(repeating: "ab", count: 15) // 30 chars, 2 distinct
        #expect(try triggerReason(forText: text) == nil)
    }

    @Test("Sample statement: no page trips a pre-flight trigger (RC-9 regression)")
    func sampleStatementNoPreflightTrigger() throws {
        // The defect fingerprint: p1 (70 distinct / 1,006 chars) passed the
        // old ratio while p2 (71/2,254) and p3 (67/3,005) tripped it — the
        // shipped sample doc rasterized 2 of its 3 born-digital pages.
        let data = try TestFixtures.sampleStatementPDF()
        let doc = try #require(PDFDocument(data: data))
        #expect(doc.pageCount == TestFixtures.sampleStatementPageCount)
        for i in 0..<doc.pageCount {
            let page = try #require(doc.page(at: i))
            #expect(TextLayerDetector.checkFallbackTriggers(page) == nil,
                    "sample page \(i + 1) must not trip a pre-flight fallback trigger")
        }
    }
}
