import Testing
import Foundation
import RedactionEngine
@testable import ResectaApp

// SearchState session-scoped diagnostic fields.

@Suite("SearchState diagnostics", .tags(.search))
@MainActor
struct SearchStateDiagnosticsTests {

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
