import Foundation

// The OCR Check's cross-line fragment read. A search match that wraps onto
// a second line is boxed one line at a time; with only one line's box
// applied, the rest of the match stays printed on the neighbouring line,
// where no box sits beside it on its own line. This arm reads that shape:
// an OCR line that OPENS with the term's trailing whole words right below a
// box a search placed at the END of the line above, or one that ENDS with
// the term's leading whole words right above such a box at the START of the
// line below. Whole words of a term of two or more words only, and only
// beside a search's box: a hand box vouches for no search.

extension VerificationEngine {

    /// Whether `hit` (its recognised `text`) carries part of `term` across a
    /// line break from a search-placed box among `pageRegions`. `hits` are
    /// the page's other OCR lines: a box with recognised text after it on
    /// its own line does not end that line (and one with text before it
    /// does not open its line). Boxes, hits and regions share the
    /// normalized bottom-left space. Where such a box stands is asked first,
    /// as in `fragmentBesideRegion`.
    static func fragmentAcrossLineBreak(
        hit: OCRHit, text: String, hits: [OCRHit], term: SensitiveTerm, pageRegions: [RedactionRegion]
    ) -> Bool {
        !fragmentLettersAcrossLineBreak(hit: hit, text: text, hits: hits, term: term, pageRegions: pageRegions).isEmpty
    }

    /// The same question answered with the letters read there, folded: the
    /// term's trailing words, its leading words, or both, the most words
    /// that fit; none when there is no fragment. A line that begins or ends
    /// with the whole term has the whole term standing there.
    static func fragmentLettersAcrossLineBreak(
        hit: OCRHit, text: String, hits: [OCRHit], term: SensitiveTerm, pageRegions: [RedactionRegion]
    ) -> [[Character]] {
        let box = searchBoxOnTheNextLine(to: hit.box, hits: hits, among: pageRegions)
        guard box.above || box.below else { return [] }
        let termWords = foldedWords(term.text)
        let lineWords = foldedWords(text)
        guard termWords.count >= 2, !lineWords.isEmpty else { return [] }
        let pieces = 1..<termWords.count
        var letters: [[Character]] = []
        if box.above, let tail = pieces.last(where: { lineWords.prefix($0).elementsEqual(termWords.suffix($0)) }) {
            letters.append(Array((lineWords.starts(with: termWords) ? termWords[...] : termWords.suffix(tail)).joined()))
        }
        if box.below, let head = pieces.last(where: { lineWords.suffix($0).elementsEqual(termWords.prefix($0)) }) {
            letters.append(Array((lineWords.suffix(termWords.count).elementsEqual(termWords) ? termWords[...] : termWords.prefix(head)).joined()))
        }
        return letters
    }

    /// Whether a box a search placed ends the line directly above a line's
    /// box, and whether one opens the line directly below it.
    static func searchBoxOnTheNextLine(
        to box: CGRect, hits: [OCRHit], among pageRegions: [RedactionRegion]
    ) -> (above: Bool, below: Bool) {
        let lineHeight = box.height
        guard lineHeight > 0 else { return (false, false) }
        func isNextLine(_ gap: CGFloat) -> Bool { gap >= -lineHeight * 0.5 && gap <= lineHeight }
        var found = (above: false, below: false)
        for region in pageRegions {
            guard case .searchMatch = region.source else { continue }
            let rect = region.normalizedRect
            if !found.above, isNextLine(rect.minY - box.maxY),
               !hits.contains(where: { sharesBand($0.box, rect) && $0.box.minX >= rect.maxX }) {
                found.above = true
            }
            if !found.below, isNextLine(box.minY - rect.maxY),
               !hits.contains(where: { sharesBand($0.box, rect) && $0.box.maxX <= rect.minX }) {
                found.below = true
            }
        }
        return found
    }

    /// The whitespace-separated words of `text`, each in the fragment
    /// comparison's fold (normalized, lowercased, separators dropped).
    private static func foldedWords(_ text: String) -> [[Character]] {
        TextNormalizer.normalize(text).split(whereSeparator: { $0.isWhitespace })
            .map { fragmentFold(String($0)) }.filter { !$0.isEmpty }
    }

    /// Two boxes on one line: they overlap vertically by at least half the
    /// shorter one's height.
    private static func sharesBand(_ a: CGRect, _ b: CGRect) -> Bool {
        let overlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        return overlap >= min(a.height, b.height) * 0.5
    }
}
