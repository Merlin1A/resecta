import Foundation
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// A result listed beside the rest counts toward a limit of its own in the
// result list, and is applied after the others.

@Suite("SearchState: results listed beside the rest", .tags(.search))
@MainActor
struct SearchStateAddedBesideTests {

    private func result(_ n: Int, added: Bool = false, x: CGFloat = 0.1, width: CGFloat = 0.3) -> SearchResult {
        var r = SearchResult(
            pageIndex: n / 50, normalizedRect: CGRect(x: x, y: 0.02 * CGFloat(n % 50), width: width, height: 0.015),
            matchedText: "502-19-\(1000 + n)", contextSnippet: "502-19-\(1000 + n)", source: .ocr(confidence: 0.9), term: "502-19")
        r.isAddedBeside = added
        return r
    }

    @Test("They take no place under the limit, and the limit's own last result still reaches it")
    func takeNoPlace() {
        let state = SearchState(), run = state.beginRun(), cap = DocumentSearcher.maxResults
        for n in 0..<(cap - 1) { state.appendResult(result(n), run: run) }
        for n in 0..<5 { state.appendResult(result(cap + n, added: true), run: run) }
        #expect(!state.resultsAtCap)
        state.appendResult(result(cap - 1), run: run)
        state.flushPendingResults()
        #expect(state.resultsAtCap)
        #expect(state.results.count == cap + 5 && state.results.filter(\.isAddedBeside).count == 5)
    }

    @Test("Past their own limit they are dropped, the notice shows, and a usual result after them is listed; a cleared list starts again")
    func ownLimit() {
        let state = SearchState(), run = state.beginRun(), cap = DocumentSearcher.maxResults
        for n in 0...cap { state.appendResult(result(n, added: true), run: run) }
        #expect(state.resultsAtCap)
        state.appendResult(result(cap + 1), run: run)
        state.flushPendingResults()
        #expect(state.results.filter(\.isAddedBeside).count == cap)
        #expect(state.results.contains { !$0.isAddedBeside })
        state.clearResults()
        #expect(state.heldApart.isEmpty)
    }

    @Test("Applied with a usual result under it, both texts are recorded")
    func appliedLast() {
        let wide = result(1, added: true, x: 0.1, width: 0.5), inside = result(1, x: 0.2, width: 0.1)
        let prepared = prepareApply(selected: [wide, inside], existingRectsByPage: [:], appliedAt: Date(), searchRecord: nil)
        #expect(prepared.appliedResultIDs == [wide.id, inside.id] && prepared.skippedOverlaps == 0)
    }
}
