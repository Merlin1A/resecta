import PDFKit
import SwiftUI
import Testing
import UIKit
@testable import RedactionEngine
@testable import ResectaApp

/// Search and Scan read a private copy of the open document. Making it opens
/// every page of the open document away from the main thread, while the
/// editor's page view may be showing and drawing that same document. Here a
/// long document stands in the app's own page view, zoomed in, and its pages
/// are turned and scrolled without a stop while the copy is made and while a
/// Search and then a Scan start and run.
@MainActor
@Suite("Search and Scan start while the pages of a long document are turned", .serialized, .tags(.search))
struct SearchWhilePagesTurnTests {
    /// As many pages as an import takes.
    private static let pages = 500
    /// One page in ten holds the name and the address.
    private static let holding = 50

    /// Turns and scrolls the page view, one step at a time, until stopped.
    @MainActor private final class Turner {
        private let canvas: PDFView
        private var task: Task<Void, Never>?
        private(set) var steps = 0
        private(set) var shown: Set<Int> = []

        init(_ canvas: PDFView) { self.canvas = canvas }

        private static func scroller(in view: UIView) -> UIScrollView? {
            if let found = view as? UIScrollView { return found }
            return view.subviews.lazy.compactMap { scroller(in: $0) }.first
        }

        func start() {
            task = Task { @MainActor in
                while !Task.isCancelled, let document = canvas.document {
                    let index = (steps * 7) % document.pageCount
                    if let page = document.page(at: index) { canvas.go(to: page) }
                    if let scroller = Self.scroller(in: canvas) {
                        let room = max(scroller.contentSize.height - scroller.bounds.height, 0)
                        scroller.setContentOffset(CGPoint(x: 0, y: room * CGFloat(steps % 5) / 4), animated: false)
                    }
                    if let now = canvas.currentPage { shown.insert(document.index(for: now)) }
                    steps += 1
                    try? await Task.sleep(for: .milliseconds(4))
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
        let coord = try ExportControls.printed(pages: lines)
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
        #expect(turner.shown.count > 20, "the pages were turned: \(turner.shown.count) shown in \(turner.steps) steps")
    }

    @Test("The copy is made thirty times while pages turn, and each time every page is read", .timeLimit(.minutes(5)))
    func copyWhilePagesTurn() async throws {
        try await Self.whilePagesTurn { coord, turner in
            let source = SendablePDFDocument(try #require(coord.documentState.sourceDocument))
            let holder = coord.documentState.documentPassword
            var turnedDuring = 0
            for round in 1...30 {
                let before = turner.steps
                let copy = await Task.detached(priority: .utility) { SearchCopy.make(of: source, unlockingWith: holder) }.value
                let made = try #require(copy, "round \(round)")
                #expect(made.document.pageCount == Self.pages && made.pagesNotRead.isEmpty, "round \(round): \(made.pagesNotRead)")
                if turner.steps > before { turnedDuring += 1 }
            }
            #expect(turnedDuring >= 20, "pages were turned while only \(turnedDuring) of 30 copies were made")
        }
    }

    @Test("One Search and then one Scan start while pages turn, and both list every match", .timeLimit(.minutes(5)))
    func searchThenScanWhilePagesTurn() async throws {
        try await Self.whilePagesTurn { coord, turner in
            let search = SearchState()
            search.searchModeType = .text
            search.queryText = "Marisol Vance"
            var before = turner.steps
            try await ExportControls.run(search, on: coord)
            #expect(search.results.count == Self.holding, "Search listed \(search.results.count)")
            #expect(turner.steps > before, "the pages stood still during the Search")

            let scan = SearchState()
            scan.searchModeType = .piiScan
            scan.enabledPIICategories = [.email]
            before = turner.steps
            try await ExportControls.run(scan, on: coord)
            #expect(scan.results.count == Self.holding, "Scan listed \(scan.results.count)")
            #expect(turner.steps > before, "the pages stood still during the Scan")
        }
    }
}
