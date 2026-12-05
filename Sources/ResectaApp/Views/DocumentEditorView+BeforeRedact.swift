import SwiftUI
import RedactionEngine

// The stop at Redact in the editor's one sheet slot: when it shows, what
// each answer does, and the Search session it parks while it is up.

extension DocumentEditorView {

    /// The one line that decides the stop is up: its case awaits an answer
    /// and the document is being edited. The slot's getter asks it first;
    /// the editor's presenting flag, the park and the drop door read it.
    static func sheetSlotShowsStop(stopAwaitsAnswer: Bool, phaseKind: DocumentState.PhaseKind) -> Bool {
        stopAwaitsAnswer && phaseKind == .editing
    }

    /// The stop's case is the refusal awaiting an answer.
    static func stopAwaitsAnswer(_ documentState: DocumentState) -> Bool {
        if case .pagesNotRead = documentState.redactRefusalAwaitingAnswer { return true }
        return false
    }

    var sheetSlotShowsStop: Bool {
        Self.sheetSlotShowsStop(stopAwaitsAnswer: Self.stopAwaitsAnswer(documentState),
                                phaseKind: documentState.phaseKind)
    }

    /// The stop is what the slot shows: it is up and no Search session holds
    /// the slot. A session up when the stop's case arrives is parked first,
    /// so its teardown never runs; one the stop cannot park (its own slot
    /// already holds the user's session) keeps the slot, and the stop waits
    /// under it until it closes.
    static func stopIsShown(stopUp: Bool, searchUp: Bool) -> Bool {
        stopUp && !searchUp
    }

    /// What the one sheet slot shows: the stop first, when `stopIsShown`;
    /// then Search, in the phases that present it; then a walk through the
    /// boxes; then the canvas rationale.
    static func slotItem(stopUp: Bool, activeSearch: SearchState?, mayPresentSearch: Bool,
                         boxWalk: BoxWalkSession?, rationale: UUID?) -> ActiveSheet? {
        if stopIsShown(stopUp: stopUp, searchUp: activeSearch != nil) { return .beforeRedact }
        if let activeSearch, mayPresentSearch { return .search(activeSearch) }
        if let boxWalk { return .boxWalk(boxWalk) }
        if let rationale { return .rationale(rationale) }
        return nil
    }

    /// The state half of an answer, as the answer's effects say, through the
    /// state part's own calls. Only Redact Anyway records the pages, and it
    /// does so before the run starts.
    static func applyStopAnswer(
        _ answer: BeforeYouRedactAnswer, documentState: DocumentState, redactionState: RedactionState,
        coordinator: PipelineCoordinator, documentOverride: PipelineMode?
    ) {
        let effects = BeforeYouRedactSheet.effects(of: answer)
        if effects.records, effects.entersRun {
            // One call records the pages and then enters the run.
            coordinator.answerPagesNotReadAndRun(documentOverride: documentOverride)
            return
        }
        if effects.clearsCase { coordinator.cancelRefusalAwaitingAnswer() }
        if effects.opensSearch, case .searchThesePages(let query) = answer {
            redactionState.activeSearch = SearchState.reRunSession(for: query)
        }
        if let page = effects.showsPage {
            PageNavigationBar.showPage(page, documentState: documentState, redactionState: redactionState)
        }
    }

    /// Only a run drops the Search session parked for the stop. Search These
    /// Pages keeps it: the session parked is the user's own, with its terms
    /// and any results not yet applied, and it comes back once the re-run's
    /// session is down.
    static func stopAnswerDropsParkedSearch(_ answer: BeforeYouRedactAnswer) -> Bool {
        BeforeYouRedactSheet.effects(of: answer).entersRun
    }

    /// The session the stop parked comes back when the slot is free: the stop
    /// down (the Search sheet taken down for the stop is dismissed while the
    /// stop is up), no Search up (the re-run's session holds it until it
    /// closes), and neither Home's dialog nor Settings waiting to take it.
    static func handOffRestores(stopParkedSearch: Bool, stopUp: Bool, searchUp: Bool,
                                homeWaits: Bool, settingsWaits: Bool) -> Bool {
        stopParkedSearch && !stopUp && !searchUp && !homeWaits && !settingsWaits
    }

    /// The view half of an answer; see `stopAnswerDropsParkedSearch`.
    func answerStop(_ answer: BeforeYouRedactAnswer) {
        Self.answerStop(answer, stopParked: &stopParkedSession) {
            Self.applyStopAnswer(answer, documentState: documentState, redactionState: redactionState,
                                 coordinator: coordinator, documentOverride: documentOverride)
        }
    }

    /// An answer as a pure step: a run ends the session the stop holds, and
    /// then the answer's state half runs.
    static func answerStop(_ answer: BeforeYouRedactAnswer, stopParked: inout SearchState?,
                           apply: () -> Void) {
        if stopAnswerDropsParkedSearch(answer) { dropParked(&stopParked) }
        apply()
    }

    /// A Search session up when the stop's case arrives is parked whole in
    /// the stop's own slot, so its teardown spares it, and Home's dialog and
    /// Settings park in theirs. When the stop's slot already holds the
    /// user's session (the stop came again while the re-run's session was
    /// up), nothing is parked over it: the re-run's session keeps the slot
    /// and the stop waits under it.
    static func parkSearchForStop(stopUp: Bool, redactionState: RedactionState, document: UUID,
                                  stopParked: inout SearchState?) {
        guard stopUp else { return }
        _ = parkSearchSession(redactionState, document: document, parked: &stopParked)
    }

    func parkSearchForStop() {
        Self.parkSearchForStop(stopUp: sheetSlotShowsStop, redactionState: redactionState,
                               document: documentState.sourceDocumentToken,
                               stopParked: &stopParkedSession)
    }

    /// A document replacing the open one ends the session the stop parked,
    /// at once: its results and matched text are the old document's, and
    /// the slot is free for the new document's session at the next stop.
    /// Nothing when the slot is empty or holds this document's session.
    static func dropStopParkedOnReplace(document: UUID, stopParked: inout SearchState?) {
        guard let held = stopParked, held.parkedDocument != document else { return }
        dropParked(&stopParked)
    }

    /// The session the stop parked, when it comes back now; it leaves the
    /// stop's slot as it does. Nil while `handOffRestores` says it waits.
    static func handOffAfterStop(stopUp: Bool, redactionState: RedactionState, homeWaits: Bool,
                                 settingsWaits: Bool, stopParked: inout SearchState?) -> SearchState? {
        guard handOffRestores(stopParkedSearch: stopParked != nil, stopUp: stopUp,
                              searchUp: redactionState.activeSearch != nil,
                              homeWaits: homeWaits, settingsWaits: settingsWaits) else { return nil }
        defer { stopParked = nil }
        return stopParked
    }

    /// The stop went down without a run, or the re-run's session closed: the
    /// session the stop parked comes back when `handOffRestores` says so.
    func handOffAfterStop() {
        guard let held = Self.handOffAfterStop(stopUp: sheetSlotShowsStop, redactionState: redactionState,
                                               homeWaits: homeCloseAwaitsSheetDismissal,
                                               settingsWaits: settingsAwaitsSheetDismissal,
                                               stopParked: &stopParkedSession) else { return }
        restoreParked(held)
    }
}
