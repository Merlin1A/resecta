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

    /// The option chips and the filters start a run for whatever the field
    /// holds. A field of spaces holds no search: the listed rows, their ticks
    /// and their record stay.
    @Test("A field that holds only spaces starts no run, and keeps what is listed", .timeLimit(.minutes(1)))
    func onlySpacesStartNoRun() async throws {
        let coord = try ExportControls.printed(["Signed by Hartwell, clerk", "Hartwell signed again"])
        let session = SearchState()
        session.searchModeType = .text
        session.queryText = Self.word
        try await ExportControls.run(session, on: coord)
        session.toggleSelectAll()
        let listed = session.results, run = session.runToken
        try #require(listed.count == 2)
        let terms = FileManager.default.temporaryDirectory.appendingPathComponent("only-spaces-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: terms) }
        session.queryText = "   "
        SearchRun(searchState: session, redactionState: coord.redactionState, documentState: coord.documentState,
                  toastManager: ToastQueueManager(), settingsState: coord.settingsState,
                  userTermsStore: UserTermsStore(fileURL: terms, legacyDefaults: makeScratchDefaults().0),
                  searcher: DocumentSearcher(), messageLayerID: nil).trigger()
        // Long enough for a run on this one page to begin and replace the list.
        try await Task.sleep(for: .seconds(1))
        #expect(session.runToken == run, "no run began")
        #expect(session.results == listed)
        #expect(session.runQuery()?.kind == .text(Self.word))
    }

    @Test("A pattern keeps the space it ends in")
    func patternIsRunAsTyped() {
        let state = SearchState(defaults: makeScratchDefaults().0)
        state.searchModeType = .regex
        state.queryText = "Hart\\w+ "
        #expect(state.queryInFields(options: SearchOptions())?.kind == .regex("Hart\\w+ "))
    }
}
