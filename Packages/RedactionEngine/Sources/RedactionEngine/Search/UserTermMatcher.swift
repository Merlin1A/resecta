import Foundation

// Compiled representation of the user's custom keyword lists.
//
// Built once per scan kickoff from the `[UserTerm]` pair persisted in
// `SettingsState.customUserTerms`, then installed on `DocumentSearcher`
// via `setUserTerms(_:)` to drive two behaviors inside `.piiScan`:
//
// 1. Never-flag suppression — drop detector matches whose text equals a
//    literal never-flag term (Unicode-normalized, case-insensitive) or
//    is fully matched by a never-flag regex.
// 2. Always-flag emission — enumerate user-provided patterns in the
//    page text and emit synthetic `SearchResult`s alongside detector hits.
//
// Regex terms funnel through `DocumentSearcher.validateRegexPattern` so
// the existing 200-char + nested-quantifier ReDoS safeguards are the one
// source of truth. The per-page `ContinuousClock` bail-out from
// `searchRegex` is reused for always-flag enumeration.

/// A single user term ready for matching.
struct CompiledUserTerm: Sendable {
    /// Original user-authored pattern (for rationale reporting).
    let pattern: String
    /// Compiled regex, or nil for literal matching.
    let regex: NSRegularExpression?
    /// Pre-normalized literal text (nil when `regex` is set).
    /// Stored for fast reuse in the never-flag suppression path.
    let normalizedLiteral: String?

    /// The literal without its accents, as typed search compares it on a
    /// recognised page; nil for a regex.
    var literalWithoutAccents: String? {
        normalizedLiteral.map { TextNormalizer.foldDiacritics($0).normalized }
    }
}

/// Per-page result of `alwaysFlagHits`. Carries the match list plus the
/// user-authored patterns the page's wall-clock budget did not let it
/// check in full — a regex term that ran out its share, or a term the page
/// had no time left for — so the call site can route a non-error per-term-
/// per-page skip signal (a custom-terms timeout toast). Both lists follow
/// the custom terms' order.
struct AlwaysFlagPageResult {
    struct Hit: Equatable {
        let range: NSRange
        let pattern: String
        /// Found only with the accents off both sides, as a whole word, on a
        /// page read by recognition.
        var isWithoutAccents = false
    }

    let hits: [Hit]
    let timedOutPatterns: [String]
}

/// Ready-to-apply user-term matcher. Value type so copies across actor
/// boundaries are cheap; regex objects are thread-safe for read-only use.
public struct UserTermMatcher: Sendable {
    let alwaysFlag: [CompiledUserTerm]
    let neverFlag: [CompiledUserTerm]

    /// True when both lists are empty — the hot path can skip all work.
    public var isEmpty: Bool { alwaysFlag.isEmpty && neverFlag.isEmpty }

    /// Compile the two user-term lists. Invalid regex terms (pattern >
    /// 200 chars, nested quantifier, or uncompilable) are silently dropped
    /// — belt-and-suspenders given the UI validates on insertion; this
    /// also protects against blobs persisted before validator tightening.
    public static func compile(
        alwaysFlag: [UserTerm],
        neverFlag: [UserTerm]
    ) -> UserTermMatcher {
        UserTermMatcher(
            alwaysFlag: alwaysFlag.compactMap(compileOne),
            neverFlag: neverFlag.compactMap(compileOne)
        )
    }

    private static func compileOne(_ term: UserTerm) -> CompiledUserTerm? {
        guard !term.pattern.isEmpty else { return nil }
        if term.isRegex {
            guard let regex = DocumentSearcher.validateRegexPattern(term.pattern) else {
                return nil
            }
            return CompiledUserTerm(
                pattern: term.pattern,
                regex: regex,
                normalizedLiteral: nil
            )
        } else {
            return CompiledUserTerm(
                pattern: term.pattern,
                regex: nil,
                normalizedLiteral: TextNormalizer.normalizeForSearch(
                    term.pattern, caseSensitive: false
                )
            )
        }
    }

    /// Mirror of `shouldSuppress(_:)` against the always-flag list.
    /// Returns the user-authored pattern that matches `matchedText`, or nil.
    /// Used by `PIIDetector.reverseRationale` to report why a snippet would
    /// be promoted to a match regardless of detector outcome.
    ///
    /// `recognised`: the text was read by recognition, which can lose an
    /// accent, so a literal term is also compared without accents, exactly
    /// as `alwaysFlagHits` compares it there.
    func matchesAlwaysFlag(_ matchedText: String, recognised: Bool = false) -> String? {
        guard !alwaysFlag.isEmpty else { return nil }

        let normalized = TextNormalizer.normalizeForSearch(
            matchedText, caseSensitive: false
        )

        for term in alwaysFlag {
            if let literal = term.normalizedLiteral {
                if literal == normalized { return term.pattern }
            } else if let regex = term.regex {
                let ns = matchedText as NSString
                let fullRange = NSRange(location: 0, length: ns.length)
                if let match = regex.firstMatch(
                    in: matchedText, range: fullRange
                ), match.range == fullRange {
                    return term.pattern
                }
            }
        }
        guard recognised else { return nil }
        let plain = TextNormalizer.foldDiacritics(normalized).normalized
        return alwaysFlag.first { term in
            guard let literal = term.literalWithoutAccents, !literal.isEmpty else { return false }
            return literal == plain
                || matchedText.compare(term.pattern, options: Self.withoutAccents) == .orderedSame
        }?.pattern
    }

    /// Check `matchedText` against every never-flag term. Returns the
    /// user-authored pattern that suppressed the match, or nil to keep.
    ///
    /// Literal terms use normalized + case-folded equality (symmetric with
    /// `findTextMatches`). Regex terms must match the entire `matchedText`
    /// — anchoring semantics are explicit so users can write a partial
    /// pattern without suppressing a superset. No per-call timeout: the
    /// input is a single match's text (bounded by detector output, never
    /// page-size), so regex.numberOfMatches over it is O(ms) at worst.
    func shouldSuppress(_ matchedText: String) -> String? {
        guard !neverFlag.isEmpty else { return nil }

        let normalized = TextNormalizer.normalizeForSearch(
            matchedText, caseSensitive: false
        )

        for term in neverFlag {
            if let literal = term.normalizedLiteral {
                if literal == normalized { return term.pattern }
            } else if let regex = term.regex {
                let ns = matchedText as NSString
                let fullRange = NSRange(location: 0, length: ns.length)
                if let match = regex.firstMatch(
                    in: matchedText, range: fullRange
                ), match.range == fullRange {
                    return term.pattern
                }
            }
        }
        return nil
    }

    /// Enumerate all always-flag occurrences in `pageText`, yielding their
    /// NSRange and originating pattern. Regex enumeration honours the same
    /// 5-second per-page bail-out as `searchRegex`; literal enumeration
    /// steps with `NSString.range(of:options:range:)` so it's bounded by
    /// page length.
    ///
    /// Literal patterns match on the search-normalized text (ligature
    /// expansion + NFKC + case fold — the form `shouldSuppress` compares),
    /// and every hit range is mapped back to the raw `pageText` through a
    /// per-character map so the returned NSRange resolves PDFKit selection
    /// bounds on the page's own characters via
    /// `DocumentSearcher.boundingRect(for:page:)`. An all-ASCII page takes
    /// the plain case-insensitive search with the normalized literal (the
    /// two are equivalent there); a page whose per-character normalization
    /// cannot be mapped takes it with the term as typed.
    ///
    /// Literal terms run first (linear in the page); then each regex term
    /// gets its own share of what is left of the per-page budget — the page
    /// budget stays the cap — so one slow regex cannot use up the time of
    /// the terms after it. Returns `AlwaysFlagPageResult.timedOutPatterns`
    /// populated with the regex terms whose `enumerateMatches` bailed on
    /// their share and any term the page had no time left for.
    /// `[.reportProgress]` lets the engine fire the closure periodically,
    /// inside a single long match attempt too, so the `Task.isCancelled` +
    /// `ContinuousClock` checks below stop a backtracking match at its
    /// share; `DocumentSearcher.validateRegexPattern` remains the primary
    /// defense.
    ///
    /// `recognised`: the page was read by text recognition, which can lose an
    /// accent ("García" comes back as "Garcia"). There a literal term is also
    /// looked for with the accents off both sides, as typed search looks for
    /// its words, but only as a whole word: "Inés" is no part of "business".
    /// What that adds is marked (`isWithoutAccents`) and stands beside the
    /// hits above, which stay as they are: terms alike without their accents
    /// are asked once, and only where none of them was found as it is. A
    /// regex term keeps its accents.
    ///
    /// `timeoutOverride` mirrors `DocumentSearcher.regexTimeoutOverride`
    /// as a per-call test seam — production code passes nil (or omits the
    /// argument) and the static `DocumentSearcher.perPageRegexTimeout`
    /// applies. Per-instance avoids the cross-test race a global override
    /// would expose.
    func alwaysFlagHits(
        in pageText: String,
        recognised: Bool = false,
        timeoutOverride: Duration? = nil
    ) -> AlwaysFlagPageResult {
        guard !alwaysFlag.isEmpty else {
            return AlwaysFlagPageResult(hits: [], timedOutPatterns: [])
        }

        let ns = pageText as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        // A plain-ASCII page is its own search-normalized form: the plain
        // search below runs with the term's normalized literal there.
        let plainASCIIPage = pageText.utf8.count == pageText.unicodeScalars.count
        let startTime = ContinuousClock.now
        let timeout = timeoutOverride ?? DocumentSearcher.perPageRegexTimeout
        // Built once per page, on the first literal term that needs it.
        var normalizedPage: NormalizedSearchText? = nil
        // Per term, in the custom terms' order, whatever order they run in.
        var hitsByTerm = [[AlwaysFlagPageResult.Hit]](repeating: [], count: alwaysFlag.count)
        var timedOutByTerm = [Bool](repeating: false, count: alwaysFlag.count)
        let runOrder = alwaysFlag.indices.filter { alwaysFlag[$0].regex == nil }
            + alwaysFlag.indices.filter { alwaysFlag[$0].regex != nil }
        var regexTermsLeft = alwaysFlag.filter { $0.regex != nil }.count

        for index in runOrder {
            let term = alwaysFlag[index]
            if Task.isCancelled { break }
            let remaining = timeout - (ContinuousClock.now - startTime)
            if let regex = term.regex {
                // This term's share of what is left of the page budget.
                let share = remaining / max(regexTermsLeft, 1)
                regexTermsLeft -= 1
                guard remaining > .zero else {
                    timedOutByTerm[index] = true
                    continue
                }
                let termStart = ContinuousClock.now
                var thisTermTimedOut = false
                regex.enumerateMatches(
                    in: pageText,
                    options: [.reportProgress],
                    range: fullRange
                ) { match, _, stop in
                    if Task.isCancelled {
                        stop.pointee = true
                        return
                    }
                    if ContinuousClock.now - termStart > share {
                        thisTermTimedOut = true
                        stop.pointee = true
                        return
                    }
                    guard let match, match.range.location != NSNotFound else { return }
                    hitsByTerm[index].append(AlwaysFlagPageResult.Hit(range: match.range, pattern: term.pattern))
                }
                timedOutByTerm[index] = thisTermTimedOut
            } else if remaining <= .zero {
                timedOutByTerm[index] = true
            } else if let literal = term.normalizedLiteral,
                      let mapped = normalizedPage ?? Self.normalizedSearchText(pageText) {
                normalizedPage = mapped
                hitsByTerm[index].append(contentsOf: Self.literalHits(literal, in: mapped, pattern: term.pattern))
            } else {
                // The plain case-insensitive search. On a plain-ASCII page
                // the needle is the term's search-normalized literal, so a
                // ligature or a compatibility character in the term reads
                // as its plain spelling; on a page the per-character map
                // cannot describe, the needle is the term as typed.
                let needle = plainASCIIPage ? (term.normalizedLiteral ?? term.pattern) : term.pattern
                hitsByTerm[index] = Self.plainRanges(of: needle, in: ns, options: .caseInsensitive)
                    .map { AlwaysFlagPageResult.Hit(range: $0, pattern: term.pattern) }
            }
        }
        if recognised {
            addHitsWithoutAccents(in: pageText, plainASCII: plainASCIIPage, outOfTime: timedOutByTerm, to: &hitsByTerm)
        }
        let hits = hitsByTerm.flatMap { $0 }
        let timedOutPatterns = alwaysFlag.indices.filter { timedOutByTerm[$0] }.map { alwaysFlag[$0].pattern }
        return AlwaysFlagPageResult(hits: hits, timedOutPatterns: timedOutPatterns)
    }

    /// Every occurrence of `needle`, in document order, none over another.
    private static func plainRanges(of needle: String, in text: NSString, options: NSString.CompareOptions) -> [NSRange] {
        var ranges: [NSRange] = []
        var searchRange = NSRange(location: 0, length: text.length)
        while searchRange.length > 0 {
            let found = text.range(of: needle, options: options, range: searchRange)
            if found.location == NSNotFound { break }
            ranges.append(found)
            let advanceTo = found.location + max(1, found.length)
            if advanceTo >= text.length { break }
            searchRange = NSRange(location: advanceTo, length: text.length - advanceTo)
        }
        return ranges
    }

    // MARK: - Without accents, on a recognised page

    private static let withoutAccents: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    /// The literal terms once more with the accents off both sides. Terms
    /// that are then alike ("Peña", "Pena") are one question: a place where
    /// one of them was found as it is gives nothing more, any other gives one
    /// hit, to the first of them, where it stands as a word (`isWholeWord`,
    /// typed search's rule). With its accents a term is found inside a longer
    /// word too; without them it would be found in words that have nothing to
    /// do with it. In writing with no spaces between words, a word is what
    /// stands between spaces or signs.
    private func addHitsWithoutAccents(
        in pageText: String, plainASCII: Bool, outOfTime: [Bool], to hitsByTerm: inout [[AlwaysFlagPageResult.Hit]]
    ) {
        var alike: [String: [Int]] = [:]
        for index in alwaysFlag.indices where !outOfTime[index] {
            // A term of accents alone has no letter left to look for.
            guard let literal = alwaysFlag[index].literalWithoutAccents, !literal.isEmpty else { continue }
            alike[literal, default: []].append(index)
        }
        guard !alike.isEmpty else { return }
        let mapped = Self.normalizedSearchText(pageText, withoutAccents: true)
        for (literal, terms) in alike {
            if Task.isCancelled { return }
            let first = terms[0]
            let found: [NSRange]
            if let mapped {
                found = Self.literalHits(literal, in: mapped, pattern: "").map(\.range)
            } else {
                found = Self.plainRanges(
                    of: plainASCII ? literal : alwaysFlag[first].pattern, in: pageText as NSString,
                    options: plainASCII ? .caseInsensitive : Self.withoutAccents)
            }
            let asPrinted = terms.flatMap { hitsByTerm[$0] }.map(\.range)
            let added = found.filter { range in
                !asPrinted.contains { NSIntersectionRange($0, range).length > 0 } && Self.isWholeWord(range, in: pageText)
            }
            guard !added.isEmpty else { continue }
            hitsByTerm[first] = (hitsByTerm[first] + added.map {
                AlwaysFlagPageResult.Hit(range: $0, pattern: alwaysFlag[first].pattern, isWithoutAccents: true)
            }).sorted { $0.range.location < $1.range.location }
        }
    }

    private static func isWholeWord(_ range: NSRange, in text: String) -> Bool {
        Range(range, in: text).map { SearchCore.isWholeWord(text.rangeOfComposedCharacterSequences(for: $0), in: text) } ?? false
    }

    // MARK: - Literal matching on the search-normalized text

    /// The search-normalized form of a page with, per normalized Character,
    /// the UTF-16 span of the raw Character it came from.
    struct NormalizedSearchText {
        let text: String
        /// Raw UTF-16 offset where the source Character starts.
        let rawStart: [Int]
        /// Raw UTF-16 offset after the source Character.
        let rawEnd: [Int]
    }

    /// nil for an all-ASCII page (the plain case-insensitive search is
    /// exactly equivalent there) and when the per-character pass disagrees
    /// with the whole-string form — a script that re-clusters across
    /// characters — so the map would not describe the searched text.
    /// `withoutAccents` takes the accents off as well.
    static func normalizedSearchText(_ raw: String, withoutAccents: Bool = false) -> NormalizedSearchText? {
        guard raw.utf8.count != raw.unicodeScalars.count else { return nil }
        func form(_ text: String) -> String {
            let normalized = TextNormalizer.normalizeForSearch(text, caseSensitive: false)
            return withoutAccents ? TextNormalizer.foldDiacritics(normalized).normalized : normalized
        }
        var text = ""
        var starts: [Int] = []
        var ends: [Int] = []
        var offset = 0
        for character in raw {
            let unit = String(character)
            let length = unit.utf16.count
            for normalized in form(unit) {
                text.append(normalized)
                starts.append(offset)
                ends.append(offset + length)
            }
            offset += length
        }
        guard text.count == starts.count,
              text == form(raw) else {
            return nil
        }
        return NormalizedSearchText(text: text, rawStart: starts, rawEnd: ends)
    }

    /// Every occurrence of `literal` (already search-normalized) in the
    /// mapped text, as raw UTF-16 ranges, in document order.
    static func literalHits(
        _ literal: String, in mapped: NormalizedSearchText, pattern: String
    ) -> [AlwaysFlagPageResult.Hit] {
        var hits: [AlwaysFlagPageResult.Hit] = []
        let text = mapped.text
        var searchStart = text.startIndex
        var searchOffset = 0
        while searchStart < text.endIndex,
              let found = text.range(of: literal, range: searchStart..<text.endIndex) {
            let start = searchOffset + text.distance(from: searchStart, to: found.lowerBound)
            let length = text.distance(from: found.lowerBound, to: found.upperBound)
            guard length > 0, start + length - 1 < mapped.rawStart.count else { break }
            let rawStart = mapped.rawStart[start]
            let rawEnd = mapped.rawEnd[start + length - 1]
            hits.append(AlwaysFlagPageResult.Hit(range: NSRange(location: rawStart, length: rawEnd - rawStart), pattern: pattern))
            searchOffset = start + length
            searchStart = found.upperBound
        }
        return hits
    }
}
