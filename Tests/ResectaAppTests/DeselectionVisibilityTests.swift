import Testing
import Foundation
import SwiftUI
import CoreGraphics
import RedactionEngine
@testable import ResectaApp

// Deselection visibility at share time. A user who leaves scan results
// un-checked sees a results screen whose PASS speaks only to what WAS
// redacted; the counts of what they chose to leave lived solely in the
// search sheet. These tests pin the run-entry snapshot
// (`SearchState.deselectionSnapshotForRun()` →
// `RedactionState.LastRunInputs.deselection`), the results-screen row gates
// and copy, and the Review affordance's routing preamble.

@Suite("Deselection snapshot derivation", .tags(.search))
@MainActor
struct DeselectionSnapshotDerivationTests {

    @Test("Snapshot reports deselected/total after a completed Scan, and the results screen states those counts")
    func snapshotCountsReachTheResultsRow() {
        let state = makeScanSession(total: 5, deselected: 2)
        #expect(state.scanCompletedSinceClear, "the completed Scan the snapshot is gated on")
        let snapshot = state.deselectionSnapshotForRun()
        #expect(snapshot?.deselectedCount == 2)
        #expect(snapshot?.totalCount == 5)
        // What the results screen reads from it: the row shows, with these counts.
        let shows = VerificationResultsView.shouldShowDeselectionRow(snapshot: snapshot)
        #expect(shows == true)
        let text = VerificationResultsView.deselectionRowText(
            deselected: snapshot?.deselectedCount ?? 0, total: snapshot?.totalCount ?? 0)
        #expect(text == "You left 2 of 5 detected items unredacted.")
    }

    @Test("A captured snapshot does not drift when selection changes mid-run")
    func capturedSnapshotIsStable() {
        let state = makeScanSession(total: 5, deselected: 2)
        // Run entry: `runFullPipeline` captures the value once.
        let atRunEntry = state.deselectionSnapshotForRun()
        // Re-select one deselected result while the pipeline is in flight.
        let index = state.results.firstIndex { !$0.isSelected }!
        state.results[index].isSelected = true

        #expect(atRunEntry?.deselectedCount == 2, "run-entry value is a frozen copy")
        #expect(atRunEntry?.totalCount == 5)
        // A fresh derivation sees the live state — the two must differ.
        #expect(state.deselectionSnapshotForRun()?.deselectedCount == 1)
    }

    @Test("No completed Scan means no snapshot — the results screen mentions no unselected items")
    func nilWithoutCompletedScan() {
        let state = makeScanSession(total: 3, deselected: 1, scanCompleted: false)
        let snapshot = state.deselectionSnapshotForRun()
        #expect(snapshot == nil)
        let shows = VerificationResultsView.shouldShowDeselectionRow(snapshot: snapshot)
        #expect(shows == false)
    }

    @Test("Plain-text sessions yield no snapshot")
    func nilForTextMode() {
        let state = makeScanSession(total: 3, deselected: 1)
        state.searchModeType = .text
        #expect(state.deselectionSnapshotForRun() == nil)
    }

    @Test("Zero deselections still snapshots — the row gate, not the capture, filters noise")
    func zeroDeselectionsSnapshot() {
        let state = makeScanSession(total: 4, deselected: 0)
        let snapshot = state.deselectionSnapshotForRun()
        #expect(snapshot?.deselectedCount == 0)
        #expect(snapshot?.totalCount == 4)
    }
}

@Suite("Deselection record lifecycle", .tags(.search))
@MainActor
struct DeselectionRecordLifecycleTests {

    @Test("The run's deselection rides the run inputs; clearOutput clears it with them")
    func recordAndClear() {
        let redaction = RedactionState()
        #expect(redaction.lastRunInputs?.deselection == nil)
        let snapshot = makeScanSession(total: 5, deselected: 2).deselectionSnapshotForRun()
        #expect(snapshot?.deselectedCount == 2, "precondition")

        redaction.recordLastRunInputs(.fixture(deselection: snapshot))
        #expect(redaction.lastRunInputs?.deselection == snapshot)
        #expect(redaction.lastRunInputs?.deselection?.deselectedCount == 2)
        #expect(redaction.lastRunInputs?.deselection?.totalCount == 5)

        // The record describes the output that clearOutput discards.
        redaction.clearOutput()
        #expect(redaction.lastRunInputs?.deselection == nil)
    }

    @Test("A run recorded with no snapshot clears a previous run's record")
    func nilRecordOverwrites() {
        let redaction = RedactionState()
        redaction.recordLastRunInputs(.fixture(
            deselection: makeScanSession(total: 3, deselected: 1).deselectionSnapshotForRun()))
        #expect(redaction.lastRunInputs?.deselection != nil, "precondition")
        // Next run starts with no live scan session: its nil record must
        // not leave the previous run's counts on screen.
        redaction.recordLastRunInputs(.fixture(deselection: nil))
        #expect(redaction.lastRunInputs != nil)
        #expect(redaction.lastRunInputs?.deselection == nil)
    }
}

@Suite("Deselection apply-commit capture", .tags(.search))
@MainActor
struct DeselectionApplyCommitCaptureTests {

    @Test("Apply commit populates the pending snapshot with the session's counts")
    func applyCommitPopulatesPendingSnapshot() async {
        let redaction = RedactionState()
        redaction.activeSearch = makeScanSession(total: 5, deselected: 2)

        _ = await redaction.applyFindings(.selectedSearchResults, undoManager: nil)

        #expect(redaction.pendingRunDeselection?.deselectedCount == 2)
        #expect(redaction.pendingRunDeselection?.totalCount == 5)
    }

    @Test("A nil-activeSearch run entry still reads the apply-commit snapshot")
    func nilActiveSearchStillRecordsPendingSnapshot() async {
        let redaction = RedactionState()
        redaction.activeSearch = makeScanSession(total: 4, deselected: 1)

        _ = await redaction.applyFindings(.selectedSearchResults, undoManager: nil)
        // Mirrors DocumentEditorView nil-ing `activeSearch` on sheet dismiss.
        redaction.activeSearch = nil

        let atEntry = redaction.runEntryDeselectionSnapshot()
        #expect(atEntry?.deselectedCount == 1 && atEntry?.totalCount == 4,
                "pipeline entry must still see the apply-commit snapshot with no live session")
    }

    @Test("Run entry prefers the pending snapshot over a live session's snapshot")
    func pendingSnapshotTakesPriorityOverLiveSession() async {
        let redaction = RedactionState()
        redaction.activeSearch = makeScanSession(total: 5, deselected: 2)
        _ = await redaction.applyFindings(.selectedSearchResults, undoManager: nil)

        // A different live session is now active (e.g. the user reopened
        // the sheet and ran a fresh scan) without applying anything from it.
        redaction.activeSearch = makeScanSession(total: 3, deselected: 1)

        let atEntry = redaction.runEntryDeselectionSnapshot()
        #expect(atEntry?.deselectedCount == 2 && atEntry?.totalCount == 5,
                "the apply-commit snapshot wins over an unrelated live session")
    }

    @Test("Run entry falls back to the live session when nothing is pending")
    func fallsBackToLiveSessionWhenNothingPending() {
        let redaction = RedactionState()
        redaction.activeSearch = makeScanSession(total: 3, deselected: 1)

        #expect(redaction.pendingRunDeselection == nil)
        let atEntry = redaction.runEntryDeselectionSnapshot()
        #expect(atEntry?.deselectedCount == 1 && atEntry?.totalCount == 3)
    }

    @Test("A later apply from another Scan adds its facts to the pending snapshot")
    func applyFromAnotherScanAddsItsFacts() async {
        let redaction = RedactionState()
        redaction.activeSearch = makeScanSession(total: 5, deselected: 2)
        _ = await redaction.applyFindings(.selectedSearchResults, undoManager: nil)
        #expect(redaction.pendingRunDeselection?.deselectedCount == 2)
        #expect(redaction.pendingRunDeselection?.totalCount == 5)

        redaction.activeSearch = makeScanSession(total: 6, deselected: 3)
        _ = await redaction.applyFindings(.selectedSearchResults, undoManager: nil)

        // Both fixtures list "match-2" at one place: the first Scan boxed it,
        // so the second Scan's unticked copy of it was not left open.
        #expect(redaction.pendingRunDeselection?.deselectedCount == 4)
        #expect(redaction.pendingRunDeselection?.totalCount == 11,
                "the second Scan's facts join the first's")
    }

    @Test("clearOutput() alone does not clear the pending snapshot — it survives a pipeline cancel/retry")
    func clearOutputDoesNotClearPendingSnapshot() async {
        let redaction = RedactionState()
        redaction.activeSearch = makeScanSession(total: 5, deselected: 2)
        _ = await redaction.applyFindings(.selectedSearchResults, undoManager: nil)

        redaction.clearOutput()

        #expect(redaction.pendingRunDeselection?.deselectedCount == 2)
        #expect(redaction.pendingRunDeselection?.totalCount == 5,
                "a cancelled/failed run must not lose the apply-commit snapshot before a retry")
        #expect(redaction.lastRunInputs == nil,
                "the run inputs still clear — they describe the discarded run")
    }

    @Test("The pending snapshot does not leak past clearForNewDocument()")
    func pendingSnapshotDoesNotLeakPastNewDocument() async {
        let redaction = RedactionState()
        redaction.activeSearch = makeScanSession(total: 5, deselected: 2)
        _ = await redaction.applyFindings(.selectedSearchResults, undoManager: nil)
        #expect(redaction.pendingRunDeselection != nil, "precondition")

        redaction.clearForNewDocument()

        #expect(redaction.pendingRunDeselection == nil,
                "a replacement document must not inherit the prior document's apply-commit snapshot")
    }

    @Test("The pending snapshot does not leak past clearAll() (document close)")
    func pendingSnapshotDoesNotLeakPastClearAll() async {
        let redaction = RedactionState()
        redaction.activeSearch = makeScanSession(total: 5, deselected: 2)
        _ = await redaction.applyFindings(.selectedSearchResults, undoManager: nil)
        #expect(redaction.pendingRunDeselection != nil, "precondition")

        redaction.clearAll()

        #expect(redaction.pendingRunDeselection == nil,
                "document close must not leave the apply-commit snapshot for the next document")
    }
}

@Suite("Deselection row gates and copy", .tags(.display))
@MainActor
struct DeselectionRowTests {

    @Test("Row shows for a snapshot with at least one deselection, on every report")
    func rowVisibilityGate() {
        // Plain `==` comparisons on named locals: `#expect(!call(.init(…)))`
        // trips a swift-testing macro-capture quirk (the call's value is
        // recorded as "<not evaluated>" and the expectation mis-reports).
        let zeroDeselected = makeScanSession(total: 4, deselected: 0).deselectionSnapshotForRun()
        let twoDeselected = makeScanSession(total: 5, deselected: 2).deselectionSnapshotForRun()
        #expect(zeroDeselected?.deselectedCount == 0 && twoDeselected?.deselectedCount == 2)
        #expect(VerificationResultsView.shouldShowDeselectionRow(snapshot: nil) == false)
        #expect(VerificationResultsView.shouldShowDeselectionRow(snapshot: zeroDeselected) == false)
        // The gate reads the snapshot alone: every report this build
        // produces carries a Detection Sweep row, whose line counts only
        // the deselected items it re-detected in the categories it reads;
        // the user's own count stands beside it (a swept item may be
        // stated twice).
        #expect(VerificationResultsView.shouldShowDeselectionRow(snapshot: twoDeselected) == true)
    }

    @Test("Row copy names the counts and pluralizes on total")
    func rowCopy() {
        #expect(
            VerificationResultsView.deselectionRowText(deselected: 2, total: 5)
                == "You left 2 of 5 detected items unredacted.")
        #expect(
            VerificationResultsView.deselectionRowText(deselected: 1, total: 1)
                == "You left 1 of 1 detected item unredacted.")
    }
}

// MARK: - Fixtures

/// A `.piiScan` session with `total` results, the first `deselected` of
/// them un-checked, and (unless `scanCompleted` is false) a completed Scan
/// marked — the state the run-entry snapshot is taken under.
@MainActor
private func makeScanSession(total: Int, deselected: Int, scanCompleted: Bool = true) -> SearchState {
    let state = SearchState()
    state.searchModeType = .piiScan
    state.results = (0..<total).map { index in
        SearchResult(
            pageIndex: 0,
            normalizedRect: CGRect(
                x: 0.1 * CGFloat(index), y: 0.1, width: 0.05, height: 0.02),
            matchedText: "match-\(index)",
            contextSnippet: "context-\(index)",
            source: .textLayer,
            term: "term",
            isSelected: index >= deselected
        )
    }
    if scanCompleted { state.markScanCompleted() }
    return state
}
