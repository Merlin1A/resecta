import CoreGraphics
import Foundation

// Text recognition can lose an accent: "García" comes back as "Garcia". Typed
// search takes the accents off both sides on a recognised page; a person's
// own Scan terms are compared there with their accents first, and once more
// without them (`UserTermMatcher.alwaysFlagHits(in:recognised:)`). What only
// the second way gives goes beside everything else: it takes no part in the
// merges of the readings, nor in the one with the typed text, so every other
// row of the page is the one it was.
extension DocumentSearcher {

    /// A term found only without its accents: its result, its word (`plain`),
    /// and how often a reading of the page prints that word on its line, with
    /// accents or without.
    struct FoundWithoutAccents {
        let result: SearchResult
        let word: String
        let printed: Int
    }

    /// The readings of a recognised page put together: what they found as it
    /// is by `mergedReadings`, and beside it the terms found only without
    /// accents, for `addingWithoutAccents`. A place that both accurate
    /// readings give counts once, as the corrected one has it.
    nonisolated static func recognisedScan(
        corrected: [OCRScanHit], uncorrected: [OCRScanHit], fast: [OCRScanHit], lines: [NSRange]
    ) -> RecognisedScan {
        func asPrinted(_ hits: [OCRScanHit]) -> [OCRScanHit] { hits.filter { !$0.result.isFoundWithoutAccents } }
        var scan = mergedReadings(
            corrected: asPrinted(corrected), uncorrected: asPrinted(uncorrected), fast: asPrinted(fast), lines: lines)
        guard (corrected + uncorrected + fast).contains(where: \.result.isFoundWithoutAccents) else { return scan }

        // Every hit of the person's own terms, with its word.
        func own(_ hits: [OCRScanHit]) -> [(hit: OCRScanHit, word: String)] {
            hits.filter { $0.result.term == ownTerm }.map { ($0, plain($0.result.matchedText)) }
        }
        let byCorrected = own(corrected), byFast = own(fast)
        let byUncorrected = own(uncorrected).filter { other in
            !byCorrected.contains { $0.word == other.word && lieTogether($0.hit, other.hit) }
        }.map { other in
            var other = other
            other.hit.result.isUncorrectedReadingAddition = true
            return other
        }
        let byAccurate = byCorrected + byUncorrected
        func onLine(of own: (hit: OCRScanHit, word: String), _ hits: [(hit: OCRScanHit, word: String)]) -> [SearchResult] {
            hits.filter { $0.word == own.word && isOnLine($0.hit.result, of: own.hit.result) }.map(\.hit.result)
        }
        for own in byAccurate where own.hit.result.isFoundWithoutAccents {
            let fast = onLine(of: own, byFast)
            var result = own.hit.result
            // The larger cover, as where the two readings are merged.
            if let other = fast.first, result.hasBox {
                result = result.boxed(result.normalizedRect.union(other.normalizedRect), identity: result.mergeIdentity)
            }
            scan.withoutAccents.append(FoundWithoutAccents(
                result: result, word: own.word, printed: max(onLine(of: own, byAccurate).count, fast.count)))
        }
        for own in byFast where own.hit.result.isFoundWithoutAccents {
            scan.withoutAccents.append(FoundWithoutAccents(
                result: own.hit.result, word: own.word,
                printed: max(onLine(of: own, byAccurate).count, onLine(of: own, byFast).count)))
        }
        return scan
    }

    /// `rows`, a page's recognised results, with each of `found` whose line
    /// prints its word more often than `rows` and the typed text (`typed`, on
    /// a page that has any) hold it there. So a word listed as it is, by
    /// another reading or from the typed text, is not listed a second time.
    nonisolated static func addingWithoutAccents(
        _ found: [FoundWithoutAccents], to rows: [SearchResult], typed: [(rect: CGRect, words: String)] = []
    ) -> [SearchResult] {
        guard !found.isEmpty else { return rows }
        let typed = typed.map { (rect: $0.rect, words: foldedWords(plain($0.words))) }
        var own = rows.filter { $0.term == ownTerm }.map { (result: $0, word: plain($0.matchedText)) }
        return found.reduce(into: rows) { out, new in
            let listed = own.filter { $0.word == new.word && isOnLine($0.result, of: new.result) }.count
            let held = new.result.hasBox ? copiesHeld(of: foldedWords(new.word), in: new.result.mergeIdentity, by: typed) : 0
            guard listed + held < new.printed else { return }
            own.append((new.result, new.word))
            insertInPageOrder(new.result, into: &out)
        }
    }

    /// The `term` of every result of a person's own Scan terms.
    private nonisolated static let ownTerm = "Custom"

    /// A text as two of them are told to be one word but for case and accents.
    private nonisolated static func plain(_ text: String) -> String {
        TextNormalizer.foldDiacritics(TextNormalizer.normalizeForSearch(text, caseSensitive: false)).normalized
    }

    /// Whether two results lie on one recognised line, as the merge of two
    /// readings tells it. Results with no box have no line to tell them by.
    private nonisolated static func isOnLine(_ a: SearchResult, of b: SearchResult) -> Bool {
        a.hasBox == b.hasBox && (!a.hasBox || overlapsHalfTheSmaller(a.mergeIdentity, b.mergeIdentity))
    }
}
