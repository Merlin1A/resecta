import Foundation
import Testing
@testable import RedactionEngine

/// Whole word on, and a match that starts inside the first letter of the
/// searched text, where that letter is made of more than one scalar. The match
/// is rounded out to the whole letter before the whole-word check reads the
/// text around it, so the check starts at the text's start and the search
/// returns. Typed Search and the live preview use one comparison: it starts a
/// match inside a letter where the page puts a Korean leading consonant before
/// a syllable, or inside joined emoji, and lists none for a term from a later
/// scalar of a conjunct or of a pointed Hebrew letter. On macOS each case runs
/// in its own process, so a case that stops the process fails alone: a stop
/// reads as a signal, a wrong count as exit code 1.
@Suite("Whole word: a match starting inside the text's first letter")
struct WholeWordFirstLetterTests {
    struct Case: Sendable {
        let page: String
        let term: String
        let wholeWord: Bool
        /// The live preview's count when true; typed Search's walk when false.
        let preview: Bool
        let count: Int
    }

    enum Row: Sendable {
        case previewHebrewFirst, previewConjunctFirst, previewLetterInsideFirst, previewConjunctAfterAWord, previewConjunctWholeWordOff
        case previewKoreanFirst, previewEmojiFirst
        case typedKoreanFirst, typedEmojiFirst, typedKoreanAfterAWord, typedConjunctFirst
    }

    static let hebrew = "\u{05E9}\u{05B8}\u{05C1}\u{05DC}\u{05D5}\u{05B9}\u{05DD} file"
    static let conjunct = "\u{0915}\u{094D}\u{0937}\u{092E}\u{093E} file"
    static let conjunctTerm = "\u{0937}\u{092E}\u{093E}"
    /// Three words. The first is one letter of four scalars, the third of them
    /// RA; a match there ends inside the letter, so it is not a whole word.
    static let nameLine = "\u{0936}\u{094D}\u{0930}\u{0940} \u{0930}\u{093E}\u{092E} \u{0936}\u{0930}\u{094D}\u{092E}\u{093E} file notes"
    static let korean = "\u{110F}\u{CE74} file"
    static let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467} file"

    static func row(_ row: Row) -> Case {
        switch row {
        case .previewHebrewFirst:
            Case(page: hebrew, term: "\u{05B8}", wholeWord: true, preview: true, count: 0)
        case .previewConjunctFirst:
            Case(page: conjunct, term: conjunctTerm, wholeWord: true, preview: true, count: 0)
        case .previewLetterInsideFirst:
            Case(page: nameLine, term: "\u{0930}", wholeWord: true, preview: true, count: 0)
        case .previewConjunctAfterAWord:
            Case(page: "Patient " + conjunct, term: conjunctTerm, wholeWord: true, preview: true, count: 0)
        case .previewConjunctWholeWordOff:
            Case(page: conjunct, term: conjunctTerm, wholeWord: false, preview: true, count: 0)
        case .previewKoreanFirst:
            Case(page: korean, term: "\u{CE74}", wholeWord: true, preview: true, count: 1)
        case .previewEmojiFirst:
            Case(page: family, term: "\u{1F469}", wholeWord: true, preview: true, count: 1)
        case .typedKoreanFirst:
            Case(page: korean, term: "\u{CE74}", wholeWord: true, preview: false, count: 1)
        case .typedEmojiFirst:
            Case(page: family, term: "\u{1F469}", wholeWord: true, preview: false, count: 1)
        case .typedKoreanAfterAWord:
            Case(page: "Patient " + korean, term: "\u{CE74}", wholeWord: true, preview: false, count: 1)
        case .typedConjunctFirst:
            Case(page: conjunct, term: conjunctTerm, wholeWord: true, preview: false, count: 0)
        }
    }

    static func count(_ row: Row) async -> Int {
        let c = Self.row(row)
        var options = SearchOptions()
        options.wholeWord = c.wholeWord
        if c.preview {
            let preview = await DocumentSearcher().previewMatches(
                mode: .text(c.term, options: options), scope: .wholeDocument,
                currentPageIndex: 0, totalPageCount: 1, pageTextProvider: { _ in c.page })
            return preview.totalCount
        }
        let prepared = SearchCore.preparePage(c.page, options: options)
        let query = SearchCore.preparedQuery(
            normalized: SearchCore.normalizedText(c.term, options: options), options: options)
        return SearchCore.literalSpans(
            in: prepared, query: query, comparison: [], wholeWord: c.wholeWord, cap: nil).spans.count
    }

    /// The child's body: exits 1 when the row's count differs.
    static func exitUnlessCounted(_ row: Row) async {
        if await count(row) != Self.row(row).count { exit(1) }
    }

    @Test("Live preview, Whole word on: a vowel point inside a Hebrew page's first letter counts 0")
    func previewHebrewFirstLetter() async {
        #if os(macOS)
        await #expect(processExitsWith: .success) { await WholeWordFirstLetterTests.exitUnlessCounted(.previewHebrewFirst) }
        #else
        #expect(await Self.count(.previewHebrewFirst) == Self.row(.previewHebrewFirst).count)
        #endif
    }

    @Test("Live preview, Whole word on: a term from the second letter of the page's first conjunct counts 0")
    func previewConjunctFirst() async {
        #if os(macOS)
        await #expect(processExitsWith: .success) { await WholeWordFirstLetterTests.exitUnlessCounted(.previewConjunctFirst) }
        #else
        #expect(await Self.count(.previewConjunctFirst) == Self.row(.previewConjunctFirst).count)
        #endif
    }

    @Test("Live preview, Whole word on: a term that starts and ends inside the page's first letter counts 0")
    func previewLetterInsideFirstLetter() async {
        #if os(macOS)
        await #expect(processExitsWith: .success) { await WholeWordFirstLetterTests.exitUnlessCounted(.previewLetterInsideFirst) }
        #else
        #expect(await Self.count(.previewLetterInsideFirst) == Self.row(.previewLetterInsideFirst).count)
        #endif
    }

    @Test("Live preview, Whole word on: the same term with the conjunct after a word counts 0")
    func previewConjunctAfterAWord() async {
        #if os(macOS)
        await #expect(processExitsWith: .success) { await WholeWordFirstLetterTests.exitUnlessCounted(.previewConjunctAfterAWord) }
        #else
        #expect(await Self.count(.previewConjunctAfterAWord) == Self.row(.previewConjunctAfterAWord).count)
        #endif
    }

    @Test("Live preview, Whole word off: a term from the second letter of the page's first conjunct counts 0")
    func previewConjunctWholeWordOff() async {
        #if os(macOS)
        await #expect(processExitsWith: .success) { await WholeWordFirstLetterTests.exitUnlessCounted(.previewConjunctWholeWordOff) }
        #else
        #expect(await Self.count(.previewConjunctWholeWordOff) == Self.row(.previewConjunctWholeWordOff).count)
        #endif
    }

    @Test("Live preview, Whole word on: a syllable after a leading consonant at the page's start counts 1")
    func previewKoreanFirstLetter() async {
        #if os(macOS)
        await #expect(processExitsWith: .success) { await WholeWordFirstLetterTests.exitUnlessCounted(.previewKoreanFirst) }
        #else
        #expect(await Self.count(.previewKoreanFirst) == Self.row(.previewKoreanFirst).count)
        #endif
    }

    @Test("Live preview, Whole word on: one person of a family emoji at the page's start counts 1")
    func previewFamilyEmojiFirst() async {
        #if os(macOS)
        await #expect(processExitsWith: .success) { await WholeWordFirstLetterTests.exitUnlessCounted(.previewEmojiFirst) }
        #else
        #expect(await Self.count(.previewEmojiFirst) == Self.row(.previewEmojiFirst).count)
        #endif
    }

    @Test("Typed Search, Whole word on: a syllable after a leading consonant at the page's start counts 1")
    func typedKoreanFirstLetter() async {
        #if os(macOS)
        await #expect(processExitsWith: .success) { await WholeWordFirstLetterTests.exitUnlessCounted(.typedKoreanFirst) }
        #else
        #expect(await Self.count(.typedKoreanFirst) == Self.row(.typedKoreanFirst).count)
        #endif
    }

    @Test("Typed Search, Whole word on: one person of a family emoji at the page's start counts 1")
    func typedFamilyEmojiFirst() async {
        #if os(macOS)
        await #expect(processExitsWith: .success) { await WholeWordFirstLetterTests.exitUnlessCounted(.typedEmojiFirst) }
        #else
        #expect(await Self.count(.typedEmojiFirst) == Self.row(.typedEmojiFirst).count)
        #endif
    }

    @Test("Typed Search, Whole word on: the Korean pair after a word counts 1")
    func typedKoreanAfterAWord() async {
        #if os(macOS)
        await #expect(processExitsWith: .success) { await WholeWordFirstLetterTests.exitUnlessCounted(.typedKoreanAfterAWord) }
        #else
        #expect(await Self.count(.typedKoreanAfterAWord) == Self.row(.typedKoreanAfterAWord).count)
        #endif
    }

    @Test("Typed Search, Whole word on: a term from the second letter of the page's first conjunct counts 0")
    func typedConjunctFirst() async {
        #if os(macOS)
        await #expect(processExitsWith: .success) { await WholeWordFirstLetterTests.exitUnlessCounted(.typedConjunctFirst) }
        #else
        #expect(await Self.count(.typedConjunctFirst) == Self.row(.typedConjunctFirst).count)
        #endif
    }
}
