import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// The live preview counts a page's matches as typed Search lists them: both
// walk the page with the same comparison. A match the native search would
// start, or end, inside a joined letter that typed Search does not list is
// not counted while the term is typed either; one that typed Search lists,
// rounded out to whole letters, is counted. The test PDF's text layer drops
// a conjunct's letters ("\u{0915}\u{094D}\u{0937}\u{092E}\u{093E}" reads
// "\u{092E}\u{093E}") and reads the leading consonant U+110F as "J", so those
// rows are measured on the page as written, against the walk typed Search runs
// on a page's text; the others also through the PDF, against typed Search as
// the app runs it.
@Suite("The live preview counts what typed Search lists")
struct LivePreviewTypedCountTests {

    struct Row: CustomTestStringConvertible, Sendable {
        let name: String
        let page: String
        let term: String
        let listed: Int
        /// The test PDF's text layer reads the page as written.
        var layerReadsPage = true
        var testDescription: String { name }
    }

    static let rows: [Row] = [
        Row(name: "Devanagari: the word from the second letter of its opening conjunct",
            page: "Patient \u{0915}\u{094D}\u{0937}\u{092E}\u{093E} file", term: "\u{0937}\u{092E}\u{093E}", listed: 0,
            layerReadsPage: false),
        Row(name: "Gujarati: the word from the second letter of a conjunct",
            page: "Patient \u{0AB2}\u{0A95}\u{0ACD}\u{0AB7}\u{0ACD}\u{0AAE}\u{0AC0} file",
            term: "\u{0AB7}\u{0ACD}\u{0AAE}\u{0AC0}", listed: 0, layerReadsPage: false),
        Row(name: "Thai: the name whose last letter carries SARA AM on the page",
            page: "Patient \u{0E2A}\u{0E21}\u{0E0A}\u{0E32}\u{0E22}\u{0E33} file",
            term: "\u{0E2A}\u{0E21}\u{0E0A}\u{0E32}\u{0E22}", listed: 0),
        Row(name: "Gujarati: the name with the next vowel sign on its last letter",
            page: "Patient \u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}\u{0AC7} file", term: "\u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}", listed: 1),
        Row(name: "Korean: the syllable where the page puts one more leading consonant before it",
            page: "Patient \u{110F}\u{CE74} file", term: "\u{CE74}", listed: 1, layerReadsPage: false),
        Row(name: "Latin control: a whole word", page: "Patient Jane Roe file", term: "Roe", listed: 1),
    ]

    @Test("The live preview counts a page as written as typed Search's walk over that text does", arguments: rows)
    func previewCountsAsTypedSearchWalks(_ row: Row) async {
        let (prepared, query) = JoinedLetterSearchTests.prepare(row.page, row.term)
        let walked = SearchCore.literalSpans(in: prepared, query: query, comparison: [], wholeWord: false, cap: nil).spans.count
        #expect(walked == row.listed, "\(row.name): typed Search's walk lists \(walked) on \(JoinedLetterSearchTests.hex(row.page))")
        let searcher = DocumentSearcher()
        let preview = await searcher.previewMatches(
            mode: .text(row.term, options: SearchOptions()), scope: .wholeDocument,
            currentPageIndex: 0, totalPageCount: 1, pageTextProvider: { _ in row.page })
        #expect(preview.totalCount == walked, "\(row.name): the preview counts \(preview.totalCount), typed Search's walk \(walked)")
    }

    @Test("The live preview counts a page's matches as typed Search lists them", arguments: rows.filter(\.layerReadsPage))
    func previewCountsAsTypedSearchLists(_ row: Row) async throws {
        let data = TestFixtures.textLayerPDF(text: row.page)
        let source = try #require(PDFDocument(data: data), "the source PDF did not open")
        defer { withExtendedLifetime(source) {} }
        let text = try #require(source.page(at: 0)?.string, "the page has no text layer")
        #expect(Array(text.unicodeScalars) == Array(row.page.unicodeScalars),
                "\(row.name): the text layer reads \(JoinedLetterSearchTests.hex(text)), not the page as written")
        let searched = try #require(await JoinedLetterSearchTests.typedRows(data, term: row.term), "the search copy did not open")
        #expect(searched.rows.count == row.listed,
                "\(row.name): typed Search lists \(searched.rows.map { JoinedLetterSearchTests.hex($0.matchedText) })")

        let searcher = DocumentSearcher()
        await searcher.setTextLayerStatus([0: searched.status])
        let preview = await searcher.previewMatches(
            mode: .text(row.term, options: SearchOptions()), scope: .wholeDocument,
            currentPageIndex: 0, totalPageCount: 1, pageTextProvider: { _ in text })
        #expect(preview.totalCount == searched.rows.count,
                "\(row.name): the preview counts \(preview.totalCount), typed Search lists \(searched.rows.count)")
    }
}
