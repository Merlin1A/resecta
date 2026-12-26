import Foundation
import RedactionEngine

extension SearchState {

    /// The query of the run in hand, as the engine took it, whatever the
    /// fields have come to hold since. Before any run it is the fields'.
    func runQuery() -> AppliedSearchQuery? {
        runInHandQuery ?? queryInFields(options: lastRunOptions ?? options)
    }

    /// The query the fields hold: the mode's text or terms, or the Scan's
    /// effective categories. Nil for an empty query or term set.
    func queryInFields(options: SearchOptions) -> AppliedSearchQuery? {
        let kind: AppliedSearchQuery.Kind
        switch searchModeType {
        case .text:
            guard !textSearchWords.isEmpty else { return nil }
            kind = .text(textSearchWords)
        case .regex:
            guard !queryText.isEmpty else { return nil }
            kind = .regex(queryText)
        case .multiTerm:
            guard !searchTerms.isEmpty else { return nil }
            kind = .multiTerm(searchTerms)
        case .piiScan:
            kind = .piiScan(categories: effectiveScanCategories)
        }
        return AppliedSearchQuery(kind: kind, options: options)
    }
}
