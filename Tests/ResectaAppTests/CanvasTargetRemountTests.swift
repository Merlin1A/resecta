import Testing
import SwiftUI
import UIKit
import PDFKit
@testable import ResectaApp

// A canvas scroll request is used once. The canvas leaves and is built again
// (the results screen, then Keep editing; Start Over, then the next document),
// and the canvas built again has a new coordinator, so its record of the
// requests it has handled starts empty. The hosted cases mount the real
// `PDFDocumentView` twice over one `DocumentState` and read the page the
// second canvas shows. A request can also be made while no canvas is mounted:
// the Search sheet stays up while another document imports and on the failed
// screen after it, so a result tapped there asks a canvas that is not there.
// Such a request is the old document's, so the document boundary drops it.

@Suite("A used canvas request is not used again")
@MainActor
struct CanvasTargetRemountTests {

    /// One hosted canvas: its window and the PDF view inside it.
    struct Mounted {
        let window: UIWindow
        let pdfView: FitFlooredPDFView
    }

    private static func mount(_ coord: PipelineCoordinator) async throws -> Mounted {
        let root = PDFDocumentView(isDrawingMode: false, isMultiSelectActive: false)
            .environment(coord.documentState)
            .environment(coord.redactionState)
            .environment(coord.settingsState)
            .environment(coord)
            .environment(ToastQueueManager())
        let controller = UIHostingController(rootView: AnyView(root))
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        } else {
            window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        }
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        await settle()
        let pdfView = try #require(Self.pdfView(in: window), "the canvas is hosted")
        return Mounted(window: window, pdfView: pdfView)
    }

    private static func unmount(_ mounted: Mounted) async {
        mounted.window.rootViewController = nil
        mounted.window.isHidden = true
        await settle()
    }

    private static func pdfView(in view: UIView) -> FitFlooredPDFView? {
        if let found = view as? FitFlooredPDFView { return found }
        for sub in view.subviews {
            if let found = pdfView(in: sub) { return found }
        }
        return nil
    }

    /// Waits half a second with the main actor free. The canvas lets a used
    /// request go on its next turn, a main-actor task; a run loop spun from
    /// inside the test holds the main actor, and that task would wait for the
    /// test to end.
    private static func settle() async {
        try? await Task.sleep(for: .milliseconds(500))
    }

    /// The index of the page the canvas shows.
    private static func shown(_ mounted: Mounted) -> Int? {
        guard let page = mounted.pdfView.currentPage, let doc = mounted.pdfView.document else { return nil }
        return doc.index(for: page)
    }

    private static let box = CGRect(x: 0.1, y: 0.7, width: 0.3, height: 0.05)

    /// A request of each kind, as its writer makes it: the page first, then
    /// the request (the search sheet's rows frame a match to read; the walk
    /// frames a box to work on; the walk's Done returns to the page at fit).
    private static func request(_ zoom: DocumentState.CanvasZoomIntent, page: Int, in document: DocumentState) {
        document.currentPageIndex = page
        switch zoom {
        case .fit:
            document.requestCanvasScroll(toPageIndex: page, normalizedRect: CGRect(x: 0, y: 0, width: 1, height: 1),
                                         zoom: .fit, anchor: .center)
        case .working:
            document.requestCanvasScroll(toPageIndex: page, normalizedRect: box, zoom: .working, anchor: .center)
        case .readability, .none:
            document.requestCanvasScroll(toPageIndex: page, normalizedRect: box, zoom: zoom)
        }
    }

    @Test("Keep editing keeps the page the person moved to after a request",
          arguments: [DocumentState.CanvasZoomIntent.readability, .working, .fit])
    func keepEditingKeepsThePlace(_ zoom: DocumentState.CanvasZoomIntent) async throws {
        let coord = makeLoadedCoordinator(document: makeMultiPagePDFDocument(pages: 5))
        let document = coord.documentState
        let first = try await Self.mount(coord)
        Self.request(zoom, page: 3, in: document)
        await Self.settle()
        #expect(Self.shown(first) == 3, "the request is used")
        #expect(document.pendingCanvasScrollTarget == nil, "used once, then let go")

        // The person moves on, then the results screen takes the canvas away.
        document.currentPageIndex = 1
        await Self.settle()
        #expect(Self.shown(first) == 1)
        await Self.unmount(first)

        // Keep editing: the canvas is built again.
        let again = try await Self.mount(coord)
        #expect(Self.shown(again) == 1, "the canvas built again shows the person's page, not the old request's")
        #expect(document.currentPageIndex == 1)

        // A request made after it comes back is used.
        Self.request(zoom, page: 2, in: document)
        await Self.settle()
        #expect(Self.shown(again) == 2, "a new request is still used")
        await Self.unmount(again)
    }

    @Test("After Start Over the next document opens at its own first page")
    func startOverOpensTheNextDocumentAtItsFirstPage() async throws {
        let coord = makeLoadedCoordinator(document: makeMultiPagePDFDocument(pages: 5))
        let document = coord.documentState
        let first = try await Self.mount(coord)
        // The walk's Done: back to its start page, at fit.
        Self.request(.fit, page: 3, in: document)
        await Self.settle()
        #expect(Self.shown(first) == 3, "the request is used")
        await Self.unmount(first)

        document.resetForStartOver(redactionState: coord.redactionState, coordinator: coord)
        document.sourceDocument = makeMultiPagePDFDocument(pages: 5)
        document.phase = .editing

        let next = try await Self.mount(coord)
        #expect(Self.shown(next) == 0, "the next document opens at its first page")
        #expect(document.currentPageIndex == 0)
        await Self.unmount(next)
    }

    @Test("A request no canvas has used does not cross Start Over")
    func anUnusedRequestDoesNotCrossStartOver() {
        let coord = makeLoadedCoordinator(document: makeMultiPagePDFDocument(pages: 5))
        let document = coord.documentState
        // A Search result tapped on the failed screen: no canvas is mounted.
        Self.request(.readability, page: 3, in: document)
        document.resetForStartOver(redactionState: coord.redactionState, coordinator: coord)
        #expect(document.pendingCanvasScrollTarget == nil, "the old document's request is dropped")
    }

    @Test("A request no canvas has used does not reach a replacement document")
    func anUnusedRequestDoesNotReachTheNextDocument() {
        let coord = makeLoadedCoordinator(document: makeMultiPagePDFDocument(pages: 5))
        let document = coord.documentState
        // A Search result tapped while another document imports.
        Self.request(.readability, page: 3, in: document)
        document.sourceDocument = makeMultiPagePDFDocument(pages: 5)
        #expect(document.pendingCanvasScrollTarget == nil, "the old document's request is dropped")
        // The same document set again is no boundary: a request survives it.
        Self.request(.readability, page: 2, in: document)
        let same = document.sourceDocument
        document.sourceDocument = same
        #expect(document.pendingCanvasScrollTarget?.pageIndex == 2)
    }
}
