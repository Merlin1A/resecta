import Testing
import Foundation
@testable import RedactionEngine
@testable import ResectaApp

// The run's account in the notice place: each of its lines in its row's
// words, the folded row and its two counts, the quiet line, the line at the
// foot of the list for matches the filters hide, and the held lines. Pages
// in sentences are one-based; indices are zero-based. Expected values are
// written out, never derived from the code under test.

@MainActor
@Suite("Search notice place: the account's lines")
struct SearchNoticeAccountLinesTests {

    typealias Place = SearchNoticePlace
    typealias L = SearchStatement.Line
    typealias Facts = AccountOfWhatWasRead.Facts

    static func one(_ line: L, ending: SearchAccount.Ending? = nil, pageCount: Int = 0,
                    interface: SearchInterface = .search) -> SearchNoticeLine? {
        Place.accountLine(line, ending: ending, pageCount: pageCount, interface: interface)
    }

    @Test("Each line of the account is its row's sentence, for one page and for more")
    func adapterTable() {
        let rows: [(L, String, String)] = [
            (L(reason: .couldNotBeOpened, pages: [11]), "unopenedNotice",
             "Page 12 could not be opened, so it was not searched."),
            (L(reason: .couldNotBeOpened, pages: [13, 11]), "unopenedNotice",
             "Pages 12 and 14 could not be opened, so they were not searched."),
            (L(reason: .recognitionFailed, pages: [11]), "recognitionFailedNotice",
             "Text recognition could not read page 12, so it was not searched."),
            (L(reason: .recognitionFailed, pages: [11, 13]), "recognitionFailedNotice",
             "Text recognition could not read pages 12 and 14, so they were not searched."),
            (L(reason: .recognitionFoundNoText, pages: [2]), "noTextFoundNotice",
             "Text recognition found no text on page 3, but the page may not be blank. Check it by eye."),
            (L(reason: .recognitionFoundNoText, pages: [2, 6]), "noTextFoundNotice",
             "Text recognition found no text on pages 3 and 7, but the pages may not be blank. Check them by eye."),
            (L(reason: .tooLarge, pages: [6]), "ocrSkipBanner",
             "Page 7 was too large to scan for text \u{2014} image content there was not searched."),
            (L(reason: .recognitionOff, pages: [2]), "recognitionOffNotice",
             "Page 3 has little or no typed text and was not searched, because Include OCR Pages was off."),
            (L(reason: .recognitionOff, pages: [2, 4, 8]), "recognitionOffNotice",
             "Pages 3, 5, and 9 have little or no typed text and were not searched, because Include OCR Pages was off."),
            (L(reason: .picturesNotRead(.recognitionOff), pages: [1]), "picturesNotReadNotice",
             "The pictures on page 2 were not searched, because Include OCR Pages was off."),
            (L(reason: .picturesNotRead(.recognitionOff), pages: [1, 3]), "picturesNotReadNotice",
             "The pictures on pages 2 and 4 were not searched, because Include OCR Pages was off."),
            (L(reason: .picturesNotRead(.recognitionFailed), pages: [11]), "picturesNotReadNotice",
             "Text recognition could not read the pictures on page 12, so they were not searched."),
            (L(reason: .picturesNotRead(.recognitionFailed), pages: [11, 13]), "picturesNotReadNotice",
             "Text recognition could not read the pictures on pages 12 and 14, so they were not searched."),
            (L(reason: .picturesNotRead(.recognitionFoundNoText), pages: [2]), "picturesNotReadNotice",
             "Text recognition found no text in the pictures on page 3, but they may not be blank. Check them by eye."),
            (L(reason: .picturesNotRead(.recognitionFoundNoText), pages: [2, 6]), "picturesNotReadNotice",
             "Text recognition found no text in the pictures on pages 3 and 7, but they may not be blank. Check them by eye."),
            (L(reason: .picturesNotRead(.tooLarge), pages: [6]), "picturesNotReadNotice",
             "The pictures on page 7 were not searched, because the page was too large to scan for text."),
            (L(reason: .picturesNotRead(.tooLarge), pages: [6, 8]), "picturesNotReadNotice",
             "The pictures on pages 7 and 9 were not searched, because the pages were too large to scan for text."),
            (L(reason: .picturesNotRead(.notReported), pages: [1]), "picturesNotReadNotice",
             "The pictures on page 2 were not read. Check it by eye."),
            (L(reason: .patternTimedOut, pages: [2, 4]), "regexTimeoutNotice",
             "The active regex pattern timed out on pages 3 and 5. Results may be incomplete."),
            (L(reason: .noReport, pages: [4]), "noReportNotice",
             "Page 5 has no record of being searched. Check it by eye."),
        ]
        #expect(rows.count == 20)
        for (line, identifier, sentence) in rows {
            let made = Self.one(line)
            #expect(made?.identifier == identifier, "\(line.reason)")
            #expect(made?.sentence == sentence, "\(line.reason)")
            #expect(made?.pages == line.pages.sorted(), "\(line.reason)")
            #expect(made?.kind == .notSearched)
        }
        #expect(Self.one(L(reason: .couldNotBeOpened, pages: [])) == nil)
    }

    @Test("A stopped run's line names its stop page and the pages after it, in Search and in Scan")
    func stoppedWords() {
        let rows: [(L, Int, SearchInterface, String, String)] = [
            (L(reason: .notReached, pages: Array(40..<120), stopPage: 39), 120, .search, "searchStoppedNotice",
             "Search stopped at page 40 of 120, which it searched in part. The 80 pages after it were not searched."),
            (L(reason: .notReached, pages: Array(40..<120), stopPage: 39), 120, .scan, "searchStoppedNotice",
             "Scan stopped at page 40 of 120, which it scanned in part. The 80 pages after it were not scanned."),
            (L(reason: .notReached, pages: [40], stopPage: 39), 41, .search, "searchStoppedNotice",
             "Search stopped at page 40 of 41, which it searched in part. The page after it was not searched."),
            (L(reason: .notReached, pages: [40], stopPage: 39), 41, .scan, "searchStoppedNotice",
             "Scan stopped at page 40 of 41, which it scanned in part. The page after it was not scanned."),
            (L(reason: .notReached, pages: [], stopPage: 40), 41, .search, "searchStoppedNotice",
             "Search stopped at page 41 of 41, which it searched in part."),
            (L(reason: .notReached, pages: Array(40..<120), stopPage: 39, atResultLimit: true), 120, .search,
             "resultLimitNotice",
             "Showing first 1,000 results. Search stopped at page 40 of 120, which it searched in part. "
                + "The 80 pages after it were not searched. Refine your search for more specific matches."),
        ]
        #expect(rows.count == 6)
        for (line, count, interface, identifier, sentence) in rows {
            let ending: SearchAccount.Ending = line.atResultLimit
                ? .stoppedAtResultLimit(page: line.stopPage ?? 0) : .stopped(page: line.stopPage ?? 0)
            let made = Self.one(line, ending: ending, pageCount: count, interface: interface)
            #expect(made?.identifier == identifier)
            #expect(made?.sentence == sentence)
            #expect(made?.pages == [line.stopPage ?? -1], "the chip is the stop page")
        }
    }

    @Test("The folded row's words, by its two counts")
    func foldTable() {
        let rows: [(Int, Int, String?)] = [
            (0, 0, nil),
            (0, 1, "1 page was searched only in part."),
            (0, 4, "4 pages were searched only in part."),
            (1, 0, "1 page was not searched."),
            (80, 0, "80 pages were not searched."),
            (1, 4, "1 page was not searched; 4 only in part."),
            (80, 4, "80 pages were not searched; 4 only in part."),
            (1200, 1, "1,200 pages were not searched; 1 only in part."),
        ]
        #expect(rows.count == 8)
        for (notRead, partly, sentence) in rows {
            #expect(SearchStatement.foldedSentence(notRead: notRead, partlyRead: partly) == sentence)
        }
        #expect(SearchStatement.foldedHint == "Show the pages")
    }

    @Test("Two lines or more of pages not searched fold into one row that opens the details; one line does not")
    func folds() {
        let limit = SearchAccount.Ending.stoppedAtResultLimit(page: 39)
        let unopened = Self.one(L(reason: .couldNotBeOpened, pages: [11]))!
        let timedOut = Self.one(L(reason: .patternTimedOut, pages: [2, 11]))!
        let stop = Self.one(L(reason: .notReached, pages: Array(40..<120), stopPage: 39, atResultLimit: true),
                            ending: limit, pageCount: 120)!
        let quiet = Place.quietLine(count: 38)!
        // Not read: 12 and pages 41 to 120 (81); in part: 3 and 40 (12 is counted once, as not read).
        let placed = Place.placeLines([unopened, timedOut, stop, quiet])
        #expect(placed.map(\.identifier) == ["notSearchedSummary"])
        #expect(placed.first?.sentence == "81 pages were not searched; 2 only in part.")
        #expect(placed.first?.kind == .folded)
        #expect(Place.placeLines([unopened, quiet]).map(\.identifier) == ["unopenedNotice"])
        let occupant = Place.occupant(lines: placed, isHeld: false, limit: 500, wholeHeight: 40, twoLineHeight: 40,
                                      personFolded: false)
        #expect(occupant?.control == .opensDetails, "the folded row opens the details even when it fits")
        #expect(occupant?.text == "81 pages were not searched; 2 only in part.")
        #expect(Place.stripMarkLabel([unopened, timedOut, stop]) == "81 pages were not searched; 2 only in part.")
        // The details still list every line, whole.
        let details = Place.detailsContent([unopened, timedOut, stop, quiet])
        #expect(details.notSearched.sections.first?.rows.map(\.sentence)
                == [unopened.sentence, timedOut.sentence, stop.sentence])
    }

    @Test("The fold's two counts are the account's pages that stop Redact")
    func foldCountsAreThePagesThatStopRedact() {
        let pages: [Facts] = [[.ownText], [.recognised], [.ownText, .smallPictures], [.ownText, .patternTimedOut],
                              [.recognitionOff], [], [.ownText], [.ownText, .patternTimedOut], [.recognitionOff], [],
                              [.ownText], [.ownText]]
        let endings: [SearchAccount.Ending] = [.completed, .stopped(page: 7), .stoppedAtResultLimit(page: 9)]
        for ending in endings {
            var account = SearchAccount(pageCount: pages.count)
            for (page, facts) in pages.enumerated() { account.record(facts, forPage: page) }
            account.end(ending)
            let statement = SearchStatement.statement(mode: .text, hasResults: true, account: account, hiddenCount: 0)
            let parts = statement.lines.map(SearchStatement.foldPages)
            let notRead = parts.reduce(into: Set<Int>()) { $0.formUnion($1.notRead) }
            let partly = parts.reduce(into: Set<Int>()) { $0.formUnion($1.partlyRead) }.subtracting(notRead)
            #expect(notRead.union(partly) == Set(account.pagesThatStopRedact), "\(ending)")
            let counts = SearchStatement.foldCounts(notRead: parts.map(\.notRead), partlyRead: parts.map(\.partlyRead))
            #expect(counts.notRead + counts.partlyRead == account.pagesThatStopRedact.count, "\(ending)")
        }
    }

    @Test("Small pictures are a quiet line: alone it stands in the place; with a notice it is the details' last entry")
    func quietLine() {
        #expect(Place.quietLine(count: 38)?.sentence
                == "Small pictures on 38 pages, such as logos and stamps, were not searched. "
                + "A name inside a logo or stamp is not found.")
        #expect(Place.quietLine(count: 1)?.sentence == "Small pictures on 1 page, such as logos and stamps, were not searched.")
        #expect(Place.quietLine(count: 0) == nil)
        let quiet = Place.quietLine(count: 38)!
        let tooLarge = Self.one(L(reason: .tooLarge, pages: [6]))!
        // Alone: no notice, and the place draws the quiet line; no mark, nothing spoken.
        #expect(Place.placeLines([quiet]).isEmpty)
        #expect(Place.quiet([quiet]) == quiet)
        #expect(Place.stripMarkLabel([quiet]) == nil)
        // Never ranked above a notice.
        #expect(Place.shownLines(run: [quiet, tooLarge], held: [], isSearching: false, degraded: nil).map(\.identifier)
                == ["ocrSkipBanner", "smallPicturesLine"])
        #expect(Place.placeLines([tooLarge, quiet]).map(\.identifier) == ["ocrSkipBanner"])
        // With a notice: the details' first list ends with it.
        let details = Place.detailsContent([tooLarge, quiet])
        #expect(details.notSearched.smallPicturesLine == quiet.sentence)
        #expect(details.others.sections.isEmpty)
        // The run's lines put it last.
        var facts = Place.Facts(widenedPages: [0])
        facts.statement = SearchStatement.Statement(headline: nil, lines: [], quietCount: 38, hiddenCount: nil)
        #expect(Place.runLines(facts).map(\.identifier) == ["widenedBoxBanner", "smallPicturesLine"])
    }

    @Test("Matches the filters hide are said at the foot of the list, with how many of them are selected")
    func hiddenLineWords() {
        let rows: [(Int, Int, String?)] = [
            (0, 0, nil),
            (4, 0, "4 matches are hidden by filters."),
            (4, 3, "4 matches are hidden by filters. 3 of them are selected and will be boxed when you apply."),
            (4, 1, "4 matches are hidden by filters. 1 of them is selected and will be boxed when you apply."),
            (1, 0, "1 match is hidden by filters."),
            (1, 1, "1 match is hidden by filters. It is selected and will be boxed when you apply."),
            (1200, 0, "1,200 matches are hidden by filters."),
        ]
        #expect(rows.count == 7)
        for (hidden, selected, sentence) in rows {
            #expect(SearchResultsSection.hiddenLine(hidden: hidden, hiddenSelected: selected, listed: 2) == sentence)
        }
    }

    @Test("When the filters hide every match the foot line is not drawn: the filtered-out view stands alone, with one Show All")
    func hiddenLineNotUnderTheFilteredOutView() throws {
        #expect(SearchResultsSection.hiddenLine(hidden: 4, hiddenSelected: 0, listed: 0) == nil)
        #expect(SearchResultsSection.hiddenLine(hidden: 4, hiddenSelected: 3, listed: 0) == nil)
        #expect(SearchResultsSection.hiddenLine(hidden: 1, hiddenSelected: 1, listed: 0) == nil)
        #expect(SearchResultsSection.hiddenLine(hidden: 4, hiddenSelected: 0, listed: 1) == "4 matches are hidden by filters.")
        // The list passes what it lists, the same count the filtered-out view is drawn on.
        let section = try SearchNoticePlaceTests.source("Sources/ResectaApp/Views/Search/SearchResultsSection.swift")
        #expect(section.contains("listed: searchState.filteredCount) {\n                    filteredFootLine(line)"))
        #expect(section.contains("} else if searchState.filteredCount == 0 && !searchState.results.isEmpty && !searchState.isSearching {\n                    filteredOutState"))
    }

    @Test("The filtered line is the list's last row, not in the place above it")
    func hiddenLineAtTheFoot() throws {
        let section = try SearchNoticePlaceTests.source("Sources/ResectaApp/Views/Search/SearchResultsSection.swift")
        let list = try #require(section.range(of: "let inner = List {"))
        let style = try #require(section.range(of: ".listStyle(.plain)", range: list.upperBound..<section.endIndex))
        let body = section[list.upperBound..<style.lowerBound]
        let foot = try #require(body.range(of: "filteredFootLine(line)"))
        #expect(body[foot.upperBound...].contains("ForEach") == false, "nothing is listed after it")
        let chrome = try #require(section.components(separatedBy: "private var sectionTopChrome: some View {").last)
        #expect(!chrome.prefix(800).contains("filteredFootLine"))
        #expect(section.contains("Button(SearchEmptyStateCopy.showAllButton) {\n                Self.showAll(on: searchState)"))
    }

    @Test("While a search runs the held lines fold as they did")
    func heldFolds() {
        let held = [Self.one(L(reason: .couldNotBeOpened, pages: [11]))!,
                    Self.one(L(reason: .recognitionFailed, pages: [13]))!]
        let shown = Place.shownLines(run: [], held: held, isSearching: true, degraded: nil)
        #expect(Place.placeLines(shown).map(\.sentence) == ["2 pages were not searched."])
        let state = SearchState()
        #expect(state.notices.heldForNextRun(lines: held, wasSearching: false).held == held)
    }

    @Test("The folded row speaks its tap")
    func foldedHintIsPassed() throws {
        let view = try SearchNoticePlaceTests.source("Sources/ResectaApp/Views/Search/SearchNoticePlaceView.swift")
        #expect(view.contains("hint: occupant.line.kind == .folded ? SearchStatement.foldedHint : nil"))
        let notice = try SearchNoticePlaceTests.source("Sources/ResectaApp/Views/Messages/SheetNoticeView.swift")
        #expect(notice.contains(".accessibilityHint(hint ?? \"\")"))
    }

    @Test("The place reads the last closed account, never the one a run still holds open")
    func factsReadTheClosedAccount() {
        var closed = SearchAccount(pageCount: 8)
        closed.record([.ownText], forPage: 0)
        closed.end(.completed)
        var open = SearchAccount(pageCount: 8)
        for page in 0..<8 { open.record([.recognitionOff], forPage: page) }
        let state = SearchState()
        state.lastAccount = closed
        state.accountInHand = open
        // Pages 2 to 8 of the closed account had no report.
        #expect(Place.runLines(state.noticeFacts).map(\.identifier) == ["noReportNotice"])
        state.lastAccount = nil
        #expect(Place.runLines(state.noticeFacts).isEmpty)
    }

    @Test("A page the searcher reports too large to scan shows the skipped-pages line, through the run's account")
    func tooLargeReportReachesThePlace() {
        let state = SearchState()
        state.beginAccount(run: 4, pageCount: 3)
        state.recordCoverage(PageSearchCoverage(pageIndex: 0, route: .textLayer), run: 4)
        state.recordCoverage(PageSearchCoverage(pageIndex: 1, route: .ocrSkippedOversize), run: 4)
        state.recordCoverage(PageSearchCoverage(pageIndex: 2, route: .textLayer), run: 4)
        state.closeAccount(.completed, run: 4)
        let lines = Place.runLines(state.noticeFacts)
        #expect(lines.map(\.identifier) == ["ocrSkipBanner"])
        #expect(lines.map(\.sentence) == ["Page 2 was too large to scan for text \u{2014} image content there was not searched."])
        #expect(lines.map(\.pages) == [[1]])
    }

    @Test("A page with its own text whose pictures were too large to scan shows the pictures line")
    func tooLargePicturesOnATextPage() {
        let state = SearchState()
        state.beginAccount(run: 2, pageCount: 2)
        state.recordCoverage(PageSearchCoverage(pageIndex: 0, route: .textLayer), run: 2)
        state.recordCoverage(PageSearchCoverage(pageIndex: 1, route: .textLayer, pictures: .required), run: 2)
        state.recordCoverage(PageSearchCoverage(pageIndex: 1, route: .ocrSkippedOversize), run: 2)
        state.closeAccount(.completed, run: 2)
        let lines = Place.runLines(state.noticeFacts)
        #expect(lines.map(\.identifier) == ["picturesNotReadNotice"])
        #expect(lines.map(\.sentence)
                == ["The pictures on page 2 were not searched, because the page was too large to scan for text."])
    }

    @Test("The skipped-page hook gives its page the too-large report alone, in the run's account")
    func skippedPageHookFeedsTheAccount() throws {
        let text = PageSearchCoverage(pageIndex: 0, route: .textLayer)
        let other = PageSearchCoverage(pageIndex: 1, route: .textLayer)
        let hook = ["ResectaApp", "--uitestOCRSkipPage=0"]
        #expect(PageSearchCoverage.takenUnderUITestHook(text, arguments: hook)
                == PageSearchCoverage(pageIndex: 0, route: .ocrSkippedOversize))
        #expect(PageSearchCoverage.takenUnderUITestHook(other, arguments: hook) == other)
        #expect(PageSearchCoverage.takenUnderUITestHook(text, arguments: ["ResectaApp"]) == text)
        let state = SearchState()
        state.beginAccount(run: 1, pageCount: 1)
        state.recordCoverage(PageSearchCoverage.takenUnderUITestHook(text, arguments: hook), run: 1)
        state.closeAccount(.completed, run: 1)
        #expect(Place.runLines(state.noticeFacts).map(\.identifier) == ["ocrSkipBanner"])
        let run = try SearchNoticePlaceTests.source("Sources/ResectaApp/State/SearchRun.swift")
        #expect(run.contains("let coverage = PageSearchCoverage.takenUnderUITestHook(coverage, arguments: arguments)"),
                "the search run's coverage sink applies the hook before the account takes the report")
    }
}
