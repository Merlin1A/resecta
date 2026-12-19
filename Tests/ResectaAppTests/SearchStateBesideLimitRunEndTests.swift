import Testing
import Foundation
@testable import RedactionEngine
@testable import ResectaApp

// Results Scan lists beside the rest count under a limit of their own. When
// 1,000 of them are listed, the notice shows and the run ends as one stopped
// at the limit, but no ordinary result is lost: those listed before the limit
// stay and those that arrive after it are still listed.

@Suite("SearchState: results listed beside the rest reach their own limit and no ordinary result is lost", .tags(.search))
@MainActor
struct SearchStateBesideLimitRunEndTests {

    private func result(_ n: Int, beside: Bool) -> SearchResult {
        SearchResult(
            pageIndex: n / 50, normalizedRect: CGRect(x: 0.1, y: 0.02 * CGFloat(n % 50), width: 0.3, height: 0.015),
            matchedText: "(208) 555-\(1000 + n)", contextSnippet: "(208) 555-\(1000 + n)",
            source: .ocr(confidence: 0.9), term: "Phone", piiCategory: .phone
        ).addedBeside(beside)
    }

    /// 150 ordinary results, `beside` results listed beside the rest, one
    /// more of those, then 150 ordinary results again; the run's end.
    private func run(beside: Int) -> (state: SearchState, ended: Bool) {
        let state = SearchState(), run = state.beginRun()
        state.isSearching = true
        for n in 0..<150 { state.appendResult(result(n, beside: false), run: run) }
        for n in 0..<beside { state.appendResult(result(5000 + n, beside: true), run: run) }
        state.appendResult(result(5000 + beside, beside: true), run: run)
        for n in 150..<300 { state.appendResult(result(n, beside: false), run: run) }
        state.flushPendingResults()
        let ended = SearchAndRedactSheet.endRunState(run: run, taskCancelled: false, isScan: true, searchState: state)
        return (state, ended)
    }

    @Test("1,000 results beside the rest among 300 ordinary ones: all 300 are listed, those past the limit are dropped, the notice shows and the run ends as stopped at the limit")
    func ordinaryResultsKeptAtTheBesideLimit() {
        let cap = DocumentSearcher.maxResults
        let (state, ended) = run(beside: cap)
        let ordinary = Set(state.results.filter { !$0.isAddedBeside }.map(\.matchedText))
        #expect(ordinary == Set((0..<300).map { "(208) 555-\(1000 + $0)" }), "every ordinary result is listed: \(ordinary.count) of 300")
        #expect(state.results.filter(\.isAddedBeside).count == cap, "past their limit they are dropped")
        #expect(state.resultsAtCap, "the notice shows")
        #expect(!ended && !state.hasCompletedRunSinceClear && !state.isSearching, "the run ends as stopped at the limit, not as a completed Scan")
    }

    @Test("One result beside the rest fewer than the limit: all 300 ordinary results are listed and the run ends as a completed Scan")
    func underTheBesideLimitTheRunCompletes() {
        let cap = DocumentSearcher.maxResults
        let (state, ended) = run(beside: cap - 2)
        #expect(state.results.filter { !$0.isAddedBeside }.count == 300)
        #expect(state.results.filter(\.isAddedBeside).count == cap - 1)
        #expect(!state.resultsAtCap)
        #expect(ended && state.hasCompletedRunSinceClear && !state.isSearching)
    }
}
