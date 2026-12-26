import Foundation

// Shared Unicode normalization for PDF text matching. Consumed by the search
// path, by the verification engine (its text-space term checks, its decoded-
// text pass, and the byte automaton's pattern expansion), and by the
// gazetteer, surface-form and entity-clustering code that keys on normalized
// text.

/// Unicode normalization for PDF text matching.
///
/// PDF text layers frequently contain typographic ligatures (fi, fl, ffi, etc.)
/// that must be decomposed before string matching. This normalizer applies
/// targeted ligature expansion followed by NFKC normalization.
public struct TextNormalizer: Sendable {

    /// Targeted ligature expansion + NFKC normalization.
    ///
    /// Expands the five common Latin ligatures that appear in PDF text layers,
    /// then applies NFKC for remaining compatibility decomposition.
    public static func normalize(_ text: String) -> String {
        var result = text
        // Targeted ligature decomposition — order matters (ffi/ffl before fi/fl/ff)
        result = result
            .replacingOccurrences(of: "\u{FB03}", with: "ffi")  // ffi ligature
            .replacingOccurrences(of: "\u{FB04}", with: "ffl")  // ffl ligature
            .replacingOccurrences(of: "\u{FB00}", with: "ff")   // ff ligature
            .replacingOccurrences(of: "\u{FB01}", with: "fi")   // fi ligature
            .replacingOccurrences(of: "\u{FB02}", with: "fl")   // fl ligature
        // NFKC for remaining normalization
        result = result.precomposedStringWithCompatibilityMapping
        return result
    }

    /// Normalize for search comparison: ligature expansion + NFKC + optional case folding.
    static func normalizeForSearch(
        _ text: String,
        caseSensitive: Bool
    ) -> String {
        var result = normalize(text)
        if !caseSensitive {
            result = result.lowercased()
        }
        return result
    }

    // MARK: - Search-recall extensions

    /// Typographic punctuation → ASCII equivalents. Every entry is a
    /// 1:1 Character substitution (single UTF-16 unit → single UTF-16
    /// unit), so applying the map preserves string length and the
    /// existing rect NSRange math (Risk 1: a wrong rect is a misplaced
    /// redaction).
    static let smartPunctuationMap: [Character: Character] = [
        "\u{201C}": "\"",  // LEFT DOUBLE QUOTATION MARK
        "\u{201D}": "\"",  // RIGHT DOUBLE QUOTATION MARK
        "\u{2018}": "'",   // LEFT SINGLE QUOTATION MARK
        "\u{2019}": "'",   // RIGHT SINGLE QUOTATION MARK
        "\u{2013}": "-",   // EN DASH
        "\u{2014}": "-",   // EM DASH
        "\u{2012}": "-",   // FIGURE DASH
        "\u{2010}": "-",   // HYPHEN (also NFKC's image of U+2011)
        "\u{2011}": "-",   // NON-BREAKING HYPHEN
    ]

    /// Fold smart quotes / dashes to their plain equivalents.
    /// Length-preserving by construction (1:1 Character map) — safe to
    /// apply on both sides of a match without an offset map.
    public static func normalizeSmartPunctuation(_ text: String) -> String {
        String(text.map { smartPunctuationMap[$0] ?? $0 })
    }

    /// Separator characters removed by digit-format-insensitive matching
    /// ("123456789" matches "123-45-6789"). NFKC has already mapped
    /// NBSP → space upstream, so a plain space entry covers it.
    /// "," is a member — the canonical thousands separator was
    /// the one grouping character missing from the set ("1234567"
    /// missed "1,234,567" with the toggle on). Decimal-comma risk is
    /// asymmetric by precedent: "." was always stripped.
    static let separatorCharacters: Set<Character> = ["-", " ", ".", "/", ","]

    /// A character that spaces a run: whitespace, or a C0 control (what
    /// PDFKit emits for a tab byte).
    static func isSpacingCharacter(_ character: Character) -> Bool {
        if character.isWhitespace { return true }
        return character.unicodeScalars.allSatisfy { (0x0000...0x001F).contains($0.value) }
    }

    /// The six break marks a run can hold, none of which a reader shows: the
    /// soft hyphen (U+00AD, a break opportunity inside a word), the zero-width
    /// space, non-joiner and joiner (U+200B, U+200C, U+200D), the word joiner
    /// (U+2060) and the zero-width no-break space (U+FEFF). Written here once;
    /// the run test below, the OCR check's separators
    /// (`VerificationEngine.fragmentSeparators`) and the character count's
    /// predicate (`SandwichMetrics.isOutsideCharacterCount`) read it.
    static let breakMarks: Set<Unicode.Scalar> = [
        "\u{00AD}", "\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}",
    ]

    /// A character a run is made of: a spacing character, or one made only
    /// of break marks (`breakMarks`).
    static func isRunCharacter(_ character: Character) -> Bool {
        if isSpacingCharacter(character) { return true }
        return character.unicodeScalars.allSatisfy { breakMarks.contains($0) }
    }

    /// The hard hyphens a layout engine may break a line after.
    static let hardHyphens: Set<Character> = ["-", "\u{2010}", "\u{2011}"]

    /// What one maximal run of run characters reads as: the one rule the
    /// query side (`foldWhitespaceRuns`) and the page side
    /// (`SearchCore.normalizedPage`) share. `previous` and `beforeThat` are
    /// the two Characters before the run, `next` the one after it.
    /// - A run holding a soft hyphen marks a break inside one word: nothing.
    /// - A run holding a line break right after a hard hyphen, with a letter
    ///   or digit before the hyphen and after the run ("Vance-" / "Oduya",
    ///   "18-" / "115"), is the layout engine's break at the hyphen: nothing,
    ///   so the hyphen stays and the two parts read as typed.
    /// - Any other run holding a spacing character: one space.
    /// - A run of zero-width characters alone (inside a word): nothing.
    static func foldedRun(
        _ run: Substring, previous: Character?, beforeThat: Character?, next: Character?
    ) -> String {
        if run.unicodeScalars.contains("\u{00AD}") { return "" }
        if isBreakAfterHardHyphen(run, previous: previous, beforeThat: beforeThat, next: next) {
            return ""
        }
        return run.contains(where: isSpacingCharacter) ? " " : ""
    }

    /// Whether a run is a layout engine's line break right after a hard
    /// hyphen: the run holds a line break, the Character before it is a hard
    /// hyphen, and a letter or digit stands before the hyphen and after the
    /// run ("Vance-" / "Oduya", "18-" / "115"). The one question `foldedRun`
    /// and the page preparation (`SearchCore.normalizedPage`) both ask.
    static func isBreakAfterHardHyphen(
        _ run: Substring, previous: Character?, beforeThat: Character?, next: Character?
    ) -> Bool {
        guard run.contains(where: \.isNewline),
              let previous, hardHyphens.contains(previous),
              let beforeThat, beforeThat.isLetter || beforeThat.isNumber,
              let next, next.isLetter || next.isNumber else { return false }
        return true
    }

    /// Fold every run of whitespace, zero-width and control characters by
    /// `foldedRun`: a line break, a tab, a no-break space, a justified gap or
    /// an invisible joiner between two words reads as the one space a user
    /// types; a break after a word's own hyphen and a soft hyphen read as
    /// nothing. Length-changing on a run: the page side folds under the
    /// raw-text map (`SearchCore.normalizedPage`), which keeps one map entry
    /// per folded Character; a page without a run is unchanged.
    static func foldWhitespaceRuns(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        var run: (start: String.Index, previous: Character?, beforeThat: Character?)? = nil
        var last: Character? = nil
        var lastButOne: Character? = nil
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if isRunCharacter(character) {
                if run == nil { run = (index, last, lastButOne) }
            } else {
                if let open = run {
                    result += foldedRun(text[open.start..<index], previous: open.previous, beforeThat: open.beforeThat, next: character)
                    run = nil
                }
                result.append(character)
            }
            lastButOne = last
            last = character
            index = text.index(after: index)
        }
        if let open = run {
            result += foldedRun(text[open.start...], previous: open.previous, beforeThat: open.beforeThat, next: nil)
        }
        return result
    }

    /// A space beside a separator inside a digit run, folded away: a space
    /// between a digit and a `-`, `.` or `/` that a digit follows, or between
    /// such a separator after a digit and the next digit. Text recognition
    /// on iOS 27 can read "1-800-555-0199" as "1-800- 555-0199". A run of
    /// spaces, or a space with no digit across the separator, stays.
    /// Length-changing, and this is its text only: a caller that places a
    /// box from offsets into the text reads the fold through
    /// `foldOCRSeparatorSpacesMapped` (the OCR literal path boxes a match
    /// by the words it covers).
    static func foldOCRSeparatorSpaces(_ text: String) -> String {
        foldOCRSeparatorSpacesMapped(text).text
    }

    /// The fold of `foldOCRSeparatorSpaces` with its route back:
    /// `offsetMap[i]` is the UTF-16 offset in `text` of the folded text's
    /// unit i, with one entry more for the end; nil when nothing folded.
    /// Each folded space is one ASCII unit between ASCII characters, so no
    /// surrogate pair is split.
    static func foldOCRSeparatorSpacesMapped(_ text: String) -> (text: String, offsetMap: [Int]?) {
        foldingSpaces(ocrSeparatorSpace, in: text)
    }

    /// The spaces text recognition puts beside a hyphen between two digits,
    /// folded away: the one space after it ("502- 19-7438"), or the one space
    /// on each side of it ("502 - 19-7438"). A space only before a hyphen
    /// stays, as that is how an amount below zero is printed ("100 -25"), and
    /// so do a run of spaces, a line feed and a space beside a letter. Mapped
    /// back as `foldOCRSeparatorSpacesMapped` is.
    static func foldOCRHyphenSpacesMapped(_ text: String) -> (text: String, offsetMap: [Int]?) {
        foldingSpaces(ocrHyphenSpace, in: text)
    }

    /// `text` without the single spaces `pattern` matches, with its route back.
    private static func foldingSpaces(_ pattern: NSRegularExpression, in text: String) -> (text: String, offsetMap: [Int]?) {
        let ns = text as NSString
        let folded = pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range)
        guard !folded.isEmpty else { return (text, nil) }
        let result = NSMutableString(capacity: ns.length)
        var map: [Int] = []
        map.reserveCapacity(ns.length + 1)
        var cursor = 0
        for range in folded + [NSRange(location: ns.length, length: 0)] {
            result.append(ns.substring(with: NSRange(location: cursor, length: range.location - cursor)))
            map.append(contentsOf: cursor..<range.location)
            cursor = NSMaxRange(range)
        }
        map.append(ns.length)
        return (result as String, map)
    }

    /// The range in the unfolded text of `range` in the folded one.
    static func unfoldedRange(_ range: NSRange, offsetMap: [Int]?) -> NSRange {
        guard let offsetMap, range.length > 0 else { return range }
        let start = offsetMap[range.location]
        return NSRange(location: start, length: offsetMap[NSMaxRange(range) - 1] + 1 - start)
    }

    /// The range in the folded text of `range` in the unfolded one, whose
    /// first unit was not folded away.
    static func foldedRange(_ range: NSRange, offsetMap: [Int]?) -> NSRange {
        guard let offsetMap else { return range }
        func firstAtOrAfter(_ offset: Int) -> Int {
            var low = 0, high = offsetMap.count - 1
            while low < high {
                let mid = (low + high) / 2
                if offsetMap[mid] < offset { low = mid + 1 } else { high = mid }
            }
            return low
        }
        let start = firstAtOrAfter(range.location)
        return NSRange(location: start, length: firstAtOrAfter(NSMaxRange(range)) - start)
    }

    // Constant pattern — try! safe (pinned in OCRSeparatorSpaceFoldTests).
    private static let ocrSeparatorSpace = try! NSRegularExpression(
        pattern: #"(?<=\d[-./]) (?=\d)|(?<=\d) (?=[-./]\d)"#)

    // Constant pattern — try! safe (pinned in OCRHyphenSpaceListingTests).
    private static let ocrHyphenSpace = try! NSRegularExpression(
        pattern: #"(?<=\d-) (?=\d)|(?<=\d) (?=- \d)|(?<=\d -) (?=\d)"#)

    /// Strip separator characters, returning the stripped string plus an
    /// explicit offset map: `offsetMap[i]` is the Character index in
    /// `text` of `normalized[i]`. Length-changing — callers MUST route
    /// match ranges through the map before computing rects (the
    /// offset-mapping strategy; leak-class if skipped).
    /// Where two letters would join into one Character with nothing between
    /// them ("\u{0928}\u{094D} \u{0930}", a word that ends in a virama and the
    /// next word's first letter), the gap stays, as one space: joined, the
    /// text would hold fewer Characters than the map, and every match after
    /// them would be boxed that many places too early.
    static func stripSeparators(_ text: String) -> (normalized: String, offsetMap: [Int]) {
        var result = ""
        var map: [Int] = []
        map.reserveCapacity(text.count)
        var last: Character?
        var gap: Int?
        for (originalIdx, char) in text.enumerated() {
            if separatorCharacters.contains(char) {
                gap = gap ?? originalIdx
                continue
            }
            if let gap, let last, !char.isASCII, (String(last) + String(char)).first != last {
                result.append(" ")
                map.append(gap)
            }
            result.append(char)
            map.append(originalIdx)
            last = char
            gap = nil
        }
        return (result, map)
    }

    /// Remove diacritics ("Muñoz" → "Munoz"), returning the folded string
    /// plus the same offset-map shape as `stripSeparators`. Works
    /// per-Character: each grapheme is NFD-decomposed, its nonspacing
    /// marks dropped, and the survivors NFC-recomposed so the folded
    /// piece cannot re-cluster with a neighbor on later traversal
    /// (grapheme-count stability is what keeps the map indexable).
    /// A Character consisting solely of marks is removed outright.
    public static func foldDiacritics(_ text: String) -> (normalized: String, offsetMap: [Int]) {
        var result = ""
        var map: [Int] = []
        map.reserveCapacity(text.count)
        for (originalIdx, char) in text.enumerated() {
            let kept = String(char).decomposedStringWithCanonicalMapping.unicodeScalars.filter {
                $0.properties.generalCategory != .nonspacingMark
            }
            guard !kept.isEmpty else { continue }
            let piece = String(String.UnicodeScalarView(kept)).precomposedStringWithCanonicalMapping
            for c in piece {
                result.append(c)
                map.append(originalIdx)
            }
        }
        // Defensive: if a script still re-clusters across appends, the
        // Character count and map desynchronize and every downstream rect
        // would be wrong. Fall back to identity — exact rects, folded
        // recall lost for this string only.
        guard result.count == map.count else {
            return (text, Array(0..<text.count))
        }
        return (result, map)
    }

    /// Compose offset maps from chained length-changing normalizations:
    /// `inner` maps newest → intermediate, `outer` maps intermediate →
    /// oldest. nil `outer` means `inner` already targets the oldest space.
    static func composeOffsetMaps(outer: [Int]?, inner: [Int]) -> [Int] {
        guard let outer else { return inner }
        return inner.map { outer[$0] }
    }

    /// Result of `applySearchExtensions`: the transformed page/query pair,
    /// the pre-fold/strip base text (the coordinate space rect NSRanges
    /// are expressed in), and the offset map back to that space (nil when
    /// every applied step was 1:1).
    struct SearchNormalization: Sendable {
        public let pageText: String
        public let query: String
        let baseText: String
        let offsetMap: [Int]?
    }

    /// Apply the recall extensions on top of an already
    /// NFKC-normalized page/query pair, honoring the SearchOptions
    /// flags. Order matters: smart punctuation first (1:1, folds dashes
    /// so the separator set sees plain "-"), then diacritic fold, then
    /// separator strip, with maps composed back to the input space.
    static func applySearchExtensions(
        pageText: String,
        query: String,
        options: SearchOptions
    ) -> SearchNormalization {
        var page = pageText
        var q = query
        if options.normalizeSmartPunctuation {
            page = normalizeSmartPunctuation(page)
            q = normalizeSmartPunctuation(q)
        }
        let base = page
        var map: [Int]? = nil
        if options.foldDiacritics {
            let folded = foldDiacritics(page)
            map = folded.offsetMap
            page = folded.normalized
            q = foldDiacritics(q).normalized
        }
        if options.stripDigitSeparators {
            let stripped = stripSeparators(page)
            map = composeOffsetMaps(outer: map, inner: stripped.offsetMap)
            page = stripped.normalized
            q = stripSeparators(q).normalized
        }
        return SearchNormalization(pageText: page, query: q, baseText: base, offsetMap: map)
    }
}
