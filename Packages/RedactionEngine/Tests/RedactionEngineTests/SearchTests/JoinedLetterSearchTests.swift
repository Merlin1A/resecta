import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// A typed term printed inside a longer word, where the page's next vowel sign
// or mark joins the term's last letter into one written character (one Swift
// Character): the native search (NSString's range(of:)) ends its match inside
// that Character. Each walk of the literal matcher (the walk over the page as
// read, the closed-spelling walk and the optional-space walk) takes such a
// match out to whole Characters, so its row lists the whole Character and its
// box covers the letter. With Whole word on such a term is not a whole word:
// its last letter shares a written character with the page's next sign. Whole
// word is decided on the term's own end, where it was decided before; only an
// accepted match's box takes the whole character. A match the native search
// starts inside a Character is rounded out at its start the same way.
//
// The first test follows typed Search to the exported file and counts the ink
// left where the term's letters were printed, on a Secure export filled white:
// every dark pixel there is ink not painted over. The app fills black; the
// box's place does not depend on the fill. The live preview test counts and
// places the preview's matches on the same page. The other tests walk a
// prepared page string, as the closed-spelling and optional-space tests do.
//
// When a page gives no match at all, the issue says whether the native search
// itself returns one on the readings the walks search. A page on which it
// returns none never reaches the rounding, so its row says nothing about it.

@Suite("Joined letters: a match ending inside a Character is listed whole", .tags(.search), .serialized)
struct JoinedLetterSearchTests {

    // MARK: - Typed Search to the exported file

    struct Typed: Sendable, CustomTestStringConvertible {
        let name: String
        let term: String
        /// What the page prints after the term, inside the same word.
        let after: String
        var word: String { term + after }
        var testDescription: String { name }
    }

    static let typed: [Typed] = [
        // The page's vowel sign E (U+0AC7) joins the term's last letter.
        Typed(name: "Gujarati: the name with the next vowel sign on its last letter",
              term: "\u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}", after: "\u{0AC7}"),
        // The page's vowel sign AA (U+093E) joins the term's last letter.
        Typed(name: "Marathi: the name with the next vowel sign on its last letter",
              term: "\u{0930}\u{093E}\u{092E}", after: "\u{093E}\u{0932}\u{093E}"),
        // The control: the term ends on a Character boundary.
        Typed(name: "Latin control: Jane in Janet", term: "Jane", after: "t"),
    ]

    /// Without the fix the row stops at the Character before the one holding
    /// the term's last letter, and part of that letter's ink stays printed
    /// beside the box.
    @Test("Typed Search, Apply, Secure export: the row lists the joined letter whole and none of the term's ink is left",
          arguments: typed)
    func typedSearchCoversTheJoinedLetter(_ c: Typed) async throws {
        try #require(c.word.unicodeScalars.starts(with: c.term.unicodeScalars), "\(c.name): the word starts with the term")
        let data = TestFixtures.textLayerPDF(text: "Patient \(c.word) file")
        let source = try #require(PDFDocument(data: data), "the source PDF did not open")
        defer { withExtendedLifetime(source) {} }
        let page = try #require(source.page(at: 0), "the source page did not open")

        // Search, as the app starts a run.
        let found = await Self.typedRows(data, term: c.term)
        let searched = try #require(found, "the search copy did not open")
        guard searched.rows.count == 1 else {
            let (prepared, query) = Self.prepare(page.string ?? "", c.term)
            let note = Self.nativeNote(prepared, query: query)
            let listed = searched.rows.map { Self.hex($0.matchedText) }
            Issue.record("\(c.name): \(searched.rows.count) rows \(listed), text-layer status \(searched.status); \(note)")
            return
        }
        let row = searched.rows[0]
        let whole = Self.throughLastLetter(of: c.term, in: c.word)
        #expect(Array(row.matchedText.unicodeScalars) == Array(whole.unicodeScalars),
                "\(c.name): the row lists \(Self.hex(row.matchedText)), not \(Self.hex(whole))")
        try #require(row.hasBox, "\(c.name): the row has no box")

        // Apply, as the app places a found box.
        var region = RedactionRegion(placing: row)
        region.normalizedRect = RedactionRegion.grownToEditFloor(region.normalizedRect)

        // A Secure export of that box, filled white, with the run's record.
        let url = try await Self.secureExport(data, regions: [region], fill: .white)
        defer { try? FileManager.default.removeItem(at: url) }

        // The ink inside each Character that holds a letter of the term.
        let printed = try #require(page.pageRef.flatMap { Grey($0) }, "the source page could not be drawn")
        let output = try #require(Self.grey(url), "the export could not be drawn")
        let letters = try Self.termCharacters(on: page, word: c.word, term: c.term)
        try #require(!letters.isEmpty, "\(c.name): no Character of the word holds the term")
        for letter in letters {
            try #require(printed.dark(in: letter.rect) > 0,
                         "\(c.name): \(Self.hex(letter.text)) prints no ink on the source page, so a count of 0 says nothing")
            let left = output.dark(in: letter.rect)
            #expect(left == 0, "\(c.name): \(Self.hex(letter.text)) keeps \(left) dark pixels on the export")
        }
    }

    struct Searched: Sendable {
        let rows: [SearchResult]
        /// The text-layer status Search was given for the page.
        let status: TextLayerStatus
    }

    /// Typed Search as the app starts a run: a private copy of the document,
    /// the balanced preset's vector, the import's text-layer status with a
    /// page Search cannot read marked sparse, then the stream drained. Nil
    /// when the copy does not open.
    static func typedRows(_ data: Data, term: String) async -> Searched? {
        guard let copy = PDFDocument(data: data), let page = copy.page(at: 0) else { return nil }
        let imported = TextLayerDetector.detectTextLayer(page)
        let status: TextLayerStatus =
            imported == .rich && TextLayerDetector.unreadableForSearch(page) ? .sparse : imported
        let searcher = DocumentSearcher()
        await searcher.setThresholdVector(PresetThresholdBundle.loadFromEngineBundle().presets[.balanced]
            ?? PresetThresholdBundle.builtInDefaults.presets[.balanced])
        await searcher.setTextLayerStatus([0: status])
        var rows: [SearchResult] = []
        for await row in searcher.search(
            SendablePDFDocument(copy), mode: .text(term, options: SearchOptions()), progress: { _, _ in }) {
            rows.append(row)
        }
        return Searched(rows: rows, status: status)
    }

    /// The word's whole Characters through the end of the one holding the
    /// term's last letter (the term is a prefix of the word in scalars).
    static func throughLastLetter(of term: String, in word: String) -> String {
        var out = ""
        var scalars = 0
        for character in word {
            guard scalars < term.unicodeScalars.count else { break }
            out.append(character)
            scalars += character.unicodeScalars.count
        }
        return out
    }

    /// Each Character of the page's word that holds a letter of the term,
    /// with its bounds: PDFKit's selection through the engine's transform
    /// (normalized, bottom-left origin).
    static func termCharacters(on page: PDFPage, word: String, term: String) throws -> [(text: String, rect: CGRect)] {
        let text = (page.string ?? "") as NSString
        let wordRange = text.range(of: word, options: .literal)
        try #require(wordRange.location != NSNotFound, "the page's text \(Self.hex(text as String)) does not hold the word")
        let termEnd = wordRange.location + (term as NSString).length
        let searcher = DocumentSearcher()
        var out: [(text: String, rect: CGRect)] = []
        var at = wordRange.location
        for character in text.substring(with: wordRange) {
            guard at < termEnd else { break }
            let range = NSRange(location: at, length: character.utf16.count)
            at += range.length
            let rect = try #require(page.selection(for: range).flatMap { searcher.normalizedRect(for: $0, page: page) },
                                    "no bounds for \(Self.hex(String(character)))")
            out.append((String(character), rect))
        }
        return out
    }

    /// A Secure export of the one page with `regions`, filled `fill`, at the
    /// app's 300 dpi, through the production page loop, with the run's
    /// record as the run's entry makes it: the page's geometry noted at store
    /// is its own, the column switch off, and the page's read taken from a
    /// private copy when the plan reads words. The regions go to the page's
    /// data clamped to the page and only when admitted, as the run passes them.
    static func secureExport(_ data: Data, regions: [RedactionRegion], fill: FillColor) async throws -> URL {
        let source = try #require(PDFDocument(data: data), "the export's source did not open")
        defer { withExtendedLifetime(source) {} }
        let page = try #require(source.page(at: 0), "the export's source page did not open")
        let geometry = RunRecord.PageGeometry(cropBox: page.bounds(for: .cropBox), rotation: page.rotation)
        var read: RunRecord.PageRead? = nil
        if RunRecord.planReadsWords {
            let copy = try #require(PDFDocument(data: data), "the read's copy did not open")
            read = await RunRecord.PageRead.reads(of: SendablePDFDocument(copy), pages: [0], hasHiddenOCG: false)[0]
        }
        let recorded = RunRecord.Page(
            pageIndex: 0, regions: regions.map { RunRecord.DrawnRegion(region: $0) }, geometry: geometry,
            geometryAtStore: geometry, switchOn: false, read: read, shownDPI: nil)
        let record = RunRecord.Confirmed(fillColor: fill, exportDPI: 300, pages: [recorded])
        try #require(record.firstPageWithBoxThatCannotShowLength == nil, "the run would stop at its entry")
        let pageRegions = regions.compactMap { region -> RedactionRegion? in
            var clamped = region
            clamped.normalizedRect = region.normalizedRect.clampedToNormalized()
            return RedactionRegion.isAdmitted(normalizedRect: region.normalizedRect) ? clamped : nil
        }
        let pageData = PDFPageData(
            page: page, pageIndex: 0, regions: pageRegions, fillColor: fill, targetDPI: 300,
            pipelineMode: .secureRasterization, rotation: page.rotation, hasHiddenOCG: false,
            cropBoxBounds: page.bounds(for: .cropBox), cgPage: page.pageRef, hasText: false,
            confirmedPage: recorded)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("joined-letter-\(UUID().uuidString).pdf")
        _ = try await ProductionPageLoop.runRedaction(pages: [pageData], outputURL: url, dpiCap: 300)
        return url
    }

    static func grey(_ url: URL) -> Grey? {
        guard let document = CGPDFDocument(url as CFURL), let page = document.page(at: 1) else { return nil }
        return Grey(page)
    }

    /// A page drawn into an 8-bit grey bitmap at four pixels a point, white
    /// behind it.
    struct Grey {
        static let pixelsPerPoint: CGFloat = 4
        let width: Int
        let height: Int
        let bytesPerRow: Int
        let bytes: [UInt8]

        init?(_ page: CGPDFPage) {
            let crop = page.getBoxRect(.cropBox)
            let w = Int((crop.width * Self.pixelsPerPoint).rounded())
            let h = Int((crop.height * Self.pixelsPerPoint).rounded())
            guard w > 0, h > 0,
                  let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.scaleBy(x: CGFloat(w) / crop.width, y: CGFloat(h) / crop.height)
            ctx.translateBy(x: -crop.minX, y: -crop.minY)
            ctx.drawPDFPage(page)
            guard let base = ctx.data else { return nil }
            width = w
            height = h
            bytesPerRow = ctx.bytesPerRow
            bytes = Array(UnsafeBufferPointer(start: base.assumingMemoryBound(to: UInt8.self), count: ctx.bytesPerRow * h))
        }

        /// The dark pixels (luminance under one half) whose centres lie in
        /// `rect` (normalized, bottom-left origin).
        func dark(in rect: CGRect) -> Int {
            let w = CGFloat(width), h = CGFloat(height)
            let area = CGRect(x: rect.minX * w, y: rect.minY * h, width: rect.width * w, height: rect.height * h)
            guard !area.isNull, area.width > 0, area.height > 0 else { return 0 }
            let x0 = max(0, Int(area.minX.rounded(.down))), x1 = min(width, Int(area.maxX.rounded(.up)))
            let y0 = max(0, Int(area.minY.rounded(.down))), y1 = min(height, Int(area.maxY.rounded(.up)))
            guard x0 < x1, y0 < y1 else { return 0 }
            var dark = 0
            for y in y0..<y1 {
                // Row 0 of the bitmap is the page's top.
                let row = (height - 1 - y) * bytesPerRow
                for x in x0..<x1 where area.contains(CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)) {
                    if bytes[row + x] < 128 { dark += 1 }
                }
            }
            return dark
        }
    }

    // MARK: - The live preview

    static let preview: [Typed] = [
        // Typed Search lists no row on this page: its preparation splits SARA
        // AM (U+0E33) into NIKHAHIT and SARA AA (U+0E4D U+0E32), and the native
        // search returns no match on the result. The live preview compares the
        // page as read code unit by code unit, and its match ends inside the
        // Character SARA AM joins to the term's last letter.
        Typed(name: "Thai: the name whose last letter carries SARA AM on the page",
              term: "\u{0E2A}\u{0E21}\u{0E0A}\u{0E32}\u{0E22}", after: "\u{0E33}"),
        Typed(name: "Gujarati: the name with the next vowel sign on its last letter",
              term: "\u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}", after: "\u{0AC7}"),
        Typed(name: "Marathi: the name with the next vowel sign on its last letter",
              term: "\u{0930}\u{093E}\u{092E}", after: "\u{093E}\u{0932}\u{093E}"),
        Typed(name: "Latin control: Jane in Janet", term: "Jane", after: "t"),
    ]

    /// Without the fix the preview's match stops at the Character before the
    /// one holding the term's last letter.
    @Test("The live preview: a match ending inside a Character is counted once and placed over that Character",
          arguments: preview)
    func livePreviewCoversTheJoinedLetter(_ c: Typed) async throws {
        try #require(c.word.unicodeScalars.starts(with: c.term.unicodeScalars), "\(c.name): the word starts with the term")
        let data = TestFixtures.textLayerPDF(text: "Patient \(c.word) file")
        let source = try #require(PDFDocument(data: data), "the source PDF did not open")
        defer { withExtendedLifetime(source) {} }
        let page = try #require(source.page(at: 0), "the source page did not open")
        let text = page.string ?? ""
        let searcher = DocumentSearcher()
        await searcher.setTextLayerStatus([0: .rich])
        let preview = await searcher.previewMatches(
            mode: .text(c.term, options: SearchOptions()), scope: .wholeDocument,
            currentPageIndex: 0, totalPageCount: 1, pageTextProvider: { _ in text })
        let ns = text as NSString
        let placed = preview.currentPageRawRanges.map { r in
            NSMaxRange(r) <= ns.length ? ns.substring(with: r) : "out of range \(r)"
        }
        let whole = Self.throughLastLetter(of: c.term, in: c.word)
        #expect(preview.totalCount == 1, "\(c.name): the preview counts \(preview.totalCount) on \(Self.hex(text))")
        #expect(placed.map { Array($0.unicodeScalars) } == [Array(whole.unicodeScalars)],
                "\(c.name): the preview places \(placed.map { Self.hex($0) }), not \(Self.hex(whole))")
    }

    // MARK: - The walks, on a prepared page

    struct Row: Sendable, CustomTestStringConvertible {
        let name: String
        let page: String
        let search: String
        /// The raw page text each span covers, in page order.
        let covered: [String]
        /// The search strips separators ("Strip separators"), so the walk
        /// runs on a page with an offset map and Whole word in base
        /// coordinates.
        var stripSeparators = false
        var testDescription: String { name }
    }

    static let closedSpelling: [Row] = [
        // The letter after the break carries the vowel sign AA (U+093E), the
        // mark the Marathi page's match ends before; the letters on both sides
        // of the hyphen are small, so the hyphen is dropped.
        Row(name: "a cased word broken at a line-end hyphen, the letter after the break carrying a spacing vowel sign",
            page: "Ab-\nc\u{093E}d", search: "Abc", covered: ["Ab-\nc\u{093E}"]),
    ]

    /// Without the fix the closed-spelling walk counts the match one
    /// Character short, so its span leaves the joined letter out, or, when
    /// that letter is the first after the hyphen, the match no longer crosses
    /// the hyphen and is dropped.
    @Test("The closed-spelling walk: a match ending inside a Character covers that Character", arguments: closedSpelling)
    func closedSpellingWalkCoversTheJoinedLetter(_ row: Row) {
        let (prepared, query) = Self.prepare(row.page, row.search)
        #expect(!prepared.closedSpellingHyphens.isEmpty, "\(row.name): the page holds a hyphen the walk drops")
        let asRead = SearchCore.literalSpansAsRead(in: prepared, query: query, comparison: [], wholeWord: false, cap: nil)
        #expect(asRead.spans.isEmpty, "\(row.name): the walk as read lists a match, so the span is not the closed-spelling walk's own")
        _ = Self.expectCovered(row)
    }

    static let optionalSpace: [Row] = [
        // Surname, given name: the text layer runs them together after the
        // comma (a word edge), and the given name's last letter carries the
        // next word part's vowel sign E (U+0AC7).
        Row(name: "Gujarati: surname, given name run together, the given name joined to the next vowel sign",
            page: "Patient \u{0AAA}\u{0A9F}\u{0AC7}\u{0AB2},\u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}\u{0AC7} file",
            search: "\u{0AAA}\u{0A9F}\u{0AC7}\u{0AB2}, \u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}",
            covered: ["\u{0AAA}\u{0A9F}\u{0AC7}\u{0AB2},\u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}\u{0AC7}"]),
        // The same in Marathi, the given name's last letter carrying the
        // vowel sign AA (U+093E).
        Row(name: "Marathi: surname, given name run together, the given name joined to the next vowel sign",
            page: "Patient \u{092A}\u{093E}\u{091F}\u{0940}\u{0932},\u{0930}\u{093E}\u{092E}\u{093E}\u{0932}\u{093E} file",
            search: "\u{092A}\u{093E}\u{091F}\u{0940}\u{0932}, \u{0930}\u{093E}\u{092E}",
            covered: ["\u{092A}\u{093E}\u{091F}\u{0940}\u{0932},\u{0930}\u{093E}\u{092E}\u{093E}"]),
    ]

    /// Without the fix the optional-space walk counts the match one Character
    /// short of the closed search's length and drops it, so the run-together
    /// name is not listed.
    @Test("The optional-space walk: a run-together match ending inside a Character is listed, covering that Character",
          arguments: optionalSpace)
    func optionalSpaceWalkCoversTheJoinedLetter(_ row: Row) {
        let (prepared, query) = Self.prepare(row.page, row.search)
        let without = SearchCore.literalSpans(
            in: prepared, query: query, comparison: [], wholeWord: false, cap: nil, spacesMayMatchNothing: false)
        #expect(without.spans.isEmpty, "\(row.name): the page lists a match with the optional-space walk off")
        _ = Self.expectCovered(row)
    }

    // No page lets two walks list the same span: the closed-spelling walk
    // keeps only a span across a dropped hyphen, which the walk as read
    // cannot match, and the optional-space walk only one with a space closed
    // up, which neither other walk can match. So each row holds the joined
    // match beside a second match of the same search, listed by the same walk
    // or by another one.
    static let once: [Row] = [
        Row(name: "Gujarati: the name once on Character boundaries and once joined",
            page: "Patient \u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6} and \u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}\u{0AC7} file",
            search: "\u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}",
            covered: ["\u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}", "\u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}\u{0AC7}"]),
        Row(name: "Gujarati: surname, given name joined, once spaced and once run together",
            page: "Patient \u{0AAA}\u{0A9F}\u{0AC7}\u{0AB2}, \u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}\u{0AC7} and "
                + "\u{0AAA}\u{0A9F}\u{0AC7}\u{0AB2},\u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}\u{0AC7} file",
            search: "\u{0AAA}\u{0A9F}\u{0AC7}\u{0AB2}, \u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}",
            covered: ["\u{0AAA}\u{0A9F}\u{0AC7}\u{0AB2}, \u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}\u{0AC7}",
                      "\u{0AAA}\u{0A9F}\u{0AC7}\u{0AB2},\u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}\u{0AC7}"]),
        Row(name: "a cased word joined, once as read and once broken at a line-end hyphen",
            page: "Abc\u{093E}d and Ab-\nc\u{093E}d", search: "Abc",
            covered: ["Abc\u{093E}", "Ab-\nc\u{093E}"]),
    ]

    /// Without the fix the joined occurrence is listed one Character short,
    /// or not at all, beside the other one.
    @Test("A page holding the match twice, once joined: each listed once, whole, with its own range", arguments: once)
    func joinedMatchListedOnce(_ row: Row) {
        let spans = Self.expectCovered(row)
        let ranges = spans.map { [$0.searchedRange.location, $0.searchedRange.length] }
        #expect(Set(ranges).count == spans.count, "\(row.name): a range listed twice: \(ranges)")
        for (a, b) in zip(spans, spans.dropFirst()) {
            #expect(a.searchedCharacters.upperBound <= b.searchedCharacters.lowerBound,
                    "\(row.name): two spans share a Character: \(a.searchedCharacters) and \(b.searchedCharacters)")
        }
    }

    // MARK: - Whole word

    /// Pages where a space follows the rounded match, so Whole word decided on
    /// the rounded match would list it, while the term's own end lies inside
    /// the joined written character.
    static let wholeWord: [Row] = [
        Row(name: "Gujarati, the walk as read: the name joined to the next vowel sign, then a space",
            page: "Patient \u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}\u{0AC7} file", search: "\u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}",
            covered: ["\u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}\u{0AC7}"]),
        Row(name: "Gujarati, the walk as read with separators stripped (Whole word in base coordinates)",
            page: "Patient \u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}\u{0AC7} file", search: "\u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}",
            covered: ["\u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}\u{0AC7}"], stripSeparators: true),
        Row(name: "the closed-spelling walk: a cased word broken at a line-end hyphen, joined to a spacing vowel sign, then a space",
            page: "Ab-\nc\u{093E} file", search: "Abc", covered: ["Ab-\nc\u{093E}"]),
        Row(name: "the optional-space walk: Gujarati surname, given name run together, the given name joined to the next vowel sign",
            page: "Patient \u{0AAA}\u{0A9F}\u{0AC7}\u{0AB2},\u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}\u{0AC7} file",
            search: "\u{0AAA}\u{0A9F}\u{0AC7}\u{0AB2}, \u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}",
            covered: ["\u{0AAA}\u{0A9F}\u{0AC7}\u{0AB2},\u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}\u{0AC7}"]),
    ]

    /// Whole word keeps its meaning for a joined end: the term's last letter
    /// shares a written character with the page's next vowel sign, so the
    /// term does not end a word, and the match is not listed. Decided on the
    /// rounded match, which a space follows, it is listed.
    @Test("Whole word on: a term whose last letter is joined to the page's next sign is not listed", arguments: wholeWord)
    func wholeWordRefusesAJoinedEnd(_ row: Row) {
        let (prepared, query) = Self.prepare(row.page, row.search, stripSeparators: row.stripSeparators)
        let spans = SearchCore.literalSpans(in: prepared, query: query, comparison: [], wholeWord: true, cap: nil).spans
        let listed = spans.map { span in
            prepared.rawNSRange(of: span).map { Self.hex((row.page as NSString).substring(with: $0)) } ?? "?"
        }
        #expect(spans.isEmpty, "\(row.name): Whole word lists \(listed)")
    }

    /// The control for the test above: with Whole word off the same pages
    /// list the match, covering the joined character whole.
    @Test("Whole word off: the same match is listed, covering the joined character whole", arguments: wholeWord)
    func wholeWordOffCoversTheJoinedEnd(_ row: Row) {
        _ = Self.expectCovered(row)
    }

    /// With separators stripped, Whole word is decided in base coordinates
    /// after the last character the term covers whole, as before: here that
    /// is a space the search strips just before the joined character, so the
    /// match was listed (with a box that left the joined character out). It
    /// stays listed, and its box covers the joined character.
    static let acrossAStrippedSpace = Row(
        name: "Gujarati, separators stripped: the name split by a space just before its joined last letter",
        page: "Patient \u{0AB0}\u{0AAE}\u{0AC7} \u{0AB6}\u{0AC7} file", search: "\u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}",
        covered: ["\u{0AB0}\u{0AAE}\u{0AC7} \u{0AB6}\u{0AC7}"], stripSeparators: true)

    @Test("Whole word on, separators stripped: a match listed across a stripped space stays listed, covering the joined character")
    func wholeWordAcrossAStrippedSpaceStaysListed() {
        _ = Self.expectCovered(Self.acrossAStrippedSpace, wholeWord: true)
    }

    /// A one-character term the native search matches inside a Character that
    /// is no letter: one person of a family emoji. The term ends inside that
    /// Character, so the check after the term looks at the emoji itself, which
    /// ends no word: with Whole word on the match is listed, covering the whole
    /// emoji, on a page without an offset map and on one with it alike.
    static let insideOneSymbol: [Row] = [
        Row(name: "one person of a family emoji, Whole word on",
            page: "Patient \u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467} file", search: "\u{1F469}",
            covered: ["\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"]),
        Row(name: "one person of a family emoji, Whole word on, separators stripped (Whole word in base coordinates)",
            page: "Patient \u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467} file", search: "\u{1F469}",
            covered: ["\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"], stripSeparators: true),
    ]

    @Test("Whole word on, a one-character term inside an emoji: listed, covering the whole emoji, with and without an offset map",
          arguments: insideOneSymbol)
    func wholeWordInsideOneSymbolIsListed(_ row: Row) throws {
        let (prepared, query) = Self.prepare(row.page, row.search, stripSeparators: row.stripSeparators)
        try #require((prepared.offsetMap != nil) == row.stripSeparators,
                     "\(row.name): the page has \(prepared.offsetMap == nil ? "no" : "an") offset map")
        let text = prepared.searchText
        let native = prepared.nsString.range(
            of: query, options: [], range: NSRange(location: 0, length: prepared.nsString.length), locale: nil)
        let found = try #require(Range(native, in: text), "\(row.name): the native search returns no match on \(Self.hex(text))")
        try #require(String.Index(found.lowerBound, within: text) == nil && String.Index(found.upperBound, within: text) == nil,
                     "\(row.name): the native match does not lie inside one Character, so the row says nothing about this case")
        let spans = Self.expectCovered(row, wholeWord: true)
        #expect(spans.count == 1, "\(row.name): \(spans.count) matches listed")
    }

    // MARK: - A match that starts inside a Character

    struct StartRow: CustomTestStringConvertible, Sendable {
        let name: String
        let page: String
        let search: String
        /// Compared as the live preview compares (`.literal`); as typed
        /// Search's full tier compares otherwise.
        var literal = false
        let covered: String
        var testDescription: String { name }
    }

    /// Pages on which the native search starts the match inside a Character
    /// (each row checks that it does).
    static let startsInside: [StartRow] = [
        StartRow(name: "Korean, typed Search: the syllable searched where the page puts one more leading consonant before it",
                 page: "Patient \u{110F}\u{CE74} file", search: "\u{CE74}", covered: "\u{110F}\u{CE74}"),
        StartRow(name: "Korean, typed Search: the same with the page's syllable spelled in letters",
                 page: "Patient \u{110F}\u{110F}\u{1161} file", search: "\u{110F}\u{1161}",
                 covered: "\u{110F}\u{110F}\u{1161}"),
        StartRow(name: "typed Search: one person of a family emoji",
                 page: "Patient \u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467} file", search: "\u{1F469}",
                 covered: "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"),
        StartRow(name: "Devanagari, the live preview's comparison: the word from the second letter of its opening conjunct",
                 page: "Patient \u{0915}\u{094D}\u{0937}\u{092E}\u{093E} file", search: "\u{0937}\u{092E}\u{093E}",
                 literal: true, covered: "\u{0915}\u{094D}\u{0937}\u{092E}\u{093E}"),
    ]

    /// A match the native search starts inside a Character is rounded out at
    /// its start too. Its range, which the live preview highlights on a page
    /// without an offset map and on which the walks merge their matches, is
    /// the whole Character, as its Character count and its box are.
    @Test("A match the native search starts inside a Character: its range, as the live preview highlights it, is the whole Character",
          arguments: startsInside)
    func matchStartingInsideACharacterSpansIt(_ row: StartRow) throws {
        let (prepared, query) = Self.prepare(row.page, row.search)
        let text = prepared.searchText
        let comparison: String.CompareOptions = row.literal ? .literal : []
        let native = prepared.nsString.range(
            of: query, options: comparison, range: NSRange(location: 0, length: prepared.nsString.length), locale: nil)
        let found = try #require(Range(native, in: text), "\(row.name): the native search returns no match on \(Self.hex(text))")
        try #require(String.Index(found.lowerBound, within: text) == nil,
                     "\(row.name): the native match starts on a Character boundary, so the row says nothing about the rounding")
        let spans = SearchCore.literalSpans(in: prepared, query: query, comparison: comparison, wholeWord: false, cap: nil).spans
        try #require(spans.count == 1, "\(row.name): \(spans.count) matches listed")
        let span = spans[0]
        let counted = text.index(text.startIndex, offsetBy: span.searchedCharacters.lowerBound)
            ..< text.index(text.startIndex, offsetBy: span.searchedCharacters.upperBound)
        #expect(span.previewRange == NSRange(counted, in: text),
                "\(row.name): the range \(span.previewRange) is not the Characters counted, \(NSRange(counted, in: text))")
        let box = prepared.rawNSRange(of: span).map { (row.page as NSString).substring(with: $0) } ?? "?"
        #expect(Array(box.unicodeScalars) == Array(row.covered.unicodeScalars),
                "\(row.name): the box covers \(Self.hex(box)), not \(Self.hex(row.covered))")
    }

    // MARK: - Support

    /// A page and a search prepared as the full tier prepares them, with the
    /// default options, or with separators stripped.
    static func prepare(
        _ page: String, _ search: String, stripSeparators: Bool = false
    ) -> (page: SearchCore.PreparedPage, query: String) {
        var options = SearchOptions()
        options.stripDigitSeparators = stripSeparators
        let prepared = SearchCore.preparePage(page, options: options)
        let query = SearchCore.preparedQuery(normalized: SearchCore.normalizedText(search, options: options), options: options)
        return (prepared, query)
    }

    /// The row's spans, with the full tier's comparison, cover its `covered`
    /// texts, compared scalar by scalar. A page with no span records why.
    static func expectCovered(_ row: Row, wholeWord: Bool = false) -> [SearchCore.MatchSpan] {
        let (prepared, query) = Self.prepare(row.page, row.search, stripSeparators: row.stripSeparators)
        let spans = SearchCore.literalSpans(in: prepared, query: query, comparison: [], wholeWord: wholeWord, cap: nil).spans
        guard !spans.isEmpty else {
            let note = Self.nativeNote(prepared, query: query)
            Issue.record("\(row.name): no span; \(note)")
            return []
        }
        let covered = spans.map { span in
            prepared.rawNSRange(of: span).map { (row.page as NSString).substring(with: $0) } ?? "?"
        }
        let listed = covered.map { Self.hex($0) }, wanted = row.covered.map { Self.hex($0) }
        #expect(covered.map { Array($0.unicodeScalars) } == row.covered.map { Array($0.unicodeScalars) },
                "\(row.name): the spans cover \(listed), not \(wanted)")
        return spans
    }

    /// For an issue when a page gives no match: whether the native search,
    /// called as the walks call it, returns a match on each reading they
    /// search (the page as read, the page with its line-end hyphens dropped,
    /// the page and the search with their spaces removed).
    static func nativeNote(_ prepared: SearchCore.PreparedPage, query: String) -> String {
        let dropped = Set(prepared.closedSpellingHyphens)
        var readings: [(name: String, text: String, query: String)] = [("the page as read", prepared.searchText, query)]
        if !dropped.isEmpty {
            let kept = prepared.searchText.enumerated().filter { !dropped.contains($0.offset) }.map { $0.element }
            readings.append(("the page with its line-end hyphens dropped", String(kept), query))
        }
        if query.contains(" ") {
            readings.append(("the page and the search with their spaces removed",
                             prepared.searchText.filter { $0 != " " }, query.filter { $0 != " " }))
        }
        let matched = readings.filter { ($0.text as NSString).range(of: $0.query, options: []).location != NSNotFound }
        guard !matched.isEmpty else {
            return "the native search returns no match for \(Self.hex(query)) on any reading the walks search, "
                + "so this page cannot show the rounding"
        }
        return "the native search matches on \(matched.map { $0.name }.joined(separator: " and ")), yet nothing is listed"
    }

    /// The text and its scalars, for an issue.
    static func hex(_ text: String) -> String {
        String(reflecting: text) + " [" + text.unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " ") + "]"
    }
}
