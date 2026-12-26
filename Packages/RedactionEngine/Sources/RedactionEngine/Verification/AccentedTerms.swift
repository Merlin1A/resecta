import Foundation

// Text Recognition of Each Page reads fast. The fast reading returns no
// accents: it looks for "José" and sees "Jose". And it can lose a whole line
// of print that stands close under or over a black box. The run reads every
// exported page once more, accurately, for the Detection Sweep. So every
// redacted term that this second reading can return (`ReadableLetters`) is
// asked of it as well, and the answer is Text Recognition's: found, its row
// says that a redacted term is still readable; not found, nothing changes.
// No page is read a third time.

/// The redacted terms the accurate reading is asked for beside the fast one,
/// as requests that ride on the shared output pass. No check folds them: they
/// stand behind the run's own requests, and only `answer` reads them.
struct AccentedTerms: Sendable {

    let terms: [SensitiveTerm]

    /// One Latin letter alone ("à", "É.") is no term to ask for: without its
    /// accent it stands on nearly every page. A term the fast reading returns
    /// too is asked for from the length at which that reading looks for it.
    init(among sensitiveTerms: [SensitiveTerm]) {
        terms = sensitiveTerms.filter {
            !ReadableLetters.isOneLatinLetter($0.text)
                && !ReadableLetters.holdsUnreadableLetter(in: $0.text, by: .accurate)
                && (AhoCorasick.isSearchableTerm($0.text)
                    || ReadableLetters.holdsUnreadableLetter(in: $0.text, by: .fast))
        }
    }

    /// At most two: the terms that match only as whole words, and the rest.
    var requests: [SearchRecheckRequest] {
        [true, false].compactMap { wholeWord in
            let texts = terms.filter { $0.requiresTokenBoundary == wholeWord }.map(\.text)
            guard !texts.isEmpty else { return nil }
            return SearchRecheckRequest(
                record: AppliedSearchRecord(
                    query: AppliedSearchQuery(kind: .multiTerm(texts), options: SearchOptions(wholeWord: wholeWord)),
                    foundCount: 0),
                appliedCount: 0, appliedPages: [])
        }
    }

    /// `words` without those a request here looks for. A word no term holds
    /// (one too short to be a term, alone on its line) stays.
    func leftOut(of words: WordsNotLookedFor) -> WordsNotLookedFor {
        words.withoutCovered { word in terms.contains { $0.text.contains(word) } }
    }

    // MARK: - The answer

    struct Answer: Sendable, Equatable {
        /// The pages, 0-based, where a term is still readable, and the terms.
        var pages: [Int] = []
        var texts: [String] = []
        /// A page the pass read gave no answer for one of the requests.
        var unanswered = false
    }

    /// Reads the pass's counts for the requests at `indices`. A page the pass
    /// could not read is named by the check that folds the pass, and is not
    /// counted here.
    static func answer(from observations: [RecheckObservation], at indices: Range<Int>) -> Answer {
        var answer = Answer()
        for observation in observations.sorted(by: { $0.pageIndex < $1.pageIndex }) {
            let counts = indices.map { observation.counts[$0] }
            let found = counts.compactMap { $0 }.filter { $0.remaining > 0 }
            if !found.isEmpty { answer.pages.append(observation.pageIndex) }
            for text in found.flatMap({ $0.perTerm.filter { $0.value > 0 }.keys.sorted() }) where !answer.texts.contains(text) {
                answer.texts.append(text)
            }
            let wasRead = observation.route == .textLayer || observation.route == .ocr
            if wasRead, counts.contains(where: { $0 == nil || $0?.rejected == true || $0?.timedOut == true }) {
                answer.unanswered = true
            }
        }
        return answer
    }

    /// The terms still readable on each page (0-based) that has one, from the
    /// same counts as the answer.
    static func wholeTerms(in observations: [RecheckObservation], at indices: Range<Int>) -> [Int: [String]] {
        var byPage: [Int: [String]] = [:]
        for observation in observations {
            let texts = indices.compactMap { observation.counts[$0] }
                .flatMap { $0.perTerm.filter { $0.value > 0 }.keys.sorted() }
            if !texts.isEmpty { byPage[observation.pageIndex, default: []] += texts }
        }
        return byPage
    }

    /// Text Recognition's result with the answer in it, in that check's own
    /// order: a failure stays the failure, a whole term readable elsewhere
    /// leads a part of one beside a box, which stays beside it, and what the
    /// check could not do stays beside the issue. `before` unchanged when
    /// nothing was found and every page read gave its answer. `wholeTerms`
    /// are the answer's terms by page: a part whose letters are one of them
    /// on its page is that term, named already.
    static func result(_ before: LayerResult, adding answer: Answer, wholeTerms: [Int: [String]] = [:]) -> LayerResult {
        guard !answer.pages.isEmpty || answer.unanswered else { return before }
        var parts: [String] = []
        var partPages: [Int] = []
        if before.couldNotVerify, case .warn(let said) = before.status {
            parts = [said]
            partPages = before.pageReferences ?? []
        } else if let part = before.couldNotVerifyPart {
            parts = [part]
            partPages = before.couldNotVerifyPartPages ?? []
        }
        if answer.unanswered, !parts.contains(where: WordsNotLookedForCopy.saysCovered) {
            parts.append(WordsNotLookedForCopy.covered)
        }
        let conditions = parts.enumerated().map { UnverifiedCondition(sentence: $1, pages: $0 == 0 ? partPages : []) }

        let issue: (status: VerificationStatus, pages: [Int]?)
        var texts = before.reviewTermTexts
        var isFragment = before.reviewIsFragment
        var fragments = before.fragments
        switch before.status {
        case .skipped, .notApplicable:
            return before
        case .fail:
            issue = (before.status, before.pageReferences)
        case .attention where answer.pages.isEmpty:
            issue = (before.status, before.pageReferences)
        case .pass, .info, .warn, .attention:
            guard !answer.pages.isEmpty else {
                // No issue: what could not be done, then the warning it had.
                var warnings: [CheckWarning] = []
                if case .warn(let said) = before.status, !before.couldNotVerify {
                    warnings = [CheckWarning(sentence: said, pages: before.pageReferences)]
                }
                guard let row = CheckRowComposition.compose(issue: nil, conditions: conditions, warnings: warnings) else { return before }
                return before.with(row: row, reviewTermTexts: nil, isFragment: false, fragments: [])
            }
            // A whole term this check read itself joins the ones found here.
            let own = before.status.isAttention && !before.reviewIsFragment
            let pages = Set(answer.pages + (own ? before.pageReferences ?? [] : [])).sorted()
            let earlier = own ? before.reviewTermTexts ?? [] : []
            texts = earlier + answer.texts.filter { !earlier.contains($0) }
            isFragment = false
            fragments = VerificationEngine.fragments(fragments, withoutWholeTerms: wholeTerms)
            issue = (.attention(VerificationEngine.termReadableOutsideSentence(onPages: pages.map { $0 + 1 })), pages)
        }
        guard let row = CheckRowComposition.compose(issue: issue, conditions: conditions, warnings: []) else { return before }
        return before.with(row: row, reviewTermTexts: texts, isFragment: isFragment, fragments: fragments)
    }
}

private extension LayerResult {
    /// The same check's result with another row: its sentence is the row's
    /// own message, as the checks' generic lines are.
    func with(row: CheckRow, reviewTermTexts: [String]?, isFragment: Bool, fragments: [TermFragment]) -> LayerResult {
        let message = switch row.status {
        case .warn(let m), .fail(let m), .info(let m), .attention(let m), .notApplicable(let m): m
        case .pass, .skipped: shortDescription
        }
        return LayerResult(
            name: name, symbolName: symbolName, status: row.status,
            shortDescription: message, detailDescription: "",
            pageReferences: row.pages, durationSeconds: durationSeconds,
            reviewTermTexts: reviewTermTexts, layer: layer, queryLines: queryLines,
            couldNotVerify: row.couldNotVerify, reviewIsFragment: isFragment,
            couldNotVerifyPart: row.partSentence, couldNotVerifyPartPages: row.partPages, stopped: stopped,
            possibleItemPages: possibleItemPages, fragments: fragments)
    }
}
