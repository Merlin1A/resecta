import PDFKit
import SwiftUI
import Testing
import UIKit
@testable import ResectaApp

/// A canvas belongs to its document: when the editor's document changes, the
/// coordinator keeps no canvas of the old one to answer for the new one.
@MainActor
@Suite("The canvases leave with their document")
struct CanvasDocumentChangeTests {
    @Test("A canvas of the old document does not answer the box-place probe for a page of the next document")
    func oldCanvasLeavesWithItsDocument() throws {
        let first = try OverlayDrawnPlanTests.document()
        let next = try OverlayDrawnPlanTests.document()
        let documentState = DocumentState()
        documentState.sourceDocument = first
        let coordinator = PDFViewCoordinator()
        coordinator.documentState = documentState
        coordinator.redactionState = RedactionState()
        let view = PDFView(frame: CGRect(x: 0, y: 0, width: 300, height: 420))
        coordinator.assign(first, to: view)
        // The canvases are made here, by hand: PDFKit makes none for the next document.
        view.pageOverlayViewProvider = nil
        let page = try #require(first.page(at: 0))
        _ = try #require(coordinator.pdfView(view, overlayViewFor: page) as? RedactionOverlayView)
        try #require(coordinator.boxPlaceProbeFailures() == [0], "precondition: an unplaced canvas answers as failed")

        documentState.sourceDocument = next
        coordinator.assign(next, to: view)
        #expect(coordinator.boxPlaceProbeFailures().isEmpty,
                "the first document's canvas still answers for page 1 of the next")
        withExtendedLifetime(coordinator) {}
    }
}

/// Closing a document (Home, Close, Start Over) takes it out of the canvas on
/// the next main-actor turn. Inside `updateUIView` PDFKit's inner view resigns
/// first responder in the middle of SwiftUI's own update, which can loop
/// without end: the app froze on Home.
@MainActor
@Suite("A closed document leaves the canvas after the update, not inside it")
struct CanvasCloseReleaseTests {
    /// The call stacks of the document changes one PDF view announced.
    private final class Stacks: @unchecked Sendable {
        var all: [[String]] = []
    }

    private static func canvas(in view: UIView) -> FitFlooredPDFView? {
        if let found = view as? FitFlooredPDFView { return found }
        return view.subviews.lazy.compactMap { canvas(in: $0) }.first
    }

    private static func settle() async {
        try? await Task.sleep(for: .milliseconds(500))
    }

    @Test("Closing releases the document outside updateUIView", .timeLimit(.minutes(1)))
    func closeReleasesOutsideTheUpdate() async throws {
        let coord = makeLoadedCoordinator(document: makeMultiPagePDFDocument(pages: 2))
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
        await Self.settle()
        let canvas = try #require(Self.canvas(in: window), "the canvas is hosted")
        try #require(canvas.document != nil, "precondition: the canvas shows the document")

        // PDFKit posts this while it replaces the document, before it lets
        // the old one go: the stack here is the release's own.
        let stacks = Stacks()
        let token = NotificationCenter.default.addObserver(
            forName: .PDFViewDocumentChanged, object: canvas, queue: nil
        ) { _ in stacks.all.append(Thread.callStackSymbols) }
        coord.documentState.resetForStartOver(redactionState: coord.redactionState, coordinator: coord)
        await Self.settle()
        NotificationCenter.default.removeObserver(token)

        #expect(canvas.document == nil, "the closed document has left the canvas")
        let stack = try #require(stacks.all.first, "the canvas let the document go")
        #expect(stacks.all.count == 1)
        // The app's own frames carry the module and the type, mangled or
        // not. The control: a known frame of the release is named, so the
        // next line can fail. PDFKit has a private class of the same name,
        // so only the app's frames count.
        func appFrame(_ frame: String, _ type: String) -> Bool {
            frame.contains("ResectaApp") && frame.contains(type)
        }
        try #require(stack.contains { appFrame($0, "PDFViewCoordinator") && $0.contains("assign") },
                     "the stack names the release's own frame")
        #expect(!stack.contains { appFrame($0, "PDFDocumentView") },
                "the document was released inside SwiftUI's update")
    }

    @Test("A document opened before the turn runs is not taken out")
    func aDocumentOpenedAtOnceStays() async {
        let first = makeTestPDFDocument()
        let next = makeTestPDFDocument()
        let documentState = DocumentState()
        documentState.sourceDocument = first
        let coordinator = PDFViewCoordinator()
        coordinator.documentState = documentState
        let view = PDFView(frame: CGRect(x: 0, y: 0, width: 300, height: 420))
        coordinator.assign(first, to: view)

        documentState.sourceDocument = nil
        coordinator.releaseAfterUpdate(from: view)
        #expect(view.document === first, "nothing is released inside the caller's turn")
        documentState.sourceDocument = next
        coordinator.assign(next, to: view)
        await Self.settle()
        #expect(view.document === next)
    }
}
