import Testing
import Foundation
@testable import RedactionEngine
@testable import ResectaApp

// Scan's uncorrected-only additions count apart from the result cap, under a
// cap of their own: an addition never takes the place of a result the
// corrected reading gives, and past its own cap an addition is dropped while
// the notice shows and the run goes on.

@Suite("SearchState: Scan's additions count apart from the result cap", .tags(.search))
@MainActor
struct SearchStateAdditionsCapTests {

    private func result(_ n: Int, addition: Bool = false) -> SearchResult {
        var r = SearchResult(
            pageIndex: n / 50, normalizedRect: CGRect(x: 0.1, y: 0.02 * CGFloat(n % 50), width: 0.3, height: 0.015),
            matchedText: "(208) 555-\(1000 + n)", contextSnippet: "(208) 555-\(1000 + n)",
            source: .ocr(confidence: 0.9), term: "Phone", piiCategory: .phone)
        r.isUncorrectedReadingAddition = addition
        return r
    }

    @Test("Additions take no place under the cap: 999 corrected results and 5 additions leave room for the 1,000th corrected result, which reaches the cap")
    func additionsTakeNoPlace() {
        let state = SearchState()
        let run = state.beginRun()
        let cap = DocumentSearcher.maxResults
        for n in 0..<(cap - 1) { state.appendResult(result(n), run: run) }
        for n in 0..<5 { state.appendResult(result(cap + n, addition: true), run: run) }
        #expect(!state.resultsAtCap, "the additions are not counted")
        state.appendResult(result(cap - 1), run: run)
        state.flushPendingResults()
        #expect(state.resultsAtCap, "the 1,000th corrected result reaches the cap")
        #expect(state.results.count == cap + 5)
        #expect(state.results.filter { !$0.isUncorrectedReadingAddition }.count == cap)
    }

    @Test("Past their own cap, additions are dropped and the notice shows; a corrected result after them is still listed")
    func additionsHaveTheirOwnCap() {
        let state = SearchState()
        let run = state.beginRun()
        let cap = DocumentSearcher.maxResults
        for n in 0..<cap { state.appendResult(result(n, addition: true), run: run) }
        #expect(state.resultsAtCap, "the additions' own cap shows the notice")
        state.appendResult(result(cap, addition: true), run: run)
        state.appendResult(result(cap + 1), run: run)
        state.flushPendingResults()
        #expect(state.results.filter(\.isUncorrectedReadingAddition).count == cap, "an addition past its cap is dropped")
        #expect(state.results.contains { $0.matchedText == "(208) 555-\(1000 + cap + 1)" }, "the corrected result after them is listed")
    }
}
