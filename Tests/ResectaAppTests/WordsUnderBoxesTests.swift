import CoreGraphics
import Foundation
import PDFKit
import Testing
import UIKit
@testable import RedactionEngine
@testable import ResectaApp

// Apply makes no second box for a result that a box already covers, and Scan
// lists one match of several that share characters. The print is under the
// box either way. The words of the others go with that box, so that the
// checks after the export look for them too: a check that is not given a word
// cannot say that it was left readable.
//
// The words are read where a run reads them
// (`PipelineCoordinator.collectSensitiveTerms()`).

@Suite("The words of a result that a box already covers are looked for after the export", .tags(.search))
@MainActor
struct WordsUnderBoxesTests {

    // MARK: - Pages

    private static let page = CGRect(x: 0, y: 0, width: 612, height: 792)
    private static let font = UIFont(name: "Courier", size: 14)!

    private static func draw(_ lines: [String]) {
        for (row, line) in lines.enumerated() {
            (line as NSString).draw(at: CGPoint(x: 40, y: 80 + 30 * CGFloat(row)),
                                    withAttributes: [.font: font, .foregroundColor: UIColor.black])
        }
    }

    private static func typedPage(_ lines: [String]) throws -> PDFDocument { try typedPages([lines]) }

    private static func typedPages(_ pages: [[String]]) throws -> PDFDocument {
        try #require(PDFDocument(data: UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            for lines in pages {
                ctx.beginPage()
                draw(lines)
            }
        }))
    }

    /// The same lines as a picture alone, as a scanner makes it.
    private static func scannedPage(_ lines: [String]) throws -> PDFDocument {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = true
        let picture = UIGraphicsImageRenderer(bounds: page, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(page)
            draw(lines)
        }
        return try #require(PDFDocument(data: UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            ctx.beginPage()
            picture.draw(in: page)
        }))
    }

    /// The lines as text recognition gives them, each in one piece.
    private static func recognised(_ lines: [String]) -> [OCREngine.TextLine] {
        lines.enumerated().map { row, line in
            let height = font.lineHeight, top = 80 + 30 * CGFloat(row)
            let width = (line as NSString).size(withAttributes: [.font: font]).width
            return OCREngine.TextLine(
                text: line, normalizedRect: CGRect(x: 40 / page.width, y: (page.height - top - height) / page.height,
                                                   width: width / page.width, height: height / page.height), confidence: 0.9)
        }
    }

    // MARK: - Scan, Search and Apply

    /// What Scan lists at the balanced setting, every row ticked.
    private static func scan(_ document: PDFDocument, read: [String] = []) async throws -> [SearchResult] {
        let searcher = DocumentSearcher()
        let vector = try #require(PresetThresholdBundle.loadFromEngineBundle().presets[.balanced])
        await searcher.setThresholdVector(vector)
        if !read.isEmpty { await searcher._testSeedOCRLines(recognised(read), forPageIndex: 0) }
        return await ticked(searcher.search(
            SendablePDFDocument(document),
            mode: .piiScan(categories: Set(PIICategory.allCases), options: SearchOptions(includeOCR: !read.isEmpty)),
            progress: { _, _ in }))
    }

    private static func ticked(_ results: AsyncStream<SearchResult>) async -> [SearchResult] {
        var rows: [SearchResult] = []
        for await row in results {
            var row = row
            row.isSelected = true
            rows.append(row)
        }
        return rows
    }

    private static func scanSession(_ rows: [SearchResult], _ defaults: UserDefaults) -> SearchState {
        let search = SearchState(defaults: defaults)
        search.searchModeType = .piiScan
        search.results = rows
        search.markScanCompleted()
        return search
    }

    /// Applies the ticked rows as one step of `undo`.
    private static func apply(_ search: SearchState, to state: RedactionState, undo: UndoManager? = nil) async -> RedactionState.ApplyOutcome? {
        state.activeSearch = search
        undo?.beginUndoGrouping()
        let outcome = await state.applyFindings(.selectedSearchResults, undoManager: undo)
        undo?.endUndoGrouping()
        return outcome
    }

    private static func lookedFor(_ run: PipelineCoordinator) -> [String] {
        run.collectSensitiveTerms().map(\.text)
    }

    private static func texts(_ rows: [SearchResult]) -> [String] { rows.map(\.matchedText) }

    // MARK: - One line of a scanned page

    private static let twoNumbers = ["SSN 219-09-9998   Phone 206-555-0134"]

    @Test("Two results on one line of a scanned page share a box, and both numbers are looked for")
    func twoResultsOnAScannedLine() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let document = try Self.scannedPage(Self.twoNumbers), run = makeLoadedCoordinator(document: document)
        let rows = try await Self.scan(document, read: Self.twoNumbers)
        try #require(["219-09-9998", "206-555-0134"].allSatisfy(Self.texts(rows).contains), "\(Self.texts(rows))")
        let outcome = await Self.apply(Self.scanSession(rows, defaults), to: run.redactionState)
        try #require(outcome?.applied == 1 && outcome?.skippedOverlaps == rows.count - 1, "one box holds the line")
        for number in ["219-09-9998", "206-555-0134"] {
            #expect(Self.lookedFor(run).contains(number), "\(Self.lookedFor(run))")
        }
    }

    /// Search is closed and the box moved off the line before the run, so the
    /// file still prints both numbers. Each must be named. With Search open,
    /// Redact refuses: a ticked row that no box covers is not applied.
    @Test("When the box of such a line is moved away, the check on the exported file names both numbers", .timeLimit(.minutes(3)))
    func bothAreNamedInTheExportedFile() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let document = try Self.scannedPage(Self.twoNumbers), run = makeLoadedCoordinator(document: document)
        let rows = try await Self.scan(document, read: Self.twoNumbers)
        _ = await Self.apply(Self.scanSession(rows, defaults), to: run.redactionState)
        let box = try #require(run.redactionState.regions[0]?.first)
        run.redactionState.dismissActiveSearch()
        run.redactionState.moveRegion(box.id, page: 0, newRect: box.normalizedRect.offsetBy(dx: 0, dy: -0.5), undoManager: nil)
        run.runFullPipeline(documentOverride: .secureRasterization)
        let task = try #require(run.documentState.activePipelineTask, "the run started")
        await task.value
        guard case .verified(let report) = run.documentState.phase else {
            Issue.record("the run ended as \(run.documentState.phase)")
            return
        }
        let named = report.layers.first { $0.layer == .ocrCheck }?.reviewTermTexts ?? []
        let said = report.layers.map { "\($0.name): \($0.status)" }
        for number in ["219-09-9998", "206-555-0134"] {
            #expect(named.contains(number), "named \(named); \(said)")
        }
    }

    // MARK: - One row for several matches

    private static let addressWithNumber = ["61 Munjoy St, Apt 2  Home 207-555-0161", "Portland, ME 04101-3317"]

    @Test("A phone number inside an address's row is looked for by itself")
    func numberInsideAnAddress() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let document = try Self.typedPage(Self.addressWithNumber), run = makeLoadedCoordinator(document: document)
        let rows = try await Self.scan(document)
        try #require(rows.contains { $0.piiCategory == .address && $0.matchedText.contains("207-555-0161") }, "\(Self.texts(rows))")
        try #require(!Self.texts(rows).contains("207-555-0161"), "the number is a row of its own here: \(Self.texts(rows))")
        _ = await Self.apply(Self.scanSession(rows, defaults), to: run.redactionState)
        #expect(Self.lookedFor(run).contains("207-555-0161"), "\(Self.lookedFor(run))")
    }

    /// The address is applied and the number's copy on the next page is left
    /// as it is, so the exported file prints that copy.
    @Test("A number inside an address's row is named by the check on the exported file where a copy of it stays printed", .timeLimit(.minutes(3)))
    func aCopyOnAnotherPageIsNamed() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let document = try Self.typedPages([Self.addressWithNumber, ["Call back 207-555-0161"]]), run = makeLoadedCoordinator(document: document)
        var rows = try await Self.scan(document)
        let first = rows.filter { $0.pageIndex == 0 }
        try #require(first.contains { $0.piiCategory == .address && $0.matchedText.contains("207-555-0161") }, "\(Self.texts(rows))")
        try #require(!Self.texts(first).contains("207-555-0161"), "the number is a row of its own here: \(Self.texts(rows))")
        for index in rows.indices { rows[index].isSelected = rows[index].pageIndex == 0 }
        _ = await Self.apply(Self.scanSession(rows, defaults), to: run.redactionState)
        run.redactionState.dismissActiveSearch()
        run.runFullPipeline(documentOverride: .secureRasterization)
        await (try #require(run.documentState.activePipelineTask, "the run started")).value
        guard case .verified(let report) = run.documentState.phase else {
            Issue.record("the run ended as \(run.documentState.phase)")
            return
        }
        let check = try #require(report.layers.first { $0.layer == .ocrCheck }, "the check ran")
        #expect((check.reviewTermTexts ?? []).contains("207-555-0161"), "\(check.status), named \(check.reviewTermTexts ?? [])")
    }

    /// The address starts on the year of the date above it, so neither holds
    /// the other, and the row's own words have only the year. The date's copy
    /// on the next page is left as it is.
    @Test("A date that an address overlaps only in part is named by the check on the exported file where a copy of it stays printed",
          .timeLimit(.minutes(3)))
    func aCopyOfADateOverlappedInPartIsNamed() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let date = "03/14/1980"
        let document = try Self.typedPages([["DOB \(date)", "Elm Street, Dallas, TX 75201"], ["Born \(date)"]])
        let run = makeLoadedCoordinator(document: document)
        var rows = try await Self.scan(document)
        let first = rows.filter { $0.pageIndex == 0 }
        try #require(first.contains { $0.piiCategory == .address && $0.matchedText.hasPrefix("1980") }, "\(Self.texts(rows))")
        try #require(!first.contains { $0.matchedText.contains(date) }, "a row of the first page has the date in its own words: \(Self.texts(rows))")
        for index in rows.indices { rows[index].isSelected = rows[index].pageIndex == 0 }
        _ = await Self.apply(Self.scanSession(rows, defaults), to: run.redactionState)
        run.redactionState.dismissActiveSearch()
        run.runFullPipeline(documentOverride: .secureRasterization)
        await (try #require(run.documentState.activePipelineTask, "the run started")).value
        guard case .verified(let report) = run.documentState.phase else {
            Issue.record("the run ended as \(run.documentState.phase)")
            return
        }
        let check = try #require(report.layers.first { $0.layer == .ocrCheck }, "the check ran")
        #expect((check.reviewTermTexts ?? []).contains(date), "\(check.status), named \(check.reviewTermTexts ?? [])")
    }

    /// The address stands on one line, so the row listed beside the rest has
    /// its place in the text and could carry the number. The number has a row
    /// of its own: unticked, it was kept on purpose, and no check may ask for it.
    @Test("A number with a row of its own is looked for when that row is applied, and not because of the address over it", arguments: [false, true])
    func numberWithARowOfItsOwn(isTicked: Bool) async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let line = ["500 Oak Street, Kansas City, MO 64108 Phone 555-201-0147"]
        let document = try Self.scannedPage(line), run = makeLoadedCoordinator(document: document)
        var rows = try await Self.scan(document, read: line)
        let phone = try #require(rows.firstIndex { $0.piiCategory == .phone && !$0.isAddedBeside }, "\(Self.texts(rows))")
        try #require(rows.contains { $0.isAddedBeside && $0.matchedText.contains(rows[phone].matchedText) }, "\(Self.texts(rows))")
        rows[phone].isSelected = isTicked
        _ = await Self.apply(Self.scanSession(rows, defaults), to: run.redactionState)
        #expect(Self.lookedFor(run).contains(rows[phone].matchedText) == isTicked, "\(Self.lookedFor(run))")
    }

    @Test("A number boxed to its printed end is looked for whole and by its first part, by which it was listed before")
    func aWidenedNumberIsLookedForBothWays() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let document = try Self.typedPage(["Driver's License: V5527-7304-4172-06"]), run = makeLoadedCoordinator(document: document)
        let rows = try await Self.scan(document)
        _ = await Self.apply(Self.scanSession(rows, defaults), to: run.redactionState)
        let terms = Self.lookedFor(run)
        #expect(terms == ["V5527", "V5527-7304-4172-06"])
    }

    // MARK: - Under a box drawn by hand

    @Test("A number under a box drawn by hand is looked for once Scan has listed it and Apply has skipped it")
    func numberUnderADrawnBox() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let document = try Self.scannedPage(["Phone 206-555-0134"]), run = makeLoadedCoordinator(document: document)
        let rows = try await Self.scan(document, read: ["Phone 206-555-0134"])
        let found = try #require(rows.first { $0.matchedText == "206-555-0134" }, "\(Self.texts(rows))")
        run.redactionState.addRegion(
            RedactionRegion(id: UUID(), normalizedRect: found.normalizedRect.insetBy(dx: -0.01, dy: -0.01), source: .manual),
            page: 0, undoManager: nil)
        let outcome = await Self.apply(Self.scanSession(rows, defaults), to: run.redactionState)
        try #require(outcome?.applied == 0, "the drawn box covers every row")
        #expect(Self.lookedFor(run).contains("206-555-0134"), "\(Self.lookedFor(run))")
    }

    @Test("A typed search whose every match a box already covers is looked for and searched again, from Apply and from one result's own Apply",
          arguments: [false, true])
    func typedSearchUnderADrawnBox(oneByOne: Bool) async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let document = try Self.typedPage(["Account holder Delia Hartwell"]), run = makeLoadedCoordinator(document: document)
        let state = run.redactionState
        let rows = await Self.ticked(DocumentSearcher().search(
            SendablePDFDocument(document), mode: .text("hartwell", options: SearchOptions()), progress: { _, _ in }))
        let found = try #require(rows.first), search = SearchState(defaults: defaults)
        try #require(rows.count == 1 && found.matchedText == "Hartwell")
        state.addRegion(RedactionRegion(id: UUID(), normalizedRect: found.normalizedRect.insetBy(dx: -0.01, dy: -0.01), source: .manual),
                        page: 0, undoManager: nil)
        search.searchModeType = .text
        search.queryText = "hartwell"
        search.results = rows
        let query = try #require(search.runQuery())
        if oneByOne {
            state.activeSearch = search
            _ = await state.applyFindings(.searchResult(id: found.id), undoManager: nil)
        } else {
            _ = await Self.apply(search, to: state)
        }
        try #require(state.regions[0]?.count == 1, "no second box")
        #expect(Self.lookedFor(run).contains("hartwell"), "the text as typed: \(Self.lookedFor(run))")
        #expect(Self.lookedFor(run).contains("Hartwell"), "the text as printed: \(Self.lookedFor(run))")
        #expect(run.collectAppliedSearches().map(\.record.query) == [query], "searched again")
    }

    @Test("A typed search applied again to one covered match keeps the pages of the matches applied before", arguments: [false, true])
    func pagesOfACoveredSearch(oneByOne: Bool) async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let run = makeLoadedCoordinator(document: makeMultiPagePDFDocument(pages: 5)), state = run.redactionState
        for page in 0..<5 {
            state.addRegion(RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.1, y: 0.4, width: 0.6, height: 0.3), source: .manual),
                            page: page, undoManager: nil)
        }
        let search = SearchState(defaults: defaults)
        search.searchModeType = .text
        search.queryText = "hartwell"
        search.results = (0..<5).map { page in
            SearchResult(pageIndex: page, normalizedRect: CGRect(x: 0.2, y: 0.5, width: 0.2, height: 0.03), matchedText: "Hartwell",
                         contextSnippet: "Hartwell", source: .textLayer, term: "hartwell", isSelected: true)
        }
        _ = await Self.apply(search, to: state)
        try #require(run.collectAppliedSearches().map(\.appliedPages) == [[0, 1, 2, 3, 4]])
        if oneByOne {
            _ = await state.applyFindings(.searchResult(id: search.results[1].id), undoManager: nil)
        } else {
            for index in search.results.indices { search.results[index].isSelected = index == 1 }
            _ = await Self.apply(search, to: state)
        }
        #expect(run.collectAppliedSearches().map(\.appliedPages) == [[0, 1, 2, 3, 4]])
    }

    // MARK: - The words go and come with the box

    private static func row(_ text: String, _ kind: PIICategory = .phone, x: CGFloat, y: CGFloat = 0.5, width: CGFloat) -> SearchResult {
        SearchResult(pageIndex: 0, normalizedRect: CGRect(x: x, y: y, width: width, height: 0.03), matchedText: text,
                     contextSnippet: text, source: .ocr(confidence: 0.9), term: kind.rawValue, isSelected: true, piiCategory: kind,
                     piiConfidence: 0.9)
    }

    @Test("Undo of an Apply takes away the words it put under an earlier box and leaves that box its own, and Redo brings them back")
    func undoAndRedo() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let run = makeLoadedCoordinator(), state = run.redactionState, undo = makeUndoManager()
        let wide = Self.row("Jane Ann Doe", .name, x: 0.1, width: 0.5)
        let under = Self.row("206-555-0134", x: 0.2, width: 0.1), apart = Self.row("312-621-4862", x: 0.1, y: 0.2, width: 0.2)
        _ = await Self.apply(Self.scanSession([wide], defaults), to: state, undo: undo)
        let second = await Self.apply(Self.scanSession([under, apart], defaults), to: state, undo: undo)
        try #require(second?.applied == 1 && second?.skippedOverlaps == 1)
        let all = ["206-555-0134", "312-621-4862", "Jane Ann Doe"]
        #expect(Self.lookedFor(run) == all)
        let put = state.wordsUnderBoxes
        undo.undo()
        #expect(Self.lookedFor(run) == ["Jane Ann Doe"], "the first Apply's own words")
        undo.redo()
        #expect(Self.lookedFor(run) == all)
        #expect(state.wordsUnderBoxes == put, "each word is back once, not twice")
        undo.undo()
        #expect(Self.lookedFor(run) == ["Jane Ann Doe"], "the Undo after the Redo takes the words off again")
        undo.redo()
        #expect(Self.lookedFor(run) == all, "and the next Redo puts them back")
        #expect(state.wordsUnderBoxes == put)
    }

    @Test("Both Applies undone and redone: every word is back")
    func bothUndoneAndRedone() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let run = makeLoadedCoordinator(), state = run.redactionState, undo = makeUndoManager()
        let wide = Self.row("Jane Ann Doe", .name, x: 0.1, width: 0.5)
        let under = Self.row("206-555-0134", x: 0.2, width: 0.1), apart = Self.row("312-621-4862", x: 0.1, y: 0.2, width: 0.2)
        _ = await Self.apply(Self.scanSession([wide], defaults), to: state, undo: undo)
        _ = await Self.apply(Self.scanSession([under, apart], defaults), to: state, undo: undo)
        undo.undo()
        undo.undo()
        #expect(Self.lookedFor(run).isEmpty)
        undo.redo()
        undo.redo()
        #expect(Self.lookedFor(run) == ["206-555-0134", "312-621-4862", "Jane Ann Doe"])
    }

    @Test("An Apply whose every result is covered: its words go when the box is deleted and come back with it")
    func wordsFollowADeletedBox() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let run = makeLoadedCoordinator(), state = run.redactionState, undo = makeUndoManager()
        _ = await Self.apply(Self.scanSession([Self.row("Jane Ann Doe", .name, x: 0.1, width: 0.5)], defaults), to: state, undo: undo)
        let version = state.regionVersion
        _ = await Self.apply(Self.scanSession([Self.row("206-555-0134", x: 0.2, width: 0.1)], defaults), to: state)
        #expect(Self.lookedFor(run) == ["206-555-0134", "Jane Ann Doe"])
        #expect(state.regionVersion == version, "no box was made or changed")
        let box = try #require(state.regions[0]?.first)
        withUndoGroup(undo) { state.removeRegion(box.id, page: 0, undoManager: undo) }
        #expect(Self.lookedFor(run).isEmpty)
        undo.undo()
        #expect(Self.lookedFor(run) == ["206-555-0134", "Jane Ann Doe"])
    }

    @Test("A covered name of one word is looked for as a whole word only, as it is under a box of its own")
    func aOneWordName() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let run = makeLoadedCoordinator(), state = run.redactionState
        _ = await Self.apply(Self.scanSession([Self.row("206-555-0134", x: 0.1, width: 0.5), Self.row("Page", .name, x: 0.2, width: 0.1)], defaults),
                             to: state)
        #expect(run.collectSensitiveTerms().map { "\($0.text): \($0.requiresTokenBoundary)" } == ["206-555-0134: false", "Page: true"])
    }

    @Test("Two Applies skip the same result, and one is undone: its words are still looked for")
    func twoAppliesSkipTheSameResult() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let run = makeLoadedCoordinator(), state = run.redactionState, undo = makeUndoManager()
        let under = Self.row("206-555-0134", x: 0.2, width: 0.1)
        _ = await Self.apply(Self.scanSession([Self.row("Jane Ann Doe", .name, x: 0.1, width: 0.5)], defaults), to: state)
        _ = await Self.apply(Self.scanSession([under], defaults), to: state)
        _ = await Self.apply(Self.scanSession([under, Self.row("312-621-4862", x: 0.1, y: 0.2, width: 0.2)], defaults), to: state, undo: undo)
        undo.undo()
        #expect(Self.lookedFor(run) == ["206-555-0134", "Jane Ann Doe"])
    }

    @Test("A box moved off the result it covered keeps the words")
    func movedBoxKeepsTheWords() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let run = makeLoadedCoordinator(), state = run.redactionState
        _ = await Self.apply(Self.scanSession([Self.row("Jane Ann Doe", .name, x: 0.1, width: 0.5),
                                               Self.row("206-555-0134", x: 0.2, width: 0.1)], defaults), to: state)
        let box = try #require(state.regions[0]?.first)
        state.moveRegion(box.id, page: 0, newRect: box.normalizedRect.offsetBy(dx: 0, dy: -0.4), undoManager: nil)
        #expect(Self.lookedFor(run) == ["206-555-0134", "Jane Ann Doe"])
    }

    @Test("Every box that holds a skipped result keeps its words, one made later in the same Apply too")
    func everyCoveringBoxKeepsTheWords() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let run = makeLoadedCoordinator(), state = run.redactionState
        _ = await Self.apply(Self.scanSession([Self.row("Jane Ann Doe", .name, x: 0.1, width: 0.3),
                                               Self.row("206-555-0134", x: 0.2, width: 0.1),
                                               Self.row("61 Munjoy St", .address, x: 0.15, width: 0.5)], defaults), to: state)
        let first = try #require(state.regions[0]?.first)
        try #require(state.regions[0]?.count == 2)
        state.removeRegion(first.id, page: 0, undoManager: nil)
        #expect(Self.lookedFor(run) == ["206-555-0134", "61 Munjoy St"])
    }

    @Test("At the run, a word is marked as added only where no box has it of its own, one a drawn box reads from the page included")
    func addedWordsAreMarkedAtTheRun() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let document = try Self.typedPage(["Account holder Delia Hartwell"]), run = makeLoadedCoordinator(document: document)
        run.documentState.textLayerStatus = [0: .rich]
        let rows = await Self.ticked(DocumentSearcher().search(
            SendablePDFDocument(document), mode: .text("Hartwell", options: SearchOptions()), progress: { _, _ in }))
        let box = try #require(rows.first).normalizedRect
        run.redactionState.addRegion(RedactionRegion(id: UUID(), normalizedRect: box, source: .manual), page: 0, undoManager: nil)
        let inside = Self.row("206-555-0134", x: box.minX, y: box.minY, width: box.width)
        var phone = SearchResult(pageIndex: 0, normalizedRect: box, matchedText: inside.matchedText, contextSnippet: "", source: .ocr(confidence: 0.9),
                                 term: inside.term, isSelected: true, piiCategory: .phone, piiConfidence: 0.9)
        phone.isSelected = true
        _ = await Self.apply(Self.scanSession([phone] + rows, defaults), to: run.redactionState)
        let terms = await run.collectSensitiveTermSet(planInk: false).terms
        #expect(terms.map { "\($0.text): \($0.isAddedWord)" } == ["206-555-0134: true", "Hartwell: false"])
    }

    @Test("Closing the document forgets the words: a box with the same id on the next one has none of them")
    func closingForgetsTheWords() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let run = makeLoadedCoordinator(), state = run.redactionState
        let box = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.1, y: 0.4, width: 0.6, height: 0.3), source: .manual)
        state.addRegion(box, page: 0, undoManager: nil)
        _ = await Self.apply(Self.scanSession([Self.row("206-555-0134", x: 0.2, width: 0.1)], defaults), to: state)
        #expect(Self.lookedFor(run) == ["206-555-0134"])
        state.clearAll()
        state.addRegion(box, page: 0, undoManager: nil)
        #expect(Self.lookedFor(run).isEmpty)
    }

    @Test("With a finished file, an Apply that only adds words drops the file, whose checks did not look for them; one that adds none keeps it")
    func aFinishedFileIsOutOfDate() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let run = makeLoadedCoordinator(), state = run.redactionState
        _ = await Self.apply(Self.scanSession([Self.row("Jane Ann Doe", .name, x: 0.1, width: 0.5)], defaults), to: state)
        for (again, isNew) in [("Jane Ann Doe", false), ("206-555-0134", true)] {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("words-\(UUID().uuidString).pdf")
            try makeTestPDFData().write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            state.outputURL = file
            state.markVerificationCurrent()
            _ = await Self.apply(Self.scanSession([Self.row(again, .name, x: 0.2, width: 0.1)], defaults), to: state)
            #expect((state.outputURL == nil) == isNew, "\(again)")
            #expect(state.isVerificationStale == isNew, "\(again)")
        }
    }

    @Test("The same words searched with another option are a new search: the finished file and the inputs its run kept are dropped",
          arguments: [false, true])
    func aNewSearchOfTheSameWords(withAnotherOption: Bool) async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let run = makeLoadedCoordinator(), state = run.redactionState, search = SearchState(defaults: defaults)
        state.addRegion(RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.1, y: 0.4, width: 0.6, height: 0.3), source: .manual),
                        page: 0, undoManager: nil)
        search.searchModeType = .text
        search.queryText = "Hartwell"
        search.results = [SearchResult(pageIndex: 0, normalizedRect: CGRect(x: 0.2, y: 0.5, width: 0.2, height: 0.03), matchedText: "Hartwell",
                                       contextSnippet: "Hartwell", source: .textLayer, term: "Hartwell", isSelected: true)]
        _ = await Self.apply(search, to: state)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("words-\(UUID().uuidString).pdf")
        try makeTestPDFData().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        state.outputURL = file
        state.recordLastRunInputs(.fixture(sensitiveTerms: run.collectSensitiveTerms(), appliedSearches: run.collectAppliedSearches()))
        state.markVerificationCurrent()
        search.options.caseSensitive = withAnotherOption
        _ = await Self.apply(search, to: state)
        #expect(Self.lookedFor(run) == ["Hartwell"], "no new word")
        #expect((state.outputURL == nil) == withAnotherOption)
        #expect((state.lastRunInputs == nil) == withAnotherOption)
        #expect(state.isVerificationStale == withAnotherOption)
    }
}
