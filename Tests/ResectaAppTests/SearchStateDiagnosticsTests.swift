import Testing
import Foundation
import RedactionEngine
@testable import ResectaApp

// SearchState session-scoped diagnostic fields.

@Suite("SearchState diagnostics", .tags(.search))
@MainActor
struct SearchStateDiagnosticsTests {

    @Test("setDoctypeExplanation stores and clear() resets")
    func setAndClearDoctypeExplanation() {
        let state = SearchState()
        let explanation = DoctypeExplanation(
            primary: .medical,
            primaryProbability: 0.82,
            topProbabilities: [(.medical, 0.82), (.generic, 0.12), (.court, 0.03)],
            keywordContributors: [],
            structuralBonuses: []
        )
        state.setDoctypeExplanation(explanation)
        #expect(state.lastDoctypeExplanation?.primary == .medical)

        state.clear()
        #expect(state.lastDoctypeExplanation == nil)
    }

    @Test("markScanCompleted raises the completed-Scan mark and clearResults() lowers it")
    func markAndClearCompletedScan() {
        let state = SearchState()
        #expect(state.scanCompletedSinceClear == false)
        state.markScanCompleted()
        #expect(state.scanCompletedSinceClear == true)

        state.clearResults()
        #expect(state.scanCompletedSinceClear == false)
    }
}
