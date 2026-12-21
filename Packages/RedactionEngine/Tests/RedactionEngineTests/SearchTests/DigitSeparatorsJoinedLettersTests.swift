import PDFKit
import Testing
@testable import RedactionEngine

/// Digit separators on: a number typed without its separators is matched where
/// it is printed with them, and the match maps back to exactly the printed
/// number. In several Indian scripts a word can end in a sign that joins the
/// next word's first letter once the space between them is left out, so the
/// text without separators holds fewer letters than it kept, and every later
/// place in it must still map back to its own letter.
@Suite("Digit separators: a number after words whose letters join", .tags(.search))
struct DigitSeparatorsJoinedLettersTests {
    static let printed = "98765-43210"
    static let typed = "9876543210"

    struct Page: CustomTestStringConvertible, Sendable {
        let name: String
        let text: String
        var testDescription: String { name }
    }

    static let pages: [Page] = [
        Page(name: "Hindi, one word that ends in a sign that joins letters", text: "\u{0936}\u{094D}\u{0930}\u{0940}\u{092E}\u{093E}\u{0928}\u{094D} \u{0930}\u{092E}\u{0947}\u{0936} \u{0915}\u{0941}\u{092E}\u{093E}\u{0930}, \u{092B}\u{094B}\u{0928} 98765-43210"),
        Page(name: "Hindi, three such words", text: "\u{0936}\u{094D}\u{0930}\u{0940}\u{092E}\u{093E}\u{0928}\u{094D} \u{0930}\u{092E}\u{0947}\u{0936} \u{0915}\u{0941}\u{092E}\u{093E}\u{0930} \u{0905}\u{0930}\u{094D}\u{0925}\u{093E}\u{0924}\u{094D} \u{0930}\u{093E}\u{092E} \u{092A}\u{0936}\u{094D}\u{091A}\u{093E}\u{0924}\u{094D} \u{0926}\u{093F}\u{0928}\u{093E}\u{0902}\u{0915}, \u{092B}\u{094B}\u{0928} 98765-43210"),
        Page(name: "Bengali", text: "\u{09B6}\u{09CD}\u{09B0}\u{09C0}\u{09AE}\u{09BE}\u{09A8}\u{09CD} \u{09B0}\u{09AE}\u{09C7}\u{09B6} \u{0995}\u{09C1}\u{09AE}\u{09BE}\u{09B0}, \u{09AB}\u{09CB}\u{09A8} 98765-43210"),
        Page(name: "Gujarati", text: "\u{0AB6}\u{0ACD}\u{0AB0}\u{0AC0}\u{0AAE}\u{0ABE}\u{0AA8}\u{0ACD} \u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6} \u{0A95}\u{0AC1}\u{0AAE}\u{0ABE}\u{0AB0}, \u{0AAB}\u{0ACB}\u{0AA8} 98765-43210"),
        Page(name: "Telugu", text: "\u{0C30}\u{0C3E}\u{0C2E}\u{0C4D} \u{0C15}\u{0C41}\u{0C2E}\u{0C3E}\u{0C30}\u{0C4D} \u{0C30}\u{0C46}\u{0C21}\u{0C4D}\u{0C21}\u{0C3F}, \u{0C2B}\u{0C4B}\u{0C28}\u{0C4D} \u{0C28}\u{0C02}\u{0C2C}\u{0C30}\u{0C4D} 98765-43210"),
        Page(name: "Malayalam", text: "\u{0D36}\u{0D4D}\u{0D30}\u{0D40}\u{0D2E}\u{0D3E}\u{0D28}\u{0D4D} \u{0D30}\u{0D2E}\u{0D47}\u{0D36}\u{0D4D}, \u{0D2B}\u{0D4B}\u{0D23}\u{0D4D} \u{0D28}\u{0D2E}\u{0D4D}\u{0D2A}\u{0D30}\u{0D4D} 98765-43210"),
        Page(name: "English, the control", text: "Mr. Ramesh Kumar, phone 98765-43210"),
    ]

    /// The raw characters a search for the typed number covers, as the full
    /// search maps them back.
    private func covered(_ text: String) -> [String] {
        let options = SearchOptions(stripDigitSeparators: true)
        let page = SearchCore.preparePage(text, options: options)
        let query = SearchCore.preparedQuery(
            normalized: SearchCore.normalizedText(Self.typed, options: options), options: options)
        return SearchCore.literalSpans(in: page, query: query, comparison: [], wholeWord: false, cap: nil).spans.map {
            page.rawNSRange(of: $0).map { (text as NSString).substring(with: $0) } ?? "no range"
        }
    }

    @Test("The match covers the printed number and nothing else", arguments: pages)
    func matchCoversTheNumber(page: Page) {
        #expect(covered(page.text) == [Self.printed])
    }

    private func search(_ document: PDFDocument, _ term: String, _ options: SearchOptions) async -> [SearchResult] {
        var results: [SearchResult] = []
        for await result in DocumentSearcher().search(
            SendablePDFDocument(document), mode: .text(term, options: options), progress: { _, _ in }) { results.append(result) }
        return results
    }

    @Test("On a page, the box is the one a search for the number as printed places",
          arguments: [pages[0], pages[1], pages[6]])
    func boxIsThePrintedNumbers(page: Page) async throws {
        let document = try #require(PDFDocument(data: TestFixtures.textLayerPDF(text: page.text, fontSize: 12)))
        let text = document.page(at: 0)?.string ?? ""
        try #require(text.contains(Self.printed), "the page's text holds the number: \(text)")
        let exact = await search(document, Self.printed, SearchOptions())
        let stripped = await search(document, Self.typed, SearchOptions(stripDigitSeparators: true))
        let wanted = try #require(exact.first?.normalizedRect)
        let placed = try #require(stripped.first?.normalizedRect)
        #expect(stripped.count == 1 && stripped.first?.matchedText.contains(Self.printed) == true,
                "\(stripped.map(\.matchedText))")
        #expect(abs(wanted.minX - placed.minX) < 0.0005 && abs(wanted.maxX - placed.maxX) < 0.0005,
                "number \(wanted), box \(placed)")
    }
}
