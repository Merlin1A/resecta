import Foundation
import Testing
@testable import ResectaApp
@testable import RedactionEngine

// The stop at Redact as a refusal: its place in the one order, how it is
// shown, the answered set, and the hold: it is not returned until the
// stop's sheet is drawn.

@MainActor
@Suite("Redact stop: the refusal")
struct RedactStopRefusalTests {

    typealias Refusal = DocumentState.RedactRefusal

    /// A page the stop names, for the cases that need one.
    static let somePages: Set<RedactStop.Page> = [RedactStop.Page(page: 2, reason: .line(.recognitionOff))]

    /// A state with one closed Text run over 3 pages: pages 0 and 1 read
    /// from their own text, page 2 with recognition off.
    static func stateWithOneRun(_ state: RedactionState = RedactionState()) -> RedactionState {
        let token = UUID()
        state.recordSearchRunOpened(token: token, query: AppliedSearchQuery(kind: .text("Delia"), options: SearchOptions()))
        var account = SearchAccount(pageCount: 3)
        account.record(PageSearchCoverage(pageIndex: 0, route: .textLayer))
        account.record(PageSearchCoverage(pageIndex: 1, route: .textLayer))
        account.recordRecognitionOff(page: 2)
        account.end(.completed)
        state.recordSearchAccount(account, token: token)
        return state
    }

    @Test("The stop is returned: its sheet is drawn")
    func returned() {
        #expect(DocumentState.pagesNotReadReturned)
    }

    /// A loaded document with one closed run that left page 2 unread, and a box drawn by hand.
    static func stoppedDocument() -> PipelineCoordinator {
        let coordinator = makeLoadedCoordinator()
        _ = stateWithOneRun(coordinator.redactionState)
        coordinator.redactionState.regions[0] = [
            RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4), source: .manual)
        ]
        return coordinator
    }

    /// The four routes into a run, each by its view's own steps in order.
    enum Caller: String, CaseIterable, Sendable, CustomStringConvertible {
        case toolbar, restart, outputMissing, outputReclaimed
        var description: String { rawValue }
    }

    static func enter(_ caller: Caller, _ coordinator: PipelineCoordinator) {
        let documentState = coordinator.documentState, redactionState = coordinator.redactionState
        switch caller {
        case .toolbar:
            _ = DocumentEditorView.redactTapRoute(documentState: documentState, redactionState: redactionState)
            coordinator.runFullPipeline(documentOverride: nil)
        case .restart:
            coordinator.runFullPipeline(documentOverride: nil)
        case .outputMissing, .outputReclaimed:
            DocumentEditorView.prepareForPurgeRerun(documentState: documentState, redactionState: redactionState)
            coordinator.runFullPipeline(documentOverride: nil)
        }
    }

    @Test("Each of the four callers, with a page not read and not answered, starts no run, and the sheet is presented", arguments: Caller.allCases)
    func eachCallerIsRefused(_ caller: Caller) {
        let coordinator = Self.stoppedDocument()
        let documentState = coordinator.documentState
        Self.enter(caller, coordinator)
        #expect(documentState.activePipelineTask == nil, "no run")
        #expect(documentState.phaseKind == .editing)
        #expect(documentState.redactRefusalAwaitingAnswer == .pagesNotRead(Self.somePages))
        let stopUp = DocumentEditorView.sheetSlotShowsStop(
            stopAwaitsAnswer: DocumentEditorView.stopAwaitsAnswer(documentState), phaseKind: documentState.phaseKind)
        #expect(DocumentEditorView.slotItem(stopUp: stopUp, activeSearch: coordinator.redactionState.activeSearch,
                                            mayPresentSearch: true, boxWalk: nil, rationale: nil)?.id == "before-redact")
    }

    @Test("Every caller enters the funnel, and only the funnel starts the run (source pin)")
    func callersEnterTheFunnel() throws {
        let callers = [
            "Sources/ResectaApp/Views/DocumentEditorToolbar.swift",
            "Sources/ResectaApp/Views/DocumentEditorView+ResumeBanner.swift",
            "Sources/ResectaApp/Views/DocumentEditorView.swift",
            "Sources/ResectaApp/Views/DocumentEditorView+ScenePhase.swift",
        ]
        for path in callers {
            let text = try BeforeYouRedactSheetTests.source(path)
            #expect(text.components(separatedBy: "coordinator.runFullPipeline(documentOverride:").count == 2, "\(path) enters once")
        }
        let root = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
        var starts: [String] = []
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            let calls = text.components(separatedBy: "startFullPipeline(documentOverride:").count - 1
            let defined = text.components(separatedBy: "func startFullPipeline(documentOverride:").count - 1
            for _ in 0..<(calls - defined) { starts.append(file.lastPathComponent) }
        }
        #expect(starts == ["PipelineCoordinator.swift"], "one start, from the funnel")
        let funnel = try BeforeYouRedactSheetTests.source("Sources/ResectaApp/State/PipelineCoordinator.swift")
        let body = try BeforeYouRedactSheetTests.body(of: "func runFullPipeline(documentOverride: PipelineMode?) {", in: funnel)
        let refusal = try #require(body.range(
            of: "if let refusal = documentState.redactRefusal(with: redactionState, planShown: planShown(under: runSettings)) {"))
        let start = try #require(body.range(of: "startFullPipeline(documentOverride: documentOverride)"))
        #expect(refusal.upperBound < start.lowerBound)
    }

    @Test("The screen test's seed: a closed run that names every page as not searched with recognition off")
    func theSeedNamesEveryPage() {
        let state = RedactionState()
        DebugSeedOptions.recordRunWithRecognitionOff(pageCount: 3, in: state)
        #expect(RedactStop.namedPages(runs: state.closedSearchRuns, answered: state.redactStopAnswered)
                == Set((0..<3).map { RedactStop.Page(page: $0, reason: .line(.recognitionOff)) }))
    }

    @Test("Two cases in turn: the first sheet; after its answer the second; the run starts only after both")
    func twoCasesInTurn() {
        let coordinator = Self.stoppedDocument()
        let documentState = coordinator.documentState, redactionState = coordinator.redactionState
        coordinator.runFullPipeline(documentOverride: nil)
        #expect(documentState.redactRefusalAwaitingAnswer == .pagesNotRead(Self.somePages))
        // The stand-in second case: another search, closed while the first sheet is up, leaves another page unread.
        let token = UUID()
        redactionState.recordSearchRunOpened(token: token, query: AppliedSearchQuery(kind: .text("Rourke"), options: SearchOptions()))
        var account = SearchAccount(pageCount: 3)
        account.record(PageSearchCoverage(pageIndex: 0, route: .textLayer))
        account.recordRecognitionOff(page: 1)
        account.record(PageSearchCoverage(pageIndex: 2, route: .textLayer))
        account.end(.completed)
        redactionState.recordSearchAccount(account, token: token)
        coordinator.answerPagesNotReadAndRun(documentOverride: nil)
        #expect(documentState.activePipelineTask == nil, "no run after the first answer")
        #expect(documentState.redactRefusalAwaitingAnswer == .pagesNotRead([RedactStop.Page(page: 1, reason: .line(.recognitionOff))]))
        coordinator.answerPagesNotReadAndRun(documentOverride: nil)
        #expect(documentState.redactRefusalAwaitingAnswer == nil)
        #expect(documentState.activePipelineTask != nil, "the run starts after both")
        documentState.cancelActivePipeline(redactionState: redactionState)
    }

    @Test("A search still reading when Redact is entered is stopped first, so the stop names the pages it did not reach; under a notice it reads on")
    func aReadingSearchIsStoppedFirst() {
        #expect(PipelineCoordinator.stopsReadingSearchFirst(refusal: nil, searching: true))
        #expect(PipelineCoordinator.stopsReadingSearchFirst(refusal: .pagesNotRead(Self.somePages), searching: true))
        #expect(!PipelineCoordinator.stopsReadingSearchFirst(refusal: .noRegions, searching: true))
        #expect(!PipelineCoordinator.stopsReadingSearchFirst(refusal: .selectedMatches, searching: true))
        #expect(!PipelineCoordinator.stopsReadingSearchFirst(refusal: .busy, searching: true))
        #expect(!PipelineCoordinator.stopsReadingSearchFirst(refusal: nil, searching: false))
        // A search of 3 pages with page 1 read and page 2 in hand, and a box drawn.
        let coordinator = makeLoadedCoordinator()
        let state = coordinator.redactionState
        state.regions[0] = [RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4), source: .manual)]
        let search = SearchState()
        search.queryText = "Delia"
        search.accountOpenedSink = { [weak state] token, query in state?.recordSearchRunOpened(token: token, query: query) }
        search.accountClosedSink = { [weak state] token, account in state?.recordSearchAccount(account, token: token) }
        search.beginAccount(run: 1, pageCount: 3)
        search.recordCoverage(PageSearchCoverage(pageIndex: 0, route: .textLayer), run: 1)
        search.currentSearchPage = 2
        search.isSearching = true
        state.activeSearch = search
        coordinator.runFullPipeline(documentOverride: nil)
        #expect(!search.isSearching, "stopped")
        #expect(coordinator.documentState.activePipelineTask == nil, "no run")
        guard case .pagesNotRead(let pages)? = coordinator.documentState.redactRefusalAwaitingAnswer else {
            Issue.record("the stop was not shown")
            return
        }
        #expect(pages.contains(RedactStop.Page(page: 2, reason: .line(.notReached))), "the page it did not reach is named")
        // No box: the notice, and the search reads on.
        let other = makeLoadedCoordinator()
        let reading = SearchState()
        reading.isSearching = true
        other.redactionState.activeSearch = reading
        other.runFullPipeline(documentOverride: nil)
        #expect(reading.isSearching)
        #expect(other.documentState.redactRefusalAwaitingAnswer == nil)
    }

    @Test("Selected matches waiting or not, against the pages to name: the stop only when pages are unanswered, never ahead of the selections")
    func table() {
        // The pages to name: none; small pictures only; some, not answered;
        // some, all answered; some answered and one new. Only the third and
        // fifth leave a page to name.
        let pagesToName = [false, false, true, false, true]
        var rows = 0
        for waiting in [false, true] {
            for (index, unanswered) in pagesToName.enumerated() {
                let refusal = DocumentState.refusal(unappliedSelections: waiting, unpaintable: nil, hasRegions: true, canStart: true,
                                                    pagesToName: unanswered ? Self.somePages : [])
                let expected: Refusal? = waiting ? .selectedMatches : unanswered ? .pagesNotRead(Self.somePages) : nil
                #expect(refusal == expected, "row \(rows): waiting \(waiting), pages \(index)")
                rows += 1
            }
        }
        #expect(rows == 10)
    }

    @Test("No regions, and a page not read: the notice, and no sheet; a run that cannot start comes first too")
    func noRegionsWins() {
        #expect(DocumentState.refusal(unappliedSelections: false, unpaintable: nil, hasRegions: false, canStart: true, pagesToName: Self.somePages) == .noRegions)
        #expect(DocumentState.refusal(unappliedSelections: false, unpaintable: nil, hasRegions: true, canStart: false, pagesToName: Self.somePages) == .busy)
    }

    @Test("Boxes the run cannot paint refuse behind the selected matches and ahead of no regions, a run that cannot start and the stop")
    func unpaintableInTheOrder() {
        let thin = Refusal.regionsCannotBePainted(count: 1, pages: [0], reason: .tooThinToPaint)
        let offPage = Refusal.regionsCannotBePainted(count: 2, pages: [1, 4], reason: .offThePage)
        for unpaintable in [thin, offPage] {
            #expect(DocumentState.refusal(unappliedSelections: true, unpaintable: unpaintable, hasRegions: true, canStart: true,
                                          pagesToName: Self.somePages) == .selectedMatches)
            #expect(DocumentState.refusal(unappliedSelections: false, unpaintable: unpaintable, hasRegions: false, canStart: true,
                                          pagesToName: []) == unpaintable)
            #expect(DocumentState.refusal(unappliedSelections: false, unpaintable: unpaintable, hasRegions: true, canStart: false,
                                          pagesToName: []) == unpaintable)
            #expect(DocumentState.refusal(unappliedSelections: false, unpaintable: unpaintable, hasRegions: true, canStart: true,
                                          pagesToName: Self.somePages) == unpaintable)
            #expect(unpaintable.presentation == .notice)
        }
    }

    @Test("The stop is a sheet that needs an answer, with no notice and no hint; the others stay notices")
    func presentation() {
        let stop = Refusal.pagesNotRead(Self.somePages)
        #expect(stop.presentation == .sheet)
        #expect(stop.message == nil && stop.hint.isEmpty)
        for refusal in [Refusal.selectedMatches, .noRegions, .busy] { #expect(refusal.presentation == .notice) }
    }

    @Test("Redact Anyway answers every page the stop names, by page and reason; the tap then runs")
    func answering() {
        let state = RedactionState()
        let token = UUID()
        state.recordSearchRunOpened(token: token, query: AppliedSearchQuery(kind: .text("Delia"), options: SearchOptions()))
        var account = SearchAccount(pageCount: 3)
        account.record(PageSearchCoverage(pageIndex: 0, route: .textLayer))
        account.record(PageSearchCoverage(pageIndex: 1, route: .textLayer))
        account.recordRecognitionOff(page: 2)
        account.end(.completed)
        state.recordSearchAccount(account, token: token)
        #expect(RedactStop.stops(runs: state.closedSearchRuns, answered: state.redactStopAnswered))
        state.answerRedactStop(RedactStop.namedPages(runs: state.closedSearchRuns, answered: state.redactStopAnswered))
        #expect(state.redactStopAnswered == [RedactStop.Page(page: 2, reason: .line(.recognitionOff))])
        #expect(!RedactStop.stops(runs: state.closedSearchRuns, answered: state.redactStopAnswered))
    }

    @Test("Redact Anyway answers the pages the sheet named, and not a page that became unread after it was shown")
    func answersWhatWasShown() {
        let state = Self.stateWithOneRun()
        let shown = RedactStop.namedPages(runs: state.closedSearchRuns, answered: state.redactStopAnswered)
        #expect(shown == Self.somePages)
        // A second run closes while the sheet is up, leaving page 1 unread.
        let token = UUID()
        state.recordSearchRunOpened(token: token, query: AppliedSearchQuery(kind: .text("Moss"), options: SearchOptions()))
        var account = SearchAccount(pageCount: 3)
        account.record(PageSearchCoverage(pageIndex: 0, route: .textLayer))
        account.recordRecognitionOff(page: 1)
        account.record(PageSearchCoverage(pageIndex: 2, route: .textLayer))
        account.end(.completed)
        state.recordSearchAccount(account, token: token)
        state.answerRedactStop(shown)
        #expect(state.redactStopAnswered == Self.somePages)
        #expect(RedactStop.namedPages(runs: state.closedSearchRuns, answered: state.redactStopAnswered)
            == [RedactStop.Page(page: 1, reason: .line(.recognitionOff))])
    }

    @Test("Answers last while the document is open, and are cleared when it closes or another opens")
    func answersLastWhileOpen() {
        for close in [{ (state: RedactionState) in state.clearAll() }, { (state: RedactionState) in state.clearForNewDocument() }] {
            let state = Self.stateWithOneRun()
            state.answerRedactStop(Self.somePages)
            #expect(!RedactStop.stops(runs: state.closedSearchRuns, answered: state.redactStopAnswered))
            #expect(state.redactStopAnswered == Self.somePages)
            close(state)
            #expect(state.redactStopAnswered.isEmpty)
        }
    }
}
