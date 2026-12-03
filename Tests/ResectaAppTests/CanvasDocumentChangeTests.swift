import PDFKit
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
