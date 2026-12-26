import Foundation
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// Which typed searches the document hands to the checks because they listed
// no match, read from its run log and accounts. No searcher runs here;
// `SearchThatListedNothingRunTests` runs the whole path.

@MainActor
@Suite("Searches that listed nothing: which ones the checks ask again")
struct SearchesThatListedNothingTests {

    private typealias Kind = AppliedSearchQuery.Kind

    private static func query(_ kind: Kind, wholeWord: Bool = false) -> AppliedSearchQuery {
        var options = SearchOptions()
        options.wholeWord = wholeWord
        return AppliedSearchQuery(kind: kind, options: options)
    }

    /// Record one run on `state`. A nil ending is a replaced run, which
    /// keeps no account.
    private static func run(_ query: AppliedSearchQuery, on state: RedactionState,
                            listed: [Int] = [], ending: SearchAccount.Ending? = .completed) {
        let token = UUID()
        state.recordSearchRunOpened(token: token, query: query)
        guard let ending else { return }
        var account = SearchAccount(pageCount: 3)
        for page in listed { account.recordListed(page: page) }
        account.end(ending)
        state.recordSearchAccount(account, token: token)
    }

    private static func kinds(_ state: RedactionState) -> [Kind] { state.searchesThatListedNothing.map(\.kind) }

    @Test("A completed run with no match counts; one with a match, one stopped and one replaced do not")
    func whichRunsCount() {
        let state = RedactionState()
        Self.run(Self.query(.text("Dunmore")), on: state)
        Self.run(Self.query(.text("Delia")), on: state, listed: [1])
        Self.run(Self.query(.text("Hartwell")), on: state, ending: .stopped(page: 1))
        Self.run(Self.query(.text("Marisol")), on: state, ending: nil)
        Self.run(Self.query(.regex("[0-9]{4}")), on: state)
        #expect(Self.kinds(state) == [.text("Dunmore"), .regex("[0-9]{4}")])
    }

    @Test("A text some run listed a match for is left out, before or after and under other options")
    func shownUnderOtherOptions() {
        let state = RedactionState()
        Self.run(Self.query(.text("Dunmore"), wholeWord: true), on: state)
        Self.run(Self.query(.text("Dunmore")), on: state, listed: [0])
        Self.run(Self.query(.text("Dunmore"), wholeWord: true), on: state)
        #expect(Self.kinds(state).isEmpty)
    }

    @Test("The same text run twice is asked once, with the options it ran with last")
    func sameTextTwice() {
        let state = RedactionState()
        Self.run(Self.query(.text("Dunmore")), on: state)
        Self.run(Self.query(.text("Dunmore"), wholeWord: true), on: state)
        #expect(state.searchesThatListedNothing == [Self.query(.text("Dunmore"), wholeWord: true)])
    }

    @Test("A text typed on the way to a longer one is left out, over a replaced run too; the longer one counts")
    func typedOnTheWay() {
        let state = RedactionState()
        Self.run(Self.query(.text("Dun")), on: state)
        Self.run(Self.query(.text("Dunmo")), on: state, ending: nil)
        Self.run(Self.query(.text("Dunmore")), on: state)
        Self.run(Self.query(.multiTerm(["Fox"])), on: state)
        Self.run(Self.query(.multiTerm(["Fox", "Lane"])), on: state)
        #expect(Self.kinds(state) == [.text("Dunmore"), .multiTerm(["Fox", "Lane"])])
    }

    @Test("A text is kept when the longer one never ended, or another search stood between them")
    func notOnTheWay() {
        let state = RedactionState()
        Self.run(Self.query(.text("Dunmo")), on: state)
        Self.run(Self.query(.text("Dunmore")), on: state, ending: .stopped(page: 0))
        #expect(Self.kinds(state) == [.text("Dunmo")])
        let apart = RedactionState()
        Self.run(Self.query(.text("Dun")), on: apart)
        Self.run(Self.query(.text("Fox")), on: apart)
        Self.run(Self.query(.text("Dunmore")), on: apart)
        #expect(Self.kinds(apart) == [.text("Dun"), .text("Fox"), .text("Dunmore")])
    }

    @Test("The run's requests hold them after the applied ones, with nothing applied; a short text and a Scan are not there")
    func handedToTheRun() {
        let coord = makeLoadedCoordinator()
        let state = coord.redactionState
        Self.run(Self.query(.text("Dunmore")), on: state)
        Self.run(Self.query(.text("Jo")), on: state)
        Self.run(Self.query(.piiScan(categories: [.ssn])), on: state)
        let requests = coord.collectAppliedSearches()
        #expect(requests.map(\.record.query.kind) == [.text("Dunmore")])
        #expect(requests.first?.origin == .listedNothing)
        #expect(requests.first?.record.accountToken == nil)
        #expect(PipelineRunner.appliedTypedSearch(requests), "the progress line names the check while it reads")
    }

    // MARK: - The row

    private static func line(_ word: String, found: Int = 0, remaining: Int = 1, pages: [Int] = [0]) -> SearchRecheckQueryLine {
        SearchRecheckQueryLine(label: "\u{201C}\(word)\u{201D}", foundCount: found, foundHitCap: false,
                               appliedCount: found, remainingCount: remaining, route: .ocr, remainingPages: pages)
    }

    private static func layer(_ lines: [SearchRecheckQueryLine]) -> LayerResult {
        LayerResult(name: "Search Re-check", symbolName: "shield", status: .attention("a"),
                    shortDescription: "Short line.", detailDescription: "",
                    pageReferences: Set(lines.flatMap(\.remainingPages)).sorted(),
                    durationSeconds: 0, layer: .searchRecheck, queryLines: lines)
    }

    @Test("The row names the word and the page, and says to draw a box, not to run the search again")
    func rowWords() {
        let one = VerificationRowModel(layer: Self.layer([Self.line("Dunmore")]), perPageModes: [])
        #expect(one.caption == "Search listed no match for \u{201C}Dunmore\u{201D}, but it is readable on\u{00A0}page\u{00A0}1. "
                + "Draw a box over it and redact again.")
        #expect(one.lead.isEmpty, "the lead is not drawn as private text, so it quotes nothing")
        #expect(one.captionIsPrivacySensitive)
        let two = VerificationRowModel(layer: Self.layer([Self.line("Dunmore"), Self.line("Fox")]), perPageModes: [])
        #expect(two.caption == "Search listed no match for \u{201C}Dunmore\u{201D} and \u{201C}Fox\u{201D}, "
                + "but they are readable on\u{00A0}page\u{00A0}1. Draw a box over them and redact again.")
        #expect(two.lead.isEmpty)
    }

    @Test("Beside an applied search that still matches, each keeps its own sentence, its own pages and its remedy")
    func rowWordsBesideAnApplied() {
        let lines = [Self.line("Delia", found: 2, pages: [3]), Self.line("Dunmore", pages: [0])]
        for links in [false, true] {
            let both = VerificationRowModel(layer: Self.layer(lines), perPageModes: [], pagesOnChips: links)
            #expect(both.caption == "Search listed no match for \u{201C}Dunmore\u{201D}, but it is readable on\u{00A0}page\u{00A0}1. "
                    + "Draw a box over it and redact again. "
                    + "Your search \u{201C}Delia\u{201D} still has 1 match on\u{00A0}page\u{00A0}4.")
            #expect(both.lead == ["Run it again with Include OCR Pages on to redact the rest."])
        }
        let alone = VerificationRowModel(layer: Self.layer([lines[1]]), perPageModes: [], pagesOnChips: true)
        #expect(alone.caption == "Search listed no match for \u{201C}Dunmore\u{201D}, but it is readable. "
                + "Draw a box over it and redact again.", "beside page links that are its own, the pages are not said twice")
    }

    /// The Findings row of a report whose one check is the Search Re-check.
    private static func problemRow(_ lines: [SearchRecheckQueryLine]) throws -> (VerificationProblem, VerificationReport) {
        let report = VerificationReport(layers: [layer(lines)], overallStatus: .attention("a"), durationSeconds: 0,
                                        perPageModes: [.secureRasterization])
        let problems = VerificationProblemModel.derive(report: report, coveredPages: [], formValueCount: 0)
        try #require(problems.count == 1, "\(problems.map(\.kind))")
        return (problems[0], report)
    }

    @Test("The closed Findings row does not say \"still\" of a search that listed nothing, and its spoken label holds no word")
    func closedFindingsRow() throws {
        let rows: [([SearchRecheckQueryLine], String)] = [
            ([Self.line("Dunmore")], "1 search has a match in the PDF."),
            ([Self.line("Dunmore"), Self.line("Fox")], "2 searches have matches in the PDF."),
            ([Self.line("Delia", found: 2), Self.line("Dunmore")], "2 searches have matches in the PDF."),
            ([Self.line("Delia", found: 2)], "1 search still has matches."),
        ]
        for (lines, words) in rows {
            let (problem, report) = try Self.problemRow(lines)
            for shown in [true, false] {
                #expect(FindingRowModel.mainLine(problem, report: report, previewAvailable: shown) == words)
            }
            #expect(FindingRowModel.subLine(problem, report: report) == nil)
            #expect(!FindingRowModel.spokenLabel(problem, report: report, previewAvailable: true).contains("Dunmore"))
        }
    }

    @Test("The opened Findings row shows the check's own sentence, whole; a row of applied searches alone shows none")
    func openedFindingsRow() throws {
        let (one, report) = try Self.problemRow([Self.line("Dunmore")])
        #expect(FindingRowModel.listedNothingSentence(one, report: report)
                == "Search listed no match for \u{201C}Dunmore\u{201D}, but it is readable on\u{00A0}page\u{00A0}1. "
                + "Draw a box over it and redact again.")
        #expect(FindingRowModel.step(one, report: report, previewAvailable: true) == nil)
        let (both, mixed) = try Self.problemRow([Self.line("Delia", found: 2), Self.line("Dunmore")])
        #expect(FindingRowModel.listedNothingSentence(both, report: mixed)
                == VerificationRowModel(layer: mixed.layers[0], perPageModes: []).caption)
        #expect(FindingRowModel.step(both, report: mixed, previewAvailable: true)
                == .sentence("Run it again with Include OCR Pages on to redact the rest."))
        let (applied, alone) = try Self.problemRow([Self.line("Delia", found: 2)])
        #expect(FindingRowModel.listedNothingSentence(applied, report: alone) == nil)
    }

    @Test("The masthead asks that the row be read; beside an applied search it still says to run that one again")
    func masthead() {
        func subtitle(_ lines: [SearchRecheckQueryLine]) -> String? {
            VerificationResultsView.mastheadSubtitle(report: VerificationReport(
                layers: [Self.layer(lines)], overallStatus: .attention("a"), durationSeconds: 0,
                perPageModes: [.secureRasterization]))
        }
        #expect(subtitle([Self.line("Dunmore")]) == "Read the finding below before you share the PDF.") // LegalPhrases:safe (approved words)
        #expect(subtitle([Self.line("Delia", found: 2), Self.line("Dunmore")])
                == "Keep\u{00A0}editing and run your search again with Include OCR Pages on.")
    }
}
