import Foundation
import PDFKit

// Where a person's own Scan term that the checks' reading does not return
// could stand. A saved term is looked for in every file, so a name in Russian
// letters would leave the Detection Sweep unable to say "Passed" on each
// plain English one. The source says more than the exported page, which is a
// picture: a page whose own text can be read, with no picture on it that
// holds more, and with none of the term's unread letters in that text, does
// not hold the term. Every other page may, and is named.
//
// Not seen here: a text layer that gives wrong letters, letters drawn as
// shapes on a page that also has text, and words in small pictures (stamps,
// logos), however many, which Search does not read either.

struct UnreadTermPages {

    /// The pages of an export of `pageCount` pages where a term or a pattern
    /// of `words` could stand, 0-based. Every page with no source to ask, or
    /// one still locked; a page the source does not open is one of them.
    /// Throws only `CancellationError`.
    static func pages(for words: WordsNotLookedFor, in source: SendablePDFDocument?, pageCount: Int) throws -> [Int] {
        guard words.holdsScanTerms else { return [] }
        guard let document = source?.document, !document.isLocked else { return Array(0..<pageCount) }
        let rule = UnreadTermPages(words)
        return try (0..<pageCount).filter { index in
            try Task.checkCancellation()
            return autoreleasepool {
                guard index < document.pageCount, let page = document.page(at: index) else { return true }
                return rule.couldStand(on: page)
            }
        }
    }

    /// The letters of the terms that the reading does not return.
    private let letters: Set<Unicode.Scalar>
    /// The words of the terms that a page can print without those letters, as
    /// `plainCapitals` writes them.
    private let wordsInCapitals: [String]
    private let hasPattern: Bool
    private let hasLatinLetter: Bool
    /// A pattern a page can match without a letter that says so.
    private let isOnEveryPage: Bool

    init(_ words: WordsNotLookedFor) {
        letters = words.scanTerms.reduce(into: []) { $0.formUnion(ReadableLetters.unreadLetters(of: $1, by: .accurate)) }
        wordsInCapitals = words.scanTerms.flatMap { $0.split(whereSeparator: \.isWhitespace).map(String.init) }
            .filter { ReadableLetters.hidesInAnotherCase($0, by: .accurate) }.map(Self.plainCapitals)
        hasPattern = !words.scanPatterns.isEmpty
        let ofPatterns = words.scanPatterns.reduce(into: Set<Unicode.Scalar>()) {
            $0.formUnion(ReadableLetters.unreadLetters(of: $1, by: .accurateWithAccents))
        }
        hasLatinLetter = letters.union(ofPatterns).contains { ReadableLetters.isLatin($0) }
        isOnEveryPage = words.scanPatterns.contains { ReadableLetters.hidesInAnotherCase($0, by: .accurateWithAccents) }
    }

    /// Whether one of them could stand on `page`: read by recognition, as
    /// Search routes it, or beside its text (a scan, a photo, an ID), or with
    /// a letter in its text that `couldStand(in:)` says could be theirs.
    func couldStand(on page: PDFPage) -> Bool {
        guard !isOnEveryPage, TextLayerDetector.detectTextLayer(page) == .rich, !TextLayerDetector.unreadableForSearch(page),
              let text = page.string, !PageImageCensus.carriesImageContent(page) else { return true }
        return couldStand(in: text)
    }

    /// Whether one of them could stand in `text`, the whole text of a page. A
    /// character the text layer could not give (U+FFFD) could be any letter.
    /// Letters are compared composed and in every case. An old text layer
    /// stores an accent beside its letter, on a dotless i or before it
    /// ("Benoˆıt"), and that composes to nothing: such a page could hold any
    /// accented Latin letter. A pattern says little about the words it
    /// matches, so for one, every letter it could need counts.
    func couldStand(in text: String) -> Bool {
        let page = TextNormalizer.normalize(text)
        if page.unicodeScalars.contains(where: { $0 == "\u{FFFD}" || letters.contains($0) }) { return true }
        if hasLatinLetter, page.unicodeScalars.contains(where: Self.isAccentAlone) { return true }
        if hasPattern, ReadableLetters.holdsAnyLetter(notReadBy: .accurateWithAccents, in: page) { return true }
        guard !wordsInCapitals.isEmpty else { return false }
        let capitals = Self.plainCapitals(text)
        return wordsInCapitals.contains { capitals.contains($0) }
    }

    /// An accent that is part of no letter, or an i or j without its dot.
    private static func isAccentAlone(_ scalar: Unicode.Scalar) -> Bool {
        (0x300...0x36F).contains(scalar.value) || ["\u{2C6}", "\u{2C7}", "\u{131}", "\u{237}"].contains(scalar)
    }

    /// As capitals without accents print it, so that "ı", "i" and "I" are one.
    private static func plainCapitals(_ text: String) -> String {
        TextNormalizer.foldDiacritics(TextNormalizer.normalize(text).lowercased().uppercased()).normalized
    }
}
