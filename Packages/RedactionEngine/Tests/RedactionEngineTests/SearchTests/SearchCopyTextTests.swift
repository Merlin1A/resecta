import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

/// Search reads its own copy of the open document (`SearchCopyMaker`),
/// routed page by page by the open document's own text-layer status (the
/// app's `DocumentState.searchTextLayerStatus`). The copy must hold the
/// page's text, so Search matches every word the page prints, as often as it
/// prints it. Each page is opened as an import opens it, from the file's
/// bytes. On the iOS 26.4.1 simulator, PDFKit's write of two of these pages
/// lost or changed their text: letters written as one joined shape (a
/// ligature whose ToUnicode entry expands it), and text under a redaction
/// mark another app drew but did not apply. The third page, a word written
/// with a soft hyphen, kept its text there when set in this font; its test
/// guards that case.
@Suite("The search copy keeps the page's text", .tags(.search))
struct SearchCopyTextTests {

    /// The page as an import opens it: the document read from the file's bytes, beside those bytes.
    static func fixture(_ name: String) throws -> SearchCopySource {
        let url = try #require(Bundle.module.url(
            forResource: name, withExtension: "pdf", subdirectory: "TestResources/SearchCopy"),
            "\(name).pdf must be bundled in TestResources/SearchCopy")
        let bytes = try Data(contentsOf: url)
        return SearchCopySource(document: SendablePDFDocument(try #require(PDFDocument(data: bytes))), bytes: bytes)
    }

    /// The copy the app makes.
    static func searchCopy(of source: SearchCopySource) throws -> PDFDocument {
        try #require(SearchCopyMaker.copy(of: source))
    }

    /// Each page's route as the app sets it at import, read on the open document.
    static func routes(_ document: PDFDocument) -> [Int: TextLayerStatus] {
        var status: [Int: TextLayerStatus] = [:]
        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { continue }
            let found = TextLayerDetector.detectTextLayer(page)
            status[i] = found == .rich && TextLayerDetector.unreadableForSearch(page) ? .sparse : found
        }
        return status
    }

    /// A typed search with the app's default options, routed by `status`.
    static func count(_ document: PDFDocument, _ word: String, status: [Int: TextLayerStatus]) async -> Int {
        let searcher = DocumentSearcher()
        await searcher.setTextLayerStatus(status)
        var n = 0
        for await _ in searcher.search(SendablePDFDocument(document), mode: .text(word, options: SearchOptions()), progress: { _, _ in }) {
            n += 1
        }
        return n
    }

    static func expectFoundAsOften(_ file: String, _ word: String) async throws {
        let source = try fixture(file)
        let shown = source.document.document
        let copy = try searchCopy(of: source)
        let status = routes(shown)
        let onPage = await count(shown, word, status: status)
        let onCopy = await count(copy, word, status: status)
        #expect(onPage >= 1, "\(file): the page prints \"\(word)\"")
        #expect(onCopy == onPage, "\(file): Search found \"\(word)\" \(onCopy) times on the search copy and \(onPage) times on the page")
    }

    static let joinedLetterWords = [
        "affidavit", "difficult", "efficient", "effort", "fiancée's", "filed",
        "find", "flat", "officer's", "office", "waffle-free",  // LegalPhrases:safe (a word on the test page)
    ]

    @Test("A word written with joined letters is found on the search copy as often as on the page",
          arguments: joinedLetterWords)
    func joinedLetters(word: String) async throws {
        try await Self.expectFoundAsOften("joined-letters-tounicode", word)
    }

    @Test("The name under a redaction mark that was not applied is found on the search copy")
    func underUnappliedMark() async throws {
        try await Self.expectFoundAsOften("unapplied-redact-mark", "Marisol Vance-Oduya")
    }

    @Test("A word written with a soft hyphen is found on the search copy in every place it is printed")
    func softHyphen() async throws {
        try await Self.expectFoundAsOften("hidden-hyphen", "Johanson")
    }

    @Test("The search copy's page text is the page's own",
          arguments: ["joined-letters-tounicode", "unapplied-redact-mark", "hidden-hyphen"])
    func pageText(file: String) throws {
        let source = try Self.fixture(file)
        let shown = source.document.document
        let copy = try Self.searchCopy(of: source)
        #expect(copy.pageCount == shown.pageCount)
        for i in 0..<shown.pageCount {
            #expect(copy.page(at: i)?.string == shown.page(at: i)?.string, "\(file) page \(i + 1)")
        }
    }
}
