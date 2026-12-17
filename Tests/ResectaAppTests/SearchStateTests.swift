import Testing
import Foundation
import SwiftUI
import RedactionEngine
@testable import ResectaApp

@Suite("SearchState", .tags(.search))
@MainActor
struct SearchStateTests {

    @Test("clear() resets all fields")
    func clearResetsAll() {
        let state = SearchState()
        state.queryText = "test"
        state.results = [makeResult(term: "test")]
        state.isSearching = true
        state.currentSearchPage = 5
        state.totalPages = 10

        state.clear()

        #expect(state.queryText == "")
        #expect(state.results.isEmpty)
        #expect(state.isSearching == false)
        #expect(state.currentSearchPage == 0)
        #expect(state.totalPages == 0)
    }

    @Test("recordRegexRejection routes the engine's rejection reason into regexError once; a standing message wins")
    func regexRejectionSinkRoutesToRegexError() {
        let state = SearchState()
        state.results = [makeResult(term: "stale")]
        state.recordRegexRejection("Pattern contains nested quantifiers and has not been accepted.")
        #expect(state.regexError == "Pattern contains nested quantifiers and has not been accepted.")
        // The arriving error clears the stale list (the observer's rule).
        #expect(state.results.isEmpty)
        // The pre-validation's hinted copy, when it stands first, is kept.
        state.recordRegexRejection("A second reason")
        #expect(state.regexError == "Pattern contains nested quantifiers and has not been accepted.")
        state.clearResults()
        #expect(state.regexError == nil)
        state.recordRegexRejection("A second reason")
        #expect(state.regexError == "A second reason")
    }

    @Test("appliedSearchRecord() derives the query buildSearchMode() runs, for the three typed modes; nil for scan and empty")
    func appliedSearchRecordAgreesWithBuildSearchMode() {
        let search = SearchState()
        var options = SearchOptions()
        options.caseSensitive = true
        options.wholeWord = true
        search.options = options
        // The sheet reads only `searchState` in `buildSearchMode()`; no body
        // evaluation, so the environment objects are never resolved.
        let sheet = SearchAndRedactSheet(searchState: search, selectedDetent: .constant(.medium))
        func sameMode(_ a: SearchMode?, _ b: SearchMode) -> Bool {
            switch (a, b) {
            case (.text(let q1, let o1)?, .text(let q2, let o2)): return q1 == q2 && o1 == o2
            case (.regex(let p1, let o1)?, .regex(let p2, let o2)): return p1 == p2 && o1 == o2
            case (.multiTerm(let t1, let o1)?, .multiTerm(let t2, let o2)): return t1 == t2 && o1 == o2
            default: return false
            }
        }

        search.searchModeType = .text
        search.queryText = "Delia"
        #expect(sameMode(search.appliedSearchRecord()?.query.searchMode, sheet.buildSearchMode()))
        #expect(search.appliedSearchRecord()?.query.optionBadges == ["case-sensitive", "whole word"])

        search.searchModeType = .regex
        search.queryText = "\\d{3}-\\d{2}-\\d{4}"
        #expect(sameMode(search.appliedSearchRecord()?.query.searchMode, sheet.buildSearchMode()))

        search.searchModeType = .multiTerm
        search.searchTerms = ["alpha", "beta"]
        #expect(sameMode(search.appliedSearchRecord()?.query.searchMode, sheet.buildSearchMode()))

        // The run's result count and cap fact ride on the record.
        search.results = [
            SearchResult(pageIndex: 0, normalizedRect: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.03),
                         matchedText: "alpha", contextSnippet: "…", source: .textLayer, term: "alpha"),
            SearchResult(pageIndex: 3, normalizedRect: CGRect(x: 0.1, y: 0.5, width: 0.2, height: 0.03),
                         matchedText: "beta", contextSnippet: "…", source: .ocr(confidence: 0.8), term: "beta"),
        ]
        search.resultsAtCap = true
        let record = search.appliedSearchRecord()
        #expect(record?.foundCount == 2)
        #expect(record?.foundHitCap == true)

        // Scan is a detector run, not a typed search; an empty query or
        // term set searched nothing.
        search.searchModeType = .piiScan
        #expect(search.appliedSearchRecord() == nil)
        search.searchModeType = .text
        search.queryText = ""
        #expect(search.appliedSearchRecord() == nil)
        search.searchModeType = .regex
        #expect(search.appliedSearchRecord() == nil)
        search.searchModeType = .multiTerm
        search.searchTerms = []
        #expect(search.appliedSearchRecord() == nil)
    }

    @Test("toggleSelectAll selects all when some deselected")
    func toggleSelectAllSelectsAll() {
        let state = SearchState()
        state.results = [
            makeResult(isSelected: true),
            makeResult(isSelected: false),
            makeResult(isSelected: true)
        ]

        state.toggleSelectAll()

        #expect(state.results.allSatisfy { $0.isSelected })
    }

    @Test("toggleSelectAll deselects all when all selected")
    func toggleSelectAllDeselectsAll() {
        let state = SearchState()
        state.results = [
            makeResult(isSelected: true),
            makeResult(isSelected: true)
        ]

        state.toggleSelectAll()

        #expect(!state.results.contains { $0.isSelected })
    }

    @Test("toggleSelection toggles individual result")
    func toggleSelectionToggles() {
        let state = SearchState()
        let result = makeResult(isSelected: true)
        state.results = [result]

        state.toggleSelection(for: result.id)

        #expect(state.results.first?.isSelected == false)

        state.toggleSelection(for: result.id)

        #expect(state.results.first?.isSelected == true)
    }

    @Test("selectedCount reports correct count")
    func selectedCountCorrect() {
        let state = SearchState()
        state.results = [
            makeResult(isSelected: true),
            makeResult(isSelected: false),
            makeResult(isSelected: true)
        ]

        #expect(state.selectedCount == 2)
    }

    @Test("cancelSearch cancels active task")
    func cancelSearchCancelsTask() async {
        let state = SearchState()
        state.isSearching = true
        state.activeSearchTask = Task { try? await Task.sleep(for: .seconds(60)) }

        await state.cancelSearch()

        #expect(state.isSearching == false)
        #expect(state.activeSearchTask == nil)
    }

    @Test("resultVersion increments on mutations")
    func resultVersionIncrements() {
        let state = SearchState()
        let v0 = state.resultVersion

        state.appendResult(makeResult())
        state.flushPendingResults() // P2: results are batched; flush to commit
        #expect(state.resultVersion > v0)

        let v1 = state.resultVersion
        state.toggleSelectAll()
        #expect(state.resultVersion > v1)
    }

    // MARK: - Deselected count and the completed-Scan mark

    @Test("deselectedCount counts results left un-checked (complement of selectedCount)")
    func deselectedCountReflectsSelection() {
        let state = SearchState()
        state.results = [
            makeResult(isSelected: true),
            makeResult(isSelected: false),
            makeResult(isSelected: false),
        ]
        #expect(state.selectedCount == 1)
        #expect(state.deselectedCount == 2)
    }

    @Test("clear() lowers the completed-Scan mark and the deselected count resets")
    func clearResetsCompletedScanMark() {
        let state = SearchState()
        let r = makeResult(isSelected: false)
        state.results = [r]
        state.appliedResultIDs = [r.id]
        state.markScanCompleted()
        state.clear()
        #expect(state.scanCompletedSinceClear == false)
        #expect(state.deselectedCount == 0)
    }

    @Test("clearResults() lowers the completed-Scan mark and the deselected count resets")
    func clearResultsResetsCompletedScanMark() {
        let state = SearchState()
        let r1 = makeResult(isSelected: false)
        let r2 = makeResult(isSelected: false)
        state.results = [r1, r2]
        state.appliedResultIDs = [r1.id]
        state.markScanCompleted()
        state.clearResults()
        #expect(state.scanCompletedSinceClear == false)
        #expect(state.deselectedCount == 0)
    }

    // MARK: - Helpers

    private func makeResult(
        term: String = "test",
        isSelected: Bool = true
    ) -> SearchResult {
        SearchResult(
            pageIndex: 0,
            normalizedRect: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.04),
            matchedText: "test",
            contextSnippet: "…some test text…",
            source: .textLayer,
            term: term,
            isSelected: isSelected
        )
    }
}

// MARK: - Trigger single-flight gate

@Suite("SearchState trigger single-flight", .tags(.search))
@MainActor
struct SearchStateTriggerSingleFlightTests {

    @Test("Overlapping begin coalesces into exactly one deferred retrigger")
    func triggerSetupSingleFlight() {
        let state = SearchState()
        #expect(state.beginTriggerSetup() == true, "first caller owns the window")
        #expect(state.beginTriggerSetup() == false, "overlapping caller coalesces")
        #expect(state.beginTriggerSetup() == false, "N overlapping callers still coalesce to one")
        #expect(state.endTriggerSetup() == true, "the coalesced request surfaces once at close")
        #expect(state.endTriggerSetup() == false, "consumed — no retrigger loop")
        #expect(state.beginTriggerSetup() == true, "the window reopens after close")
        #expect(state.endTriggerSetup() == false, "no retrigger when none was requested")
    }

    @Test("Run-state discriminators reset with clearResults")
    func runStateDiscriminatorsReset() {
        let state = SearchState()
        state.hasCompletedRunSinceClear = true
        state.scanStartFailed = true
        state.clearResults()
        #expect(state.hasCompletedRunSinceClear == false)
        #expect(state.scanStartFailed == false)
        state.hasCompletedRunSinceClear = true
        state.scanStartFailed = true
        state.clear()
        #expect(state.hasCompletedRunSinceClear == false)
        #expect(state.scanStartFailed == false)
    }

    // MARK: - Run token

    /// A result stamped with the run it claims to come from, so a stale
    /// row can be told apart from a current one in the published list.
    private func makeResult(run: String) -> SearchResult {
        SearchResult(
            pageIndex: 0,
            normalizedRect: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.04),
            matchedText: run,
            contextSnippet: "…\(run)…",
            source: .textLayer,
            term: run,
            isSelected: false
        )
    }

    @Test("A superseded run's late appends never land in the next run's list")
    func staleRunAppendsAreDropped() {
        let state = SearchState()
        let runA = state.beginRun()
        for _ in 0..<3 { state.appendResult(makeResult(run: "a"), run: runA) }
        state.clearResults()
        let runB = state.beginRun()
        #expect(runB != runA)
        for _ in 0..<2 { state.appendResult(makeResult(run: "b"), run: runB) }
        // The cancelled run's stream still draining after the clear.
        for _ in 0..<2 { state.appendResult(makeResult(run: "a"), run: runA) }
        let versionBefore = state.resultVersion
        state.flushPendingResults()
        #expect(state.results.count == 2)
        #expect(state.results.allSatisfy { $0.term == "b" }, "no row of the superseded run survives")
        #expect(state.resultVersion == versionBefore + 1, "one version bump per flush")
        state.flushPendingResults()
        #expect(state.resultVersion == versionBefore + 1, "an empty flush bumps nothing")
    }

    @Test("Every result of the current run is kept across the batch boundary")
    func currentRunResultsAreNeverDropped() {
        let state = SearchState()
        state.clearResults()
        let run = state.beginRun()
        for _ in 0..<60 { state.appendResult(makeResult(run: "current"), run: run) }
        // 50 flushed at the batch size; the remaining 10 wait for the timer.
        #expect(state.results.count == 50)
        state.flushPendingResults()
        #expect(state.results.count == 60)
        #expect(state.results.allSatisfy { $0.term == "current" })
    }

    @Test("An append that names no run belongs to the current one")
    func untaggedAppendIsCurrent() {
        let state = SearchState()
        _ = state.beginRun()
        state.appendResult(makeResult(run: "seed"))
        state.flushPendingResults()
        #expect(state.results.count == 1)
    }
}
