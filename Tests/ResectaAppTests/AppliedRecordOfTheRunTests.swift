import CoreGraphics
import Foundation
import RedactionEngine
import Testing
@testable import ResectaApp

// An Apply records the search its results came from. The fields can change
// after a run while its results stay listed (a field cut to fewer than three
// characters starts no new search), so each case runs a search over a real
// document, changes the fields, and reads the record an Apply would take.

@Suite("Applied record: the run's query, not the fields'", .serialized, .tags(.search))
@MainActor
struct AppliedRecordOfTheRunTests {

    private typealias Controls = ExportControls

    private static let lines = ["Account of Smith", "Branch in Jordan", "Write to rowan.hale@example.com", "Call 217-555-0142"]

    private static func ran(_ mode: SearchModeType, _ fill: (SearchState) -> Void) async throws -> SearchState {
        let session = SearchState(defaults: makeScratchDefaults().0)
        session.searchModeType = mode
        fill(session)
        try await Controls.run(session, on: try Controls.printed(lines))
        try #require(!session.results.isEmpty, "the run listed something")
        return session
    }

    @Test("A typed search's record keeps its words and options when the field and a toggle change", .timeLimit(.minutes(2)))
    func typedSearch() async throws {
        let session = try await Self.ran(.text) { $0.queryText = "Smith" }
        let ranWith = session.options
        session.queryText = "Jo"
        session.options.caseSensitive.toggle()
        #expect(session.appliedSearchRecord()?.query == AppliedSearchQuery(kind: .text("Smith"), options: ranWith))
        session.queryText = ""
        #expect(session.appliedSearchRecord()?.query.kind == .text("Smith"), "an emptied field leaves the results their record")
    }

    @Test("A multi-term search's record keeps its terms when one is taken away", .timeLimit(.minutes(2)))
    func multiTerm() async throws {
        let session = try await Self.ran(.multiTerm) { $0.searchTerms = ["Smith", "Jordan"] }
        session.searchTerms = ["Jordan"]
        #expect(session.appliedSearchRecord()?.query.kind == .multiTerm(["Smith", "Jordan"]))
    }

    @Test("A Scan's record keeps the kinds it looked for when the kinds change", .timeLimit(.minutes(2)))
    func scan() async throws {
        let session = try await Self.ran(.piiScan) { $0.enabledPIICategories = [.email] }
        session.enabledPIICategories = [.phone]
        #expect(session.appliedSearchRecord()?.query.kind == .piiScan(categories: [.email]))
    }

    @Test("The query goes with its results: after a clear the record is the field's", .timeLimit(.minutes(2)))
    func clearedWithTheResults() async throws {
        let session = try await Self.ran(.text) { $0.queryText = "Smith" }
        session.clearResults()
        session.queryText = "Jordan"
        #expect(session.appliedSearchRecord()?.query.kind == .text("Jordan"))
    }

    @Test("Undo of a mode switch brings back results with their own record, in a sheet opened anew too",
          .timeLimit(.minutes(2)), arguments: [SearchModeType.text, .piiScan], [false, true])
    func modeSwitchUndone(_ mode: SearchModeType, sheetOpenedAgain: Bool) async throws {
        let session = try await Self.ran(mode) { $0.queryText = "Smith"; $0.enabledPIICategories = [.email] }
        let before = try #require(session.appliedSearchRecord())
        let snapshot = SearchAndRedactSheet.modeSwitchSnapshot(of: session, previousMode: mode)
        session.searchModeType = mode == .text ? .piiScan : .text
        session.clearResults()
        session.queryText = "Jo"
        session.lastRunScanConfiguration = nil  // as a typed run in between leaves it
        let target = sheetOpenedAgain ? SearchState(defaults: makeScratchDefaults().0) : session
        SearchAndRedactSheet.restoreModeSwitchSnapshot(snapshot, in: target)
        let after = try #require(target.appliedSearchRecord(), "the restored results have a record")
        #expect(after.query == before.query)
        #expect(after.scanConfiguration == before.scanConfiguration)
        #expect((after.scanConfiguration != nil) == (mode == .piiScan))
        let toldAgain = target.deselectionSnapshotForRun() != nil
        #expect(toldAgain == (mode == .piiScan), "a Scan's results come back with its end, so the run is told what was left unticked")
    }

    @Test("Undo of a switch made while a Scan was still listing does not take a later Scan's end for its own", .timeLimit(.minutes(2)))
    func modeSwitchUndoneAfterAStoppedScan() async throws {
        let stopped = SearchState(defaults: makeScratchDefaults().0)
        stopped.searchModeType = .piiScan
        stopped.results = [SearchResult(
            pageIndex: 0, normalizedRect: CGRect(x: 0.1, y: 0.8, width: 0.3, height: 0.03),
            matchedText: "rowan.hale@example.com", contextSnippet: "…rowan.hale@example.com…", source: .textLayer,
            term: "Email", isSelected: false, piiCategory: .email, piiConfidence: 0.9)]
        let snapshot = SearchAndRedactSheet.modeSwitchSnapshot(of: stopped, previousMode: .piiScan)
        let session = try await Self.ran(.piiScan) { $0.enabledPIICategories = [.email] }
        let ended = session.deselectionSnapshotForRun() != nil
        try #require(ended, "a Scan that ended tells the run what was left unticked")
        SearchAndRedactSheet.restoreModeSwitchSnapshot(snapshot, in: session)
        let told = session.deselectionSnapshotForRun() != nil
        #expect(!told, "the Scan whose results came back had not ended")
    }
}
