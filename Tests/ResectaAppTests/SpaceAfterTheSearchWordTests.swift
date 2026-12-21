import Foundation
import RedactionEngine
import Testing
@testable import ResectaApp

// A space typed after the words of a Text search is not part of the search:
// it lists what the words alone list, on a typed page as on a scan. A space
// before or between the words is, and a pattern is run as it is typed.

@Suite("Text search: a space after the search words", .tags(.search))
@MainActor
struct SpaceAfterTheSearchWordTests {

    nonisolated static let word = "Hartwell"
    nonisolated static let spaced = ["Hartwell ", "Hartwell   ", "Hartwell\u{00A0}"]

    @Test("The search lists the word before a comma and before a space alike, and records the word alone",
          .timeLimit(.minutes(1)), arguments: spaced)
    func listsEveryPlace(typed: String) async throws {
        let coord = try ExportControls.printed(["Signed by Hartwell, clerk", "Hartwell signed again"])
        let session = SearchState()
        session.searchModeType = .text
        session.queryText = typed
        try await ExportControls.run(session, on: coord)
        #expect(session.results.count == 2, "\(session.results.map(\.contextSnippet))")
        // The record is what the checks after the export search for again.
        #expect(session.runQuery()?.kind == .text(Self.word))
        #expect(session.queryText == typed, "the field keeps what was typed")
    }

    @Test("The count shown while typing is the word's", .timeLimit(.minutes(1)), arguments: spaced)
    func previewCountsEveryPlace(typed: String) async {
        let state = SearchState(defaults: makeScratchDefaults().0)
        state.searchModeType = .text
        state.queryText = typed
        state.scheduleLivePreview(searcher: DocumentSearcher(), currentPageIndex: 0, totalPageCount: 1,
                                  pageTextProvider: { _ in "Signed by Hartwell, clerk\nHartwell signed again" }, debounce: .zero)
        await state.livePreviewTask?.value
        #expect(state.livePreview?.totalCount == 2)
    }

    @Test("Return after adding a space to the listed search starts nothing; a space before it, or in a pattern, does")
    func returnOnTheSameWords() {
        let state = SearchState(defaults: makeScratchDefaults().0)
        state.searchModeType = .text
        state.queryText = Self.word
        state.lastRunShape = state.currentRunShape
        state.hasCompletedRunSinceClear = true
        #expect(!state.returnStartsRun, "the search is listed")
        state.queryText = "Hartwell "
        #expect(!state.returnStartsRun)
        state.queryText = " Hartwell"
        #expect(state.returnStartsRun)
        state.searchModeType = .regex
        state.queryText = Self.word
        state.lastRunShape = state.currentRunShape
        state.queryText = "Hartwell "
        #expect(state.returnStartsRun)
    }

    @Test("A pattern keeps the space it ends in")
    func patternIsRunAsTyped() {
        let state = SearchState(defaults: makeScratchDefaults().0)
        state.searchModeType = .regex
        state.queryText = "Hart\\w+ "
        #expect(state.queryInFields(options: SearchOptions())?.kind == .regex("Hart\\w+ "))
    }
}
