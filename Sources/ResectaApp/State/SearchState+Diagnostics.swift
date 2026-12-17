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
}
