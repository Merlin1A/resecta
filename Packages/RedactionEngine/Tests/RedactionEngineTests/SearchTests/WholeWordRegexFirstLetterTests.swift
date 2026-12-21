import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

/// Whole word on, Search with the pattern option, and a match that starts
/// inside the first letter of the searched text, where that letter is made of
/// more than one scalar. A pattern matches scalar by scalar, so it starts
/// inside a letter where typed Search does not. The whole-word check then
/// reads the character before the match, and before the text's first letter
/// there is none. Each case should count what the same letters count after a
/// word, which is what `afterAWord` asks.
///
/// On macOS each case runs in its own process, so a case that stops the
/// process fails alone: a stop reads as a signal, a wrong count as exit code
/// 1, a page whose text does not start as it was drawn as exit code 2.
/// Elsewhere a stop takes the whole run with it: run this suite by itself.
@Suite("Whole word with a pattern: a match starting inside the text's first letter")
struct WholeWordRegexFirstLetterTests {
    /// Where the pattern is searched, each by the call the app makes.
    enum Route: Sendable { case preview, typedPage, scannedPage }

    enum Row: CaseIterable, Sendable {
        case hebrew, letterInside, conjunct, korean, emoji
        case telephoneSign, mean, lineBreak
    }

    /// The page's text, the pattern, and how many whole words it matches.
    static func row(_ row: Row) -> (page: String, pattern: String, count: Int) {
        switch row {
        // A vowel point inside the first letter: the match ends inside it.
        case .hebrew: ("\u{05E9}\u{05B8}\u{05C1}\u{05DC}\u{05D5}\u{05B9}\u{05DD} file", "\u{05B8}", 0)
        // RA, the third of the first letter's four scalars, and a part of two later words.
        case .letterInside: ("\u{0936}\u{094D}\u{0930}\u{0940} \u{0930}\u{093E}\u{092E} \u{0936}\u{0930}\u{094D}\u{092E}\u{093E} file notes", "\u{0930}", 0)
        // From the second letter of the first conjunct to the word's end.
        case .conjunct: ("\u{0915}\u{094D}\u{0937}\u{092E}\u{093E} file", "\u{0937}\u{092E}\u{093E}", 1)
        // A syllable after a leading consonant, to the word's end.
        case .korean: ("\u{110F}\u{CE74} file", "\u{CE74}", 1)
        // One person of a family.
        case .emoji: ("\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467} file", "\u{1F469}", 1)
        // A telephone sign and the mark that draws it in colour, before a number.
        case .telephoneSign: ("\u{260E}\u{FE0F} 555-0144 office", #".{1,2}\d{3}-\d{4}"#, 1)
        // A letter with a line over it, as a mean is written.
        case .mean: ("x\u{0304} = 5.2 mmol", #". = \d"#, 1)
        // A page that begins with a line break of two characters.
        case .lineBreak: ("\r\nHartwell file", #"\n\w+"#, 1)
        }
    }

    enum Failure: Error { case noPage, textNotReadAsDrawn }

    static func count(_ row: Row, _ route: Route, after word: String = "") async throws -> Int {
        let (letters, pattern, _) = Self.row(row), page = word + letters
        var options = SearchOptions()
        options.wholeWord = true
        let mode = SearchMode.regex(pattern, options: options)
        switch route {
        case .preview:
            return await DocumentSearcher().previewMatches(
                mode: mode, scope: .wholeDocument, currentPageIndex: 0, totalPageCount: 1,
                pageTextProvider: { _ in page }).totalCount
        case .typedPage:
            // One glyph a scalar, each with its own text, so the page reads back
            // scalar for scalar; a drawn Hindi word does not.
            guard let document = PDFDocument(data: TestFixtures.joinedGlyphPDF(lines: [page])) else { throw Failure.noPage }
            let text = document.page(at: 0)?.string ?? ""
            guard text.unicodeScalars.starts(with: page.unicodeScalars) else { throw Failure.textNotReadAsDrawn }
            var rows = 0
            for await _ in DocumentSearcher().search(SendablePDFDocument(document), mode: mode, progress: { _, _ in }) { rows += 1 }
            return rows
        case .scannedPage:
            return try await OCRConfusableSearchTests.results([OCRConfusableSearchTests.line(page)], mode).1.count
        }
    }

    /// The child's body: exits 1 when the count differs, 2 when the page is
    /// not the one asked about.
    static func exitUnlessCounted(_ row: Row, _ route: Route) async {
        do {
            if try await count(row, route) != Self.row(row).count { exit(1) }
        } catch { exit(2) } // LegalPhrases:safe (Swift keyword)
    }

    @Test("Live preview: a vowel point inside a Hebrew page's first letter counts 0")
    func previewHebrew() async throws {
        #if os(macOS)
        await #expect(processExitsWith: .success) { await WholeWordRegexFirstLetterTests.exitUnlessCounted(.hebrew, .preview) }
        #else
        #expect(try await Self.count(.hebrew, .preview) == Self.row(.hebrew).count)
        #endif
    }

    @Test("Live preview: a letter that starts and ends inside the page's first letter counts 0")
    func previewLetterInside() async throws {
        #if os(macOS)
        await #expect(processExitsWith: .success) { await WholeWordRegexFirstLetterTests.exitUnlessCounted(.letterInside, .preview) }
        #else
        #expect(try await Self.count(.letterInside, .preview) == Self.row(.letterInside).count)
        #endif
    }

    @Test("Live preview: from the second letter of the page's first conjunct to the word's end counts 1")
    func previewConjunct() async throws {
        #if os(macOS)
        await #expect(processExitsWith: .success) { await WholeWordRegexFirstLetterTests.exitUnlessCounted(.conjunct, .preview) }
        #else
        #expect(try await Self.count(.conjunct, .preview) == Self.row(.conjunct).count)
        #endif
    }

    @Test("Live preview: a syllable after a leading consonant at the page's start counts 1")
    func previewKorean() async throws {
        #if os(macOS)
        await #expect(processExitsWith: .success) { await WholeWordRegexFirstLetterTests.exitUnlessCounted(.korean, .preview) }
        #else
        #expect(try await Self.count(.korean, .preview) == Self.row(.korean).count)
        #endif
    }

    @Test("Live preview: one person of a family emoji at the page's start counts 1")
    func previewEmoji() async throws {
        #if os(macOS)
        await #expect(processExitsWith: .success) { await WholeWordRegexFirstLetterTests.exitUnlessCounted(.emoji, .preview) }
        #else
        #expect(try await Self.count(.emoji, .preview) == Self.row(.emoji).count)
        #endif
    }

    @Test("Search on a typed page: a letter that starts and ends inside the page's first letter lists nothing")
    func typedLetterInside() async throws {
        #if os(macOS)
        await #expect(processExitsWith: .success) { await WholeWordRegexFirstLetterTests.exitUnlessCounted(.letterInside, .typedPage) }
        #else
        #expect(try await Self.count(.letterInside, .typedPage) == Self.row(.letterInside).count)
        #endif
    }

    @Test("Search on a scanned page: a letter that starts and ends inside the line's first letter lists nothing")
    func scannedLetterInside() async throws {
        #if os(macOS)
        await #expect(processExitsWith: .success) { await WholeWordRegexFirstLetterTests.exitUnlessCounted(.letterInside, .scannedPage) }
        #else
        #expect(try await Self.count(.letterInside, .scannedPage) == Self.row(.letterInside).count)
        #endif
    }

    @Test("Live preview: a number after a telephone sign that begins the page counts 1")
    func previewTelephoneSign() async throws {
        #if os(macOS)
        await #expect(processExitsWith: .success) { await WholeWordRegexFirstLetterTests.exitUnlessCounted(.telephoneSign, .preview) }
        #else
        #expect(try await Self.count(.telephoneSign, .preview) == Self.row(.telephoneSign).count)
        #endif
    }

    @Test("Live preview: a value after a letter with a line over it counts 1")
    func previewMean() async throws {
        #if os(macOS)
        await #expect(processExitsWith: .success) { await WholeWordRegexFirstLetterTests.exitUnlessCounted(.mean, .preview) }
        #else
        #expect(try await Self.count(.mean, .preview) == Self.row(.mean).count)
        #endif
    }

    @Test("Live preview: a word after the line break that begins the page counts 1")
    func previewLineBreak() async throws {
        #if os(macOS)
        await #expect(processExitsWith: .success) { await WholeWordRegexFirstLetterTests.exitUnlessCounted(.lineBreak, .preview) }
        #else
        #expect(try await Self.count(.lineBreak, .preview) == Self.row(.lineBreak).count)
        #endif
    }

    @Test("The same letters after a word count the same, on each route", arguments: Row.allCases)
    func afterAWord(row: Row) async throws {
        #expect(try await Self.count(row, .preview, after: "Patient ") == Self.row(row).count, "the live preview")
        // A recognised line holds no line break.
        if row != .lineBreak {
            #expect(try await Self.count(row, .scannedPage, after: "Patient ") == Self.row(row).count, "a scanned page")
        }
    }

    // MARK: - One answer with typed Search

    /// A name, and a word on the page that begins with it.
    static let sameLetters: [(term: String, word: String, count: Int)] = [
        ("Jane", "Jane", 1),
        ("Jane", "Janet", 0),
        // The page's next vowel sign joins the name's last letter.
        ("\u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}", "\u{0AB0}\u{0AAE}\u{0AC7}\u{0AB6}\u{0AC7}", 0),
        // A sign that is no letter by itself joins it to the page's next one.
        ("\u{0930}\u{093E}\u{092E}", "\u{0930}\u{093E}\u{092E}\u{094D}\u{092F}\u{093E}", 0),
    ]

    @Test("The same letters are a whole word, or not, for a pattern as for typed Search", arguments: sameLetters)
    func sameAnswerAsTypedSearch(term: String, word: String, count: Int) async throws {
        func counted(_ mode: (SearchOptions) -> SearchMode, wholeWord: Bool) async -> Int {
            var options = SearchOptions()
            options.wholeWord = wholeWord
            let page = "Patient " + word + " file"
            return await DocumentSearcher().previewMatches(
                mode: mode(options), scope: .wholeDocument, currentPageIndex: 0, totalPageCount: 1,
                pageTextProvider: { _ in page }).totalCount
        }
        let typed = { SearchMode.text(term, options: $0) }, pattern = { SearchMode.regex(term, options: $0) }
        try #require(await counted(typed, wholeWord: false) == 1, "typed Search matches the letters")
        try #require(await counted(pattern, wholeWord: false) == 1, "the pattern matches the letters")
        #expect(await counted(typed, wholeWord: true) == count, "typed Search")
        #expect(await counted(pattern, wholeWord: true) == count, "the pattern")
    }

    // MARK: - A sign that is no letter, after the match

    /// A pattern, and the word on the page, whose last letter carries a sign.
    static let signs: [(pattern: String, word: String, count: Int)] = [
        // An invisible joiner after the name, and one that joins it to a letter.
        ("Jane", "Jane\u{200D}", 1),
        ("Jane", "Jane\u{200C}", 1),
        ("Jane", "Jane\u{200D}t", 0),
        // A line over a letter, a variant of a kanji, a digit as a key.
        ("x", "x\u{0304}", 1),
        ("\u{845B}", "\u{845B}\u{E0100}", 1),
        ("1", "1\u{FE0F}\u{20E3}", 1),
    ]

    @Test("A word ends before a sign that is no letter, and goes on where a letter follows the sign", arguments: signs)
    func signAfterTheMatch(pattern: String, word: String, count: Int) async {
        var options = SearchOptions()
        options.wholeWord = true
        let page = "Patient " + word + " file"
        let counted = await DocumentSearcher().previewMatches(
            mode: .regex(pattern, options: options), scope: .wholeDocument, currentPageIndex: 0, totalPageCount: 1,
            pageTextProvider: { _ in page }).totalCount
        #expect(counted == count, "\(word.debugDescription)")
    }
}
