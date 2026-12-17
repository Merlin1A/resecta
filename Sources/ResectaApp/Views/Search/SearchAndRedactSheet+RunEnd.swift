import Foundation

// The state half of a search run's end, lifted from `finishSearchRun`
// (now in State/SearchRun.swift) so a hosted test runs the decision
// and the tail it gates; the run keeps the sink teardown and the
// VoiceOver completion line.

extension SearchAndRedactSheet {

    /// The state half of a run's end, once its stream is done. False when
    /// the run ends as a cancelled one (`SearchState.runEndsCancelled`: a
    /// cancelled task, or the current run stopped at the result limit),
    /// and nothing below runs. Else the last flush, the run-state flips
    /// and, for a Scan (`isScan`), the completed-Scan mark
    /// (`SearchState.markScanCompleted`); true, and the caller tears the
    /// sinks down and posts the VoiceOver completion line. `internal` so a
    /// hosted test runs it.
    @MainActor
    static func endRunState(
        run: Int, taskCancelled: Bool, isScan: Bool, searchState: SearchState
    ) -> Bool {
        guard !searchState.runEndsCancelled(run: run, taskCancelled: taskCancelled) else { return false }
        searchState.closeAccount(.completed, run: run)
        searchState.flushPendingResults()
        // A completed (non-cancelled) run flips the
        // empty-state discriminator from "not run yet" to a
        // genuine result verdict.
        searchState.hasCompletedRunSinceClear = true
        searchState.isSearching = false

        if isScan {
            searchState.markScanCompleted()
        }
        return true
    }
}
