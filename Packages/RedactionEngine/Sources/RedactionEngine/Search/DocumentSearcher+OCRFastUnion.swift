import CoreGraphics
import Foundation
import PDFKit

// Text recognition on iOS 27 can lose a word on a scanned page that its
// fast read of the same image still has (a line read as noise, two words
// read as one). On iOS 27 the routes that search a scanned page's
// recognized text (the per-line literal path, the regex fallback and the
// PII Scan) also run over the page's fast read, and add what only it
// matched. iOS 26 reads one recognition, as before.
extension DocumentSearcher {

    #if DEBUG
    /// Test seam: recognised lines whose text is in this set are left out of
    /// the lines a match's box is looked up in, so a match on them has no
    /// line to be placed on. No real reading does that today (each line's
    /// offsets cover its own text); the seam plants the drift a no-box row
    /// guards. Keyed by the planted line's text, so other tests are untouched.
    static let injectedUnplacedLines = UnplacedLineTexts()
    #endif

    /// The lines a page's recognised matches are boxed on: all of them, but
    /// for the test seam above.
    nonisolated static func boxLookupLines(_ lines: [NormalizedLineEntry]) -> [NormalizedLineEntry] {
        #if DEBUG
        let unplaced = injectedUnplacedLines.texts
        if !unplaced.isEmpty { return lines.filter { !unplaced.contains($0.normalizedText) } }
        #endif
        return lines
    }

    /// Whether this OS reads the fast recognition beside the accurate one.
    nonisolated static var readsFastOCRBeside: Bool {
        if #available(iOS 27, *) { return true }
        return false
    }

    /// The union of one route's matches over a page's accurate read and over
    /// its fast read. Accurate matches of one term with one box (the matches
    /// on one recognised line) form a group; the fast matches of that term
    /// whose boxes overlap the group's by at least half the smaller box are
    /// its fast matches, each taken by one group only. When the fast read
    /// holds MORE matches there than the accurate read, each fast match is
    /// an occurrence and the group's matches give way to them; but the fast
    /// boxes may not cover the occurrence the accurate read did match, so
    /// the accurate box is never given up: the first of the fast matches is
    /// boxed by the union of its box and the accurate one. Otherwise each
    /// fast match pairs with one accurate match, which is kept, boxed by the
    /// union of the two (the larger cover). Every fast match no group took
    /// is added. A match whose box grew keeps its read's own box as its
    /// `identityRect`, which a hybrid page tells repeats by. Added matches
    /// take their place in page order; the accurate matches keep theirs.
    nonisolated static func unionFastOCRResults(
        accurate: [SearchResult], fast: [SearchResult]
    ) -> [SearchResult] {
        guard !fast.isEmpty else { return accurate }
        var groups: [[Int]] = []
        for index in accurate.indices {
            if accurate[index].hasBox, let group = groups.firstIndex(where: {
                accurate[$0[0]].hasBox && accurate[$0[0]].term == accurate[index].term
                    && accurate[$0[0]].normalizedRect == accurate[index].normalizedRect
            }) {
                groups[group].append(index)
            } else {
                groups.append([index])
            }
        }
        var merged = accurate
        var givenWay = Set<Int>()      // accurate matches fast ones stand for
        var taken = Set<Int>()         // fast matches a group took
        var added: [SearchResult] = []
        for group in groups {
            let first = accurate[group[0]]
            guard first.hasBox else {
                // A match with no box: the fast read's match of the same term
                // and text is its repeat, not a second match (one-for-one).
                if let repeated = fast.indices.first(where: {
                    !taken.contains($0) && !fast[$0].hasBox
                        && fast[$0].term == first.term && fast[$0].matchedText == first.matchedText
                }) { taken.insert(repeated) }
                continue
            }
            let hits = fast.indices.filter {
                !taken.contains($0) && fast[$0].hasBox && fast[$0].term == first.term
                    && overlapsHalfTheSmaller(first.normalizedRect, fast[$0].normalizedRect)
            }
            taken.formUnion(hits)
            if hits.count > group.count {
                givenWay.formUnion(group)
                var matches = hits.map { fast[$0] }
                matches[0] = matches[0].boxed(matches[0].normalizedRect.union(first.normalizedRect),
                                              identity: matches[0].normalizedRect)
                added += matches
            } else {
                for (a, f) in zip(group, hits) {
                    merged[a] = merged[a].boxed(merged[a].normalizedRect.union(fast[f].normalizedRect),
                                                identity: merged[a].normalizedRect)
                }
            }
        }
        added += fast.indices.filter { !taken.contains($0) }.map { fast[$0] }
        var result = merged.indices.filter { !givenWay.contains($0) }.map { merged[$0] }
        for match in added { insertInPageOrder(match, into: &result) }
        return result
    }

    /// Inserts `match` before the first result below it on the page, or, on
    /// the same row, before the first result to its right.
    nonisolated static func insertInPageOrder(_ match: SearchResult, into results: inout [SearchResult]) {
        // A match with no box has no place on the page: it follows the rest.
        guard match.hasBox else { results.append(match); return }
        let box = match.normalizedRect
        let index = results.firstIndex { other in
            let otherBox = other.normalizedRect
            if sharesRow(box, otherBox) { return box.minX < otherBox.minX }
            return otherBox.midY < box.midY   // bottom-left origin: lower on the page
        } ?? results.endIndex
        results.insert(match, at: index)
    }

    /// Whether two boxes overlap vertically by at least half the shorter one.
    nonisolated static func sharesRow(_ a: CGRect, _ b: CGRect) -> Bool {
        min(a.maxY, b.maxY) - max(a.minY, b.minY) >= 0.5 * min(a.height, b.height)
    }

    /// Whether two boxes overlap by at least half the smaller one's area.
    nonisolated static func overlapsHalfTheSmaller(_ a: CGRect, _ b: CGRect) -> Bool {
        let overlap = a.intersection(b)
        guard !overlap.isNull, !overlap.isEmpty else { return false }
        let smaller = min(a.width * a.height, b.width * b.height)
        return smaller > 0 && overlap.width * overlap.height >= 0.5 * smaller
    }

    /// Search a scanned (no-text-layer) page via OCR + regex.
    /// Called by `searchRegex` when `options.includeOCR` is true and the
    /// page's text layer is empty.
    ///
    /// Normalization ordering:
    ///   1. Two readings: the lines as Vision read them, and the lines
    ///      through OCRTextNormalizer's confusable correction.
    ///   2. Each reading's lines are joined with "\n" preserving line offsets.
    ///   3. NFKC (normalizeUnicode option) is NOT applied here — the regex
    ///      pattern was authored by the user for literal match; applying NFKC
    ///      to the body only (not the pattern) would silently break ASCII
    ///      patterns. This is consistent with the text-layer path in searchRegex.
    /// Takes the caller's already-compiled (and safety-validated)
    /// `NSRegularExpression` — re-validating/re-compiling the pattern
    /// string here repeated the full precheck once per scanned page.
    func searchPageViaOCRFallback_regex(
        page: PDFPage,
        pageIndex: Int,
        regex: NSRegularExpression,
        options: SearchOptions
    ) async -> [SearchResult] {
        let lines = await ocrLines(for: page, pageIndex: pageIndex)
        let accurate = regexOCRMatches(lines: lines, page: page, pageIndex: pageIndex, regex: regex, options: options,
                                       reportsToSinks: true)
        // iOS 27: the same pattern over the page's fast read, merged.
        guard Self.readsFastOCRBeside, let fast = ocrPageCache.fastLines(for: pageIndex), !fast.isEmpty else {
            return accurate
        }
        return Self.unionFastOCRResults(
            accurate: accurate,
            fast: regexOCRMatches(lines: fast, page: page, pageIndex: pageIndex, regex: regex, options: options,
                                  reportsToSinks: false))
    }

    /// The regex fallback over one recognition of a scanned page. The page's
    /// timeout is reported only when `reportsToSinks` (not again for the
    /// fast read's pass on iOS 27).
    func regexOCRMatches(
        lines: [OCREngine.TextLine],
        page: PDFPage,
        pageIndex: Int,
        regex: NSRegularExpression,
        options: SearchOptions,
        reportsToSinks: Bool
    ) -> [SearchResult] {
        guard !lines.isEmpty else { return [] }

        // The two readings (`ocrReadings`), each its lines joined with "\n":
        // `Room \d+` matches the "Room 101" Vision read, which the
        // correction turns into "Room IOI", and a digit pattern still
        // matches a digit the correction restored ("67B9" → "6789").
        let (rawLines, correctedLines) = ocrReadings(lines)
        // Page-side smart punctuation, same contract as the text-layer regex
        // path: 1:1, so the UTF-16 NSRanges stay aligned with the offsets.
        let readings = [rawLines, correctedLines].map { lines -> String in
            let joined = lines.joined(separator: "\n")
            return options.normalizeSmartPunctuation ? TextNormalizer.normalizeSmartPunctuation(joined) : joined
        }
        guard !readings[0].isEmpty else { return [] }
        // Each line's start in the joined text, in UTF-16 units (one line
        // feed after each line), for the line union behind every rect.
        var lineOffsets: [NormalizedLineEntry] = []
        var cursor = 0
        for (line, text) in zip(lines, rawLines) {
            lineOffsets.append(NormalizedLineEntry(
                start: cursor, normalizedText: text,
                normalizedRect: line.normalizedRect, confidence: line.confidence))
            cursor += text.utf16.count + 1
        }

        var results: [SearchResult] = []
        let avgConfidence = averageOCRConfidence(lines)

        // Wrap page in SendablePDFPage so the enumerateMatches closure
        // (which is @Sendable in Swift 6.2 strict mode) can capture it
        // without a Sendable violation — same pattern as searchRegex.
        let sendablePage = SendablePDFPage(page)

        // Per-page timeout matching the text-layer regex path.
        let effectiveTimeout: Duration = regexTimeoutOverride ?? Self.perPageRegexTimeout
        let startTime = ContinuousClock.now
        // Snapshot the timeout sink — invoked synchronously inside the
        // enumerateMatches closure where actor re-entry is not permitted.
        let snapshotTimeoutSink = reportsToSinks ? self.regexTimeoutSink : nil
        // One time budget across both readings, reported once; a range both
        // readings match is kept once (the raw reading's).
        var timedOut = false
        var kept = Set<NSRange>()

        for (index, searchText) in readings.enumerated() where !timedOut && (index == 0 || searchText != readings[0]) {
            let nsString = searchText as NSString
            SearchCore.enumerateRegexMatches(
                in: searchText, regex: regex,
                wholeWord: options.wholeWord, unconvertibleRangePasses: false,
                cap: nil,
                timeout: effectiveTimeout, startTime: startTime,
                onTimeout: { timedOut = true; snapshotTimeoutSink?(pageIndex) }
            ) { matchRange in
                guard kept.insert(matchRange).inserted else { return false }
                // The union of every recognised line the match overlaps; a
                // match no line covers is found with no box, listed, never dropped.
                let mapped = ocrUnionRect(
                    forUTF16Range: matchRange, lineOffsets: Self.boxLookupLines(lineOffsets), page: sendablePage.page)

                let matchedText = nsString.substring(with: matchRange)
                let window = contextSnippet(text: searchText, matchNSRange: matchRange)

                let match = mapped.map { mapped in
                    SearchResult(
                        pageIndex: pageIndex,
                        normalizedRect: mapped.rect,
                        matchedText: matchedText,
                        contextSnippet: window.snippet,
                        source: .ocr(confidence: avgConfidence),
                        term: regex.pattern,
                        matchRangeInSnippet: window.matchRange
                    )
                } ?? .unboxed(
                    pageIndex: pageIndex, matchedText: matchedText, contextSnippet: window.snippet,
                    source: .ocr(confidence: avgConfidence), term: regex.pattern,
                    matchRangeInSnippet: window.matchRange)
                // A match only the corrected reading holds takes its place in
                // page order among the raw reading's, as a fast-only match does.
                if index == 0 {
                    results.append(match)
                } else {
                    Self.insertInPageOrder(match, into: &results)
                }
                return true
            }
        }

        return results
    }
}

extension SearchResult {
    /// This result with another box, and `identity` as the box its read gave
    /// it; every other field kept.
    func boxed(_ rect: CGRect, identity: CGRect) -> SearchResult {
        var result = SearchResult(
            id: id, pageIndex: pageIndex, normalizedRect: rect, matchedText: matchedText,
            contextSnippet: contextSnippet, source: source, term: term, isSelected: isSelected,
            piiCategory: piiCategory, piiConfidence: piiConfidence, rationale: rationale,
            matchRangeInSnippet: matchRangeInSnippet, occurrenceID: occurrenceID,
            textLayerRect: textLayerRect, inkFitDegraded: inkFitDegraded,
            hasBox: hasBox, liesOffVisiblePage: liesOffVisiblePage)
        result.identityRect = rect == identity ? nil : identity
        result.isUncorrectedReadingAddition = isUncorrectedReadingAddition
        result.isAddedBeside = isAddedBeside
        result.isFoundWithoutAccents = isFoundWithoutAccents
        result.takenIn = takenIn
        return result
    }
}

#if DEBUG
/// The planted line texts of `DocumentSearcher.injectedUnplacedLines`.
final class UnplacedLineTexts: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Set<String> = []
    var texts: Set<String> { lock.lock(); defer { lock.unlock() }; return stored }
    func insert(_ text: String) { lock.lock(); stored.insert(text); lock.unlock() }
    func remove(_ text: String) { lock.lock(); stored.remove(text); lock.unlock() }
}
#endif
