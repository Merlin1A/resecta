import CoreGraphics
import Foundation
import PDFKit
import Testing
import UIKit
@testable import RedactionEngine
@testable import ResectaApp

// Search and Scan as the sheet runs them, with no view: the same run value
// built from a coordinator's own objects, its results ticked by rule, and the
// same Apply. A run made here lists its results from the document itself;
// none is written by hand.

extension ExportControls {

    /// A coordinator editing one page that prints `lines`, one under another,
    /// well apart.
    static func printed(_ lines: [String]) throws -> PipelineCoordinator { try printed(pages: [lines]) }

    /// The same over several pages, each with its own lines.
    static func printed(pages: [[String]]) throws -> PipelineCoordinator {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: firstPage))
        let data = renderer.pdfData { ctx in
            for lines in pages {
                ctx.beginPage()
                for (i, line) in lines.enumerated() {
                    (line as NSString).draw(at: CGPoint(x: 72, y: 72 + CGFloat(i) * 60),
                                            withAttributes: [.font: UIFont.systemFont(ofSize: 20)])
                }
            }
        }
        return makeLoadedCoordinator(document: try #require(PDFDocument(data: data), "the made page opens"))
    }

    /// Runs what `session` asks for over the coordinator's document and waits
    /// for the run to end, as the sheet's own button does. A Scan also looks
    /// for `alwaysFlag`, the terms on the person's Always Flag list.
    static func run(_ session: SearchState, on coord: PipelineCoordinator, alwaysFlag: [String] = []) async throws {
        let terms = FileManager.default.temporaryDirectory.appendingPathComponent("export-controls-terms-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: terms) }
        let store = UserTermsStore(fileURL: terms, legacyDefaults: makeScratchDefaults().0)
        for term in alwaysFlag {
            store.addAlwaysFlag(UserTerm(pattern: term, isRegex: false))
        }
        try #require(store.blob.alwaysFlag.map(\.pattern) == alwaysFlag, "every term is on the list")
        coord.redactionState.activeSearch = session
        let before = session.runToken
        SearchRun(searchState: session, redactionState: coord.redactionState, documentState: coord.documentState,
                  toastManager: ToastQueueManager(), settingsState: coord.settingsState,
                  userTermsStore: store,
                  searcher: DocumentSearcher(), messageLayerID: nil).trigger()
        let deadline = ContinuousClock.now + .seconds(90)
        while session.runToken == before || session.isSearching || !session.hasCompletedRunSinceClear {
            try #require(ContinuousClock.now < deadline, "the run did not end in 90 seconds")
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Ticks the results `ticked` names and no other, then taps Apply.
    static func apply(_ session: SearchState, on coord: PipelineCoordinator,
                      where ticked: (SearchResult) -> Bool) async throws {
        for i in session.results.indices { session.results[i].isSelected = ticked(session.results[i]) }
        let some = session.results.contains { $0.isSelected }
        try #require(some, "nothing to apply in \(session.results.map(\.matchedText))")
        let outcome = await coord.redactionState.applyFindings(
            .selectedSearchResults, undoManager: nil, documentState: coord.documentState)
        #expect((outcome?.applied ?? 0) > 0, "the apply placed no box")
    }

    /// Search for `term`, then apply the results `ticked` names.
    static func searchAndApply(_ term: String, on coord: PipelineCoordinator,
                               where ticked: (SearchResult) -> Bool) async throws {
        let session = SearchState()
        session.searchModeType = .text
        session.queryText = term
        try await run(session, on: coord)
        try await apply(session, on: coord, where: ticked)
    }

    /// Scan for `categories`, then apply the results `ticked` names.
    static func scanAndApply(_ categories: Set<PIICategory>, on coord: PipelineCoordinator,
                             where ticked: (SearchResult) -> Bool) async throws {
        let session = SearchState()
        session.searchModeType = .piiScan
        session.enabledPIICategories = categories
        try await run(session, on: coord)
        try await apply(session, on: coord, where: ticked)
    }

    /// Closes the sheet, redacts, and reads the result rows.
    static func rowsAfterRedacting(_ coord: PipelineCoordinator) async throws -> VerificationReport {
        coord.redactionState.activeSearch = nil
        try await redact(coord)
        return try report(coord)
    }
}
