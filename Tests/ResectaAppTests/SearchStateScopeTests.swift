import Testing
import Foundation
import RedactionEngine
@testable import ResectaApp

@Suite("SearchState scope-aware navigation", .tags(.search))
@MainActor
struct SearchStateScopeTests {

    private func makeResult(page: Int, term: String = "x") -> SearchResult {
        SearchResult(
            pageIndex: page,
            normalizedRect: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.04),
            matchedText: term,
            contextSnippet: "…\(term)…",
            source: .textLayer,
            term: term
        )
    }

    /// 5 results across 3 pages: p0×2, p1×0, p2×3.
    private func threePageState() -> SearchState {
        let state = SearchState()
        state.results = [
            makeResult(page: 0),
            makeResult(page: 0),
            makeResult(page: 2),
            makeResult(page: 2),
            makeResult(page: 2),
        ]
        return state
    }

    @Test("wholeDocument navigation traverses all pages")
    func wholeDocumentTraversesAll() {
        let state = threePageState()
        state.navigationScope = .wholeDocument

        state.navigateToNext(currentPageIndex: 0)
        #expect(state.currentResultIndex == 0)
        state.navigateToNext(currentPageIndex: 0)
        #expect(state.currentResultIndex == 1)
        state.navigateToNext(currentPageIndex: 0)
        #expect(state.currentResultIndex == 2) // crosses to page 2
    }
}
