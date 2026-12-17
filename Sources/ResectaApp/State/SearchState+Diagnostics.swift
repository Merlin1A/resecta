import Foundation
import RedactionEngine

extension SearchState {
    // MARK: - Diagnostics

    /// Setter used by the scan orchestration in `SearchAndRedactSheet`.
    func setDoctypeExplanation(_ explanation: DoctypeExplanation?) {
        lastDoctypeExplanation = explanation
    }

    /// Value snapshot of the session's deselection facts,
    /// captured by `PipelineCoordinator.runFullPipeline` at run entry and
    /// surfaced on the verification-results screen. Gated on a completed
    /// Scan (`scanCompletedSinceClear`) in `.piiScan` mode, and derived
    /// from the live `isSelected` state: the results left un-checked that
    /// have a box. Nil for plain-text sessions or before a scan
    /// lands — the results screen renders nothing then.
    func deselectionSnapshotForRun() -> RedactionState.DeselectionSnapshot? {
        guard searchModeType == .piiScan, scanCompletedSinceClear else {
            return nil
        }
        return RedactionState.DeselectionSnapshot(
            items: results.filter { !$0.isSelected && $0.hasBox }, totalCount: totalCount)
    }


    /// Route the engine's regex-rejection sink into the callout. The
    /// searcher fires it once, with the gate's reason, when a regex search
    /// starts on a pattern the safety gate refuses — the stream then
    /// finishes empty instead of silently reading as "0 results". The
    /// trigger pre-validates and normally sets `regexError` first; a
    /// message already standing wins, so the sink never overwrites it.
    func recordRegexRejection(_ reason: String) {
        guard regexError == nil else { return }
        regexError = reason
    }

    // MARK: - Intra-Session Diff

    /// Deterministic, geometry+category-only fingerprint
    /// of a single `SearchResult`. The output string is
    /// `"<pageIndex>|<x>,<y>,<w>,<h>|<categoryRawValue ?? '''>"` where
    /// the rect components are formatted to 3 decimal places. NEVER
    /// includes `matchedText`, `contextSnippet`, `term`, `rationale`,
    /// or any other document-derived value — pinned by
    /// `fingerprintNoMatchedText` load-bearing test.
    /// `static` so the helper can be invoked from `for`-loop bodies
    /// without capturing `self`.
    static func fingerprint(for r: SearchResult) -> String {
        let rounded = String(
            format: "%.3f,%.3f,%.3f,%.3f",
            r.normalizedRect.origin.x,
            r.normalizedRect.origin.y,
            r.normalizedRect.size.width,
            r.normalizedRect.size.height
        )
        return "\(r.pageIndex)|\(rounded)|\(r.piiCategory?.rawValue ?? "")"
    }

    /// Compute the intra-session diff between the most recent
    /// captured snapshot and the current `results`. Returns nil when
    /// no prior snapshot exists (first scan of session, or after
    /// `clear()` wiped the snapshot). The 3-tuple shape mirrors
    /// the `(added, removed, unchanged)` contract.
    /// O(n) over `results` + O(|prior|) for set arithmetic.
    func diffSinceLastScan() -> (added: Int, removed: Int, unchanged: Int)? {
        guard let prior = priorScanFingerprints else { return nil }
        var current: Set<String> = []
        current.reserveCapacity(results.count)
        for r in results {
            current.insert(Self.fingerprint(for: r))
        }
        let added = current.subtracting(prior).count
        let removed = prior.subtracting(current).count
        let unchanged = prior.intersection(current).count
        return (added: added, removed: removed, unchanged: unchanged)
    }
}
