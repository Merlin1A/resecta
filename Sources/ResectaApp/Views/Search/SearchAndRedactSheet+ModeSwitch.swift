import SwiftUI
import RedactionEngine

// Mode-switch discard helpers
// (DiscardUndo routing). Extracted into a
// sibling file so the toast composition + gating logic is testable
// without driving a SwiftUI host.
//
// The original shape warned BEFORE the clear
// ("Switching mode will clear N unapplied matches.") and offered no
// recovery; it also missed that an all-applied result list cleared
// with no toast at all (the warning gated on `unappliedCount > 0`).
// Mode-switch clears route through a non-modal undo pattern
// (originally shared with the old two-tap Done discard flow, which the
// one-tap Dismiss has since replaced): snapshot the session before the
// clear, clear, then enqueue a toast whose Undo action restores the
// prior mode and its results. The toast fires for ANY user-initiated
// clear that dropped at least one result — applied-only lists included —
// so no path clears silently. Programmatic transitions (saved-search
// recall) still skip both the clear and the toast by design.

extension SearchAndRedactSheet {

    /// Number of search results that are neither applied as
    /// `RedactionRegion`s nor already covered by one (the overlap guard's
    /// set) — the matches a clear actually loses. Pure-data; it reads only
    /// `results`, `appliedResultIDs` and `coveredResultIDs`. Negative
    /// differences clamp to zero in case the id sets ever outpace results
    /// (e.g. between region-version `.onChange` resets).
    @MainActor
    static func unappliedMatchCount(in searchState: SearchState) -> Int {
        max(0, searchState.unappliedOccurrenceCount)
    }

    /// The slice of session state a mode-switch clear destroys
    /// and the undo action restores. Value-type snapshot — lives in the
    /// toast's action closure and expires with the toast, mirroring the
    /// `+DiscardUndo` snapshot-lifetime contract (no long-lived field on
    /// `SearchState`).
    struct ModeSwitchSnapshot {
        let mode: SearchModeType
        let results: [SearchResult]
        let appliedResultIDs: Set<UUID>
        let piiCategoryFilter: Set<PIICategory>?
        let sortOrder: ResultSortOrder
        let appliedFilter: AppliedFilter
        /// The result set's Apply reminder had been drawn: the restored set
        /// is the same set and earns no second one.
        var reminderShown = false
        /// What the results came from: an Apply after the Undo records it
        /// (`SearchState.runInHandQuery`), and a Scan's configuration.
        var query: AppliedSearchQuery?
        var scanConfiguration: ScanRunConfiguration?
        /// Their Scan had ended: the run is told again which results were
        /// left unticked (`SearchState.deselectionSnapshotForRun`).
        var scanCompleted = false
    }

    /// Capture the pre-clear session slice. Must run BEFORE
    /// `clearResults()` for correct reset-after-check ordering —
    /// `previousMode` comes from the `.onChange(oldValue:)` parameter
    /// since `searchState.searchModeType` already holds the new mode
    /// when the handler fires.
    @MainActor
    static func modeSwitchSnapshot(
        of searchState: SearchState,
        previousMode: SearchModeType
    ) -> ModeSwitchSnapshot {
        ModeSwitchSnapshot(
            mode: previousMode,
            results: searchState.results,
            appliedResultIDs: searchState.appliedResultIDs,
            piiCategoryFilter: searchState.piiCategoryFilter,
            sortOrder: searchState.sortOrder,
            appliedFilter: searchState.appliedFilter,
            reminderShown: searchState.reminderShownForResultSet,
            query: searchState.runInHandQuery,
            scanConfiguration: searchState.lastRunScanConfiguration,
            scanCompleted: searchState.scanCompletedSinceClear
        )
    }

    /// What a mode change does, as a value: the steps the hub's single
    /// `.onChange(of: searchModeType)` handler applies, in this order.
    /// One table for every transition (`modeSwitchPlan(from:to:programmatic:)`,
    /// pinned by `ModeSwitchPlanTests`); the handler count and order in
    /// the hub never change (sibling `.onChange` ordering is
    /// undocumented) — only that handler's body reads from here.
    struct ModeSwitchPlan: Equatable {
        enum Step: Equatable {
            /// Belt: no user-initiated mode/interface change may leave
            /// an in-flight scan running — an orphaned task would keep
            /// appending into the new mode's list and its completion
            /// tail would record a false run outcome. The pickers gate
            /// on `isSearching`, so this is defense-in-depth for any
            /// future un-gated write. (Programmatic recall skips this:
            /// its own `triggerSearch()` cancels-and-awaits the prior task.)
            case cancelSearchWithoutAwait
            /// `clearResults()` — which already drops `appliedResultIDs`.
            case clearResults
            /// The category filter and the sort order back to their defaults.
            case resetFilters
            /// The post-clear undo toast (replaces the former pre-clear
            /// warning; fires whenever the clear dropped results —
            /// including the all-applied case that used to clear
            /// silently, pack 01 carve-out B).
            case enqueueUndoToast
            /// AFTER the gated steps, so the next programmatic
            /// transition starts from `false` and a fresh user
            /// transition still defaults to `false`.
            case resetProgrammaticFlag
            /// Drop the previous mode's preview counters on EVERY
            /// transition: the "Matches this page … Total …" row
            /// otherwise sits beside the new mode's empty state right
            /// after a switch.
            case clearLivePreview
            /// Programmatic transitions (saved-search recall) keep the
            /// pre-existing schedule so recall still previews
            /// immediately. A user transition does not reschedule — the
            /// persisted query would repopulate the row before the user
            /// has interacted with the new mode; the `queryText`
            /// `.onChange` re-schedules on the first edit.
            case scheduleLivePreview
        }

        /// The mode the undo snapshot records (the `.onChange` old value).
        let previousMode: SearchModeType
        let steps: [Step]
    }

    /// The one mode-switch table. User-initiated transitions clear (and
    /// toast); programmatic ones (saved-search recall, the undo restore)
    /// preserve applied markers + filter chips and only reset the flag,
    /// drop the preview and — off the Scan interface — reschedule it.
    /// Today every transition is user-initiated, so the clearing branch
    /// is always taken.
    static func modeSwitchPlan(
        from previousMode: SearchModeType,
        to newMode: SearchModeType,
        programmatic: Bool
    ) -> ModeSwitchPlan {
        var steps: [ModeSwitchPlan.Step] = []
        if !programmatic {
            steps += [.cancelSearchWithoutAwait, .clearResults, .resetFilters, .enqueueUndoToast]
        }
        steps += [.resetProgrammaticFlag, .clearLivePreview]
        if newMode != .piiScan && programmatic {
            steps.append(.scheduleLivePreview)
        }
        return ModeSwitchPlan(previousMode: previousMode, steps: steps)
    }

    /// Apply a plan's steps in order. Every input is explicit: the session
    /// the steps clear, the toast queue, redaction state and document
    /// state the undo toast needs (its Undo restores only while the
    /// document is being edited), the snapshot and unapplied count the hub
    /// read before the clear, and the sheet's live-preview scheduler.
    @MainActor
    static func applyModeSwitchSteps(
        _ plan: ModeSwitchPlan,
        to searchState: SearchState,
        toastManager: ToastQueueManager,
        redactionState: RedactionState,
        documentState: DocumentState,
        snapshot: ModeSwitchSnapshot,
        isProgrammatic: Bool,
        unappliedCount: Int,
        scheduleLivePreview: () -> Void
    ) {
        for step in plan.steps {
            switch step {
            case .cancelSearchWithoutAwait:
                searchState.cancelSearchWithoutAwait()
            case .clearResults:
                searchState.clearResults()
            case .resetFilters:
                searchState.piiCategoryFilter = nil
                searchState.sortOrder = .discoveryOrder
            case .enqueueUndoToast:
                enqueueModeSwitchUndoToast(
                    on: toastManager,
                    redactionState: redactionState,
                    documentState: documentState,
                    snapshot: snapshot,
                    isProgrammatic: isProgrammatic,
                    unappliedCount: unappliedCount
                )
            case .resetProgrammaticFlag:
                searchState.isProgrammaticModeChange = false
            case .clearLivePreview:
                searchState.clearLivePreview()
            case .scheduleLivePreview:
                scheduleLivePreview()
            }
        }
    }

    /// Enqueue the post-clear undo toast when the gate admits it
    /// (user-initiated transition AND the clear dropped at least one
    /// result). The message names the unapplied count when unapplied
    /// matches were lost; an all-applied clear (the former silent
    /// carve-out) says so instead of staying quiet. The two sentences and
    /// their tone are the message table's (`MessageCatalog`).
    ///
    /// The Undo handler restores the previous mode FIRST — flagging the
    /// transition programmatic so the `.onChange` handler in the hub
    /// view preserves rather than re-clears — then re-applies the
    /// snapshotted results, applied markers, filter, and sort order.
    /// The restore TARGET resolves at tap time, not enqueue
    /// time: the toast deliberately outlives the sheet, and every sheet
    /// open mints a fresh `SearchState`, so the former
    /// `[weak searchState]` capture died with its session and the
    /// surviving Undo button silently no-oped over a fresh sheet.
    /// The completed-Scan mark is NOT restored — it belongs to a completed
    /// scan, not to the visible list.
    ///
    /// The handler holds the document state weakly, as it does the
    /// redaction state, and restores only while the document is being
    /// edited (`modeSwitchRestoreTarget(in:documentState:)`): tapped in
    /// any other phase, the Undo does nothing and opens nothing.
    @MainActor
    static func enqueueModeSwitchUndoToast(
        on toastManager: ToastQueueManager,
        redactionState: RedactionState,
        documentState: DocumentState,
        snapshot: ModeSwitchSnapshot,
        isProgrammatic: Bool,
        unappliedCount: Int
    ) {
        guard !isProgrammatic, !snapshot.results.isEmpty else { return }
        let id: MessageID = unappliedCount > 0
            ? .modeSwitchCleared(unappliedCount: unappliedCount)
            : .modeSwitchClearedAllApplied(count: snapshot.results.count)
        toastManager.post(
            id,
            action: { [weak redactionState, weak documentState] in
                // Deferral pattern: the restore flips
                // searchModeType and repopulates results — a larger
                // @Observable mutation than the sibling selection
                // restore — so defer it one runloop turn past the
                // toast's own synchronous dismiss transaction.
                Task { @MainActor [weak redactionState, weak documentState] in
                    guard let redactionState, let documentState,
                          let target = Self.modeSwitchRestoreTarget(
                              in: redactionState, documentState: documentState)
                    else { return }
                    Self.restoreModeSwitchSnapshot(snapshot, in: target)
                }
            },
            // The Undo means what it offered only while the document is
            // being edited: a tap in any other phase runs nothing, and the
            // queue ends the message when the editor tells it the phase has
            // left editing.
            stillValid: { [weak documentState] in documentState?.phaseKind == .editing }
        )
    }

    /// Restore-target resolution at Undo-tap time: the LIVE session — whichever
    /// sheet is up when the user taps — is the target; with no sheet up
    /// the restore mints one and presents it (assigning
    /// `activeSearch` is the presentation trigger), because an Undo
    /// designed to outlive the sheet must be able to bring the session
    /// back. Only while the document's phase is editing: in any other
    /// phase (a run, the results screen, an import, a failure) there is
    /// no target, no session is minted, and nothing is presented.
    /// `canMutateRegions` is not the test, because it is also true on the
    /// results screen. Pinned by `ModeSwitchToastTests`.
    @MainActor
    static func modeSwitchRestoreTarget(
        in redactionState: RedactionState,
        documentState: DocumentState
    ) -> SearchState? {
        guard documentState.phaseKind == .editing else { return nil }
        if let live = redactionState.activeSearch { return live }
        let fresh = SearchState()
        redactionState.activeSearch = fresh
        return fresh
    }

    /// Undo action body: put the session back the way the mode switch
    /// found it. Pinned by `ModeSwitchToastTests`.
    @MainActor
    static func restoreModeSwitchSnapshot(
        _ snapshot: ModeSwitchSnapshot,
        in searchState: SearchState
    ) {
        // Route the mode change through the existing programmatic hook
        // (the reserved flag) so the hub's `.onChange` handler treats
        // the restore like a saved-search recall — no re-clear, no toast.
        // Armed ONLY when the mode actually changes (mirrors
        // `SavedSearchListSheet.apply`): the `.onChange` consumer never
        // fires otherwise, and a stale `true` would mis-classify the
        // next USER transition as programmatic — reachable since
        // the minted-target path can start at the snapshot mode.
        searchState.isProgrammaticModeChange = searchState.searchModeType != snapshot.mode
        searchState.searchModeType = snapshot.mode
        searchState.results = snapshot.results
        searchState.runInHandQuery = snapshot.query
        searchState.lastRunScanConfiguration = snapshot.scanConfiguration
        searchState.restoreScanCompleted(snapshot.scanCompleted)
        searchState.appliedResultIDs = snapshot.appliedResultIDs
        searchState.piiCategoryFilter = snapshot.piiCategoryFilter
        searchState.sortOrder = snapshot.sortOrder
        // `clearResults()` reset this to `.all`; the restore puts the
        // user's applied-state chip back too.
        searchState.appliedFilter = snapshot.appliedFilter
        searchState.reminderShownForResultSet = snapshot.reminderShown
    }
}
