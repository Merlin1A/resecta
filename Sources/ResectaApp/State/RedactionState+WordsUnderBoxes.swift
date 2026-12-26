import Foundation
import RedactionEngine

// Words that lie under a box and are on no record of it. Apply makes no
// second box for a result that a box already covers, whichever made it, a
// search, a Scan or a finger; and Scan lists one match of several that share
// characters. The print is covered in both cases. The words are kept here
// with the box, so that the checks after the export look for them too
// (`PipelineCoordinator.sensitiveTerms(fromAppliedRegions:metadata:audit:underBoxes:)`).
//
// They are kept apart from the box's record because a drawn box has none,
// and one would make it count as a search's box. They follow the box by its
// id: with the box deleted they are looked for no more, and with its delete
// undone they are again. They hold the document's own text: emptied with
// `appliedMatchAudit`, never logged and never saved.

/// The words of one result under a box that was not placed for it.
nonisolated struct WordsUnderBox: Sendable, Equatable {
    /// The Apply that put them there. Two Applies can skip the same result:
    /// each puts its own, and the Undo of one leaves the other's.
    let apply: UUID
    let resultID: UUID
    let text: String
    /// The kind Scan gave the words; nil for a typed search's.
    let category: PIICategory?
    /// The search that listed the result; nil for a match a listed one took
    /// in, whose own words are all there is to look for.
    var query: AppliedSearchQuery.Kind?
    /// The term of a search for several that the result was listed for.
    var term: String?

    /// The words a skipped result leaves with each box that covers it: its
    /// own, and those of the matches it took in.
    static func of(skipped result: SearchResult, by apply: UUID, query: AppliedSearchQuery.Kind?) -> [WordsUnderBox] {
        [WordsUnderBox(apply: apply, resultID: result.id, text: result.matchedText, category: result.piiCategory,
                       query: query, term: result.term)] + of(takenInBy: result, by: apply)
    }

    /// The words of the matches a result took in, for the box placed for it.
    static func of(takenInBy result: SearchResult, by apply: UUID) -> [WordsUnderBox] {
        result.takenIn.map { WordsUnderBox(apply: apply, resultID: result.id, text: $0.text, category: $0.category) }
    }
}

/// A region as the skip reads it, with its id: its painted box, and what a
/// box placed for a result listed beside the rest may cover (`BesideBox`).
nonisolated struct CoveringBox: Sendable {
    let id: UUID
    let paint: CGRect
    var beside: BesideBox?

    /// Whether this box holds the whole of `result`'s listed box and may
    /// cover it, the rule of `regionsThatMayCover(_:onPage:)`.
    func holds(_ result: SearchResult) -> Bool {
        (beside?.mayCover(result) ?? true) && resultIsCovered(result.normalizedRect, by: [paint])
    }
}

/// The regions of each page as the skip reads them, taken on MainActor
/// beside `coveringRectsByPage(_:audit:)`.
nonisolated func coveringBoxesByPage(_ regions: [Int: [RedactionRegion]], audit: [UUID: MatchAuditSnapshot]) -> [Int: [CoveringBox]] {
    regions.mapValues { pageRegions in
        pageRegions.map { region in
            let beside = audit[region.id].flatMap { record in
                record.addedBeside ? BesideBox(paint: region.normalizedRect, strip: region.textLayerRect,
                                               words: record.matchedText, listedRect: record.listedRect) : nil
            }
            return CoveringBox(id: region.id, paint: region.normalizedRect, beside: beside)
        }
    }
}

extension RedactionState {

    func putWords(_ words: [UUID: [WordsUnderBox]]) {
        wordsUnderBoxes.merge(words) { $0 + $1 }
    }

    /// Takes off exactly what one Apply put, under whichever boxes.
    func takeWords(ofApply apply: UUID) {
        wordsUnderBoxes = wordsUnderBoxes.compactMapValues { entries in
            let kept = entries.filter { $0.apply != apply }
            return kept.isEmpty ? nil : kept
        }
    }

    /// The words and searches a run started now would ask.
    private var askedNow: (terms: [SensitiveTerm], queries: Set<AppliedSearchQuery>) {
        (PipelineCoordinator.sensitiveTerms(fromAppliedRegions: regions, metadata: regionMetadata, audit: appliedMatchAudit,
                                            underBoxes: wordsUnderBoxes),
         Set(PipelineCoordinator.appliedSearches(fromRegions: regions, audit: appliedMatchAudit, covered: coveredSearchRecords)
             .map(\.record.query)))
    }

    /// An Apply whose every result a box already covers: no box, and so no
    /// Undo step. Its words are put under the covering boxes and its search
    /// is noted. A finished file whose checks looked for neither is then out
    /// of date and dropped, with the inputs its run kept, which a later
    /// Verify would ask again. One that already looked for all of it stays.
    func commitCoveredApply(_ words: [UUID: [WordsUnderBox]], record: AppliedSearchRecord?, selected: [SearchResult],
                            covered: Set<UUID>, at appliedAt: Date) {
        var asked = askedNow
        if let lastRunInputs {
            asked.terms += lastRunInputs.sensitiveTerms.terms
            asked.queries.formUnion(lastRunInputs.appliedSearches.map(\.record.query))
        }
        putWords(words)
        noteCoveredSearch(record, selected: selected, covered: covered, at: appliedAt)
        let now = askedNow
        let isAsked = Dictionary(asked.terms.map { ($0.text, $0.requiresTokenBoundary) }, uniquingKeysWith: { $0 && $1 })
        let addsWords = now.terms.contains { term in
            // Asked as a whole word only is not asked for inside another.
            isAsked[term.text].map { $0 && !term.requiresTokenBoundary } ?? true
        }
        guard addsWords || !now.queries.isSubset(of: asked.queries) else { return }
        regionsModifiedSinceVerification = true
        clearOutput()
    }
}
