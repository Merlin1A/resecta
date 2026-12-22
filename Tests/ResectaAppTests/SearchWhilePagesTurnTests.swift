import os
import PDFKit
import SwiftUI
import Testing
import UIKit
@testable import RedactionEngine
@testable import ResectaApp

/// Search and Scan read a private copy of the open document. Making it opens
/// every page of the open document away from the main thread, while the
/// editor's page view shows and draws that same document. Here a long document
/// stands in the app's own page view, zoomed in, and its pages are turned and
/// scrolled while the copy is made and while a Search and then a Scan start
/// and run. Counted are the pages the view itself says it moved to, and the
/// drawings of the document's pages; a round of the loop alone counts for
/// nothing. Lines that begin with PAGES TURN say how many there were.
///
/// If PDFKit keeps a page once it is opened, only the first copy of a document
/// opens pages while others are turned. The app is no worse off: its import
/// opens every page before the editor shows.
@MainActor
@Suite("Search and Scan start while the pages of a long document are turned", .serialized, .tags(.search))
struct SearchWhilePagesTurnTests {
    /// As many pages as an import takes.
    private static let pages = 500
    /// One page in ten holds the name and the address.
    private static let holding = 50

    /// A page that counts how often it is drawn, with all others of its kind.
    private nonisolated final class CountedPage: PDFPage {
        static let drawings = OSAllocatedUnfairLock(initialState: 0)

        override func draw(with box: PDFDisplayBox, to context: CGContext) {
            Self.drawings.withLock { $0 += 1 }
            super.draw(with: box, to: context)
        }
    }

    private nonisolated final class CountedPages: NSObject, PDFDocumentDelegate {
        func classForPage() -> AnyClass { CountedPage.self }
    }

    /// Turns and scrolls the page view, one step at a time, until stopped.
    /// Most steps are quicker than a frame; every tenth stands still for a few
    /// frames, so that its page is drawn.
    @MainActor private final class Turner {
        private let canvas: PDFView
        private var task: Task<Void, Never>?
        private var last: PDFPage?
        private var steps = 0
        /// How often the view showed another page than the step before.
        private(set) var moves = 0
        private(set) var shown: Set<Int> = []
        var drawings: Int { CountedPage.drawings.withLock { $0 } }

        init(_ canvas: PDFView) { self.canvas = canvas }

        private static func scroller(in view: UIView) -> UIScrollView? {
            if let found = view as? UIScrollView { return found }
            return view.subviews.lazy.compactMap { scroller(in: $0) }.first
        }

        func start() {
            last = canvas.currentPage
            task = Task { @MainActor in
                while !Task.isCancelled, let document = canvas.document {
                    let index = (steps * 7) % document.pageCount
                    if let page = document.page(at: index) { canvas.go(to: page) }
                    if let scroller = Self.scroller(in: canvas) {
                        let room = max(scroller.contentSize.height - scroller.bounds.height, 0)
                        scroller.setContentOffset(CGPoint(x: 0, y: room * CGFloat(steps % 5) / 4), animated: false)
                    }
                    if let now = canvas.currentPage, now !== last {
                        last = now
                        moves += 1
                        shown.insert(document.index(for: now))
                    }
                    steps += 1
                    try? await Task.sleep(for: .milliseconds(steps.isMultiple(of: 10) ? 50 : 4))
                }
            }
        }

        func stop() async {
            task?.cancel()
            await task?.value
        }
    }

    private static func canvas(in view: UIView) -> FitFlooredPDFView? {
        if let found = view as? FitFlooredPDFView { return found }
        return view.subviews.lazy.compactMap { canvas(in: $0) }.first
    }

    /// The long document open in the page view, zoomed in, its pages turning
    /// while `body` runs.
    private static func whilePagesTurn(_ body: (PipelineCoordinator, Turner) async throws -> Void) async throws {
        let lines = (0..<pages).map { index in
            index.isMultiple(of: pages / holding)
                ? ["Page \(index + 1)", "Reviewed by Marisol Vance", "Write to m.vance@example.com"]
                : ["Page \(index + 1)", "Nothing to cover here", "Kept for the record"]
        }
        // Opened again, so that every page is of the class that counts its drawings.
        let printed = try ExportControls.printed(pages: lines).documentState.sourceDocument
        let bytes = try #require(printed?.dataRepresentation())
        let long = try #require(PDFDocument(data: bytes)), counted = CountedPages()
        long.delegate = counted
        defer { withExtendedLifetime(counted) { long.delegate = nil } }
        let coord = makeLoadedCoordinator(document: long)
        try #require(long.page(at: 0) is CountedPage, "the document's pages count their drawings")
        let root = PDFDocumentView(isDrawingMode: false, isMultiSelectActive: false)
            .environment(coord.documentState)
            .environment(coord.redactionState)
            .environment(coord.settingsState)
            .environment(coord)
            .environment(ToastQueueManager())
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = UIHostingController(rootView: root)
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        let canvas = try #require(Self.canvas(in: window), "the page view is hosted")
        try #require(canvas.document?.pageCount == pages, "it shows the long document")
        canvas.scaleFactor = canvas.scaleFactorForSizeToFit * 2

        let turner = Turner(canvas)
        turner.start()
        do { try await body(coord, turner) } catch { await turner.stop(); throw error }
        await turner.stop()
        #expect(turner.shown.count > 20, "the view showed \(turner.shown.count) pages, in \(turner.moves) moves")
    }

    /// Runs `run` and asks that the view moved and drew pages meanwhile.
    private static func expectMoves(_ turner: Turner, during name: String, _ run: () async throws -> Void) async throws {
        let before = (moves: turner.moves, drawings: turner.drawings)
        try await run()
        let moves = turner.moves - before.moves, drawings = turner.drawings - before.drawings
        print("PAGES TURN \(name): \(moves) moves, \(drawings) drawings")
        #expect(moves >= 10, "the view moved \(moves) times during the \(name)")
        #expect(drawings > 0, "no page was drawn during the \(name)")
    }

    @Test("The copy is made thirty times while pages turn, and each time every page is read", .timeLimit(.minutes(5)))
    func copyWhilePagesTurn() async throws {
        try await Self.whilePagesTurn { coord, turner in
            let source = SendablePDFDocument(try #require(coord.documentState.sourceDocument))
            let holder = coord.documentState.documentPassword
            var turnedDuring = 0
            let start = (moves: turner.moves, drawings: turner.drawings)
            for round in 1...30 {
                let before = turner.moves
                let copy = await Task.detached(priority: .utility) { SearchCopy.make(of: source, unlockingWith: holder) }.value
                let made = try #require(copy, "round \(round)")
                #expect(made.document.pageCount == Self.pages && made.pagesNotRead.isEmpty, "round \(round): \(made.pagesNotRead)")
                if turner.moves > before { turnedDuring += 1 }
            }
            let moves = turner.moves - start.moves, drawings = turner.drawings - start.drawings
            print("PAGES TURN 30 copies: \(moves) moves, during \(turnedDuring) of them; \(drawings) drawings")
            #expect(turnedDuring >= 20, "the view moved while only \(turnedDuring) of 30 copies were made, \(moves) moves in all")
            #expect(drawings > 0, "no page was drawn while the copies were made")
        }
    }

    @Test("One Search and then one Scan start while pages turn, and both list every match", .timeLimit(.minutes(5)))
    func searchThenScanWhilePagesTurn() async throws {
        try await Self.whilePagesTurn { coord, turner in
            let search = SearchState()
            search.searchModeType = .text
            search.queryText = "Marisol Vance"
            try await Self.expectMoves(turner, during: "Search") { try await ExportControls.run(search, on: coord) }
            #expect(search.results.count == Self.holding, "Search listed \(search.results.count)")

            let scan = SearchState()
            scan.searchModeType = .piiScan
            scan.enabledPIICategories = [.email]
            try await Self.expectMoves(turner, during: "Scan") { try await ExportControls.run(scan, on: coord) }
            #expect(scan.results.count == Self.holding, "Scan listed \(scan.results.count)")
        }
    }
}
