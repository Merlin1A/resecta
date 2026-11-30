import Foundation
import PDFKit
import Testing
import UIKit
@testable import ResectaApp
@testable import RedactionEngine

/// The page reads the editor asks for its kept plans: one ask at a time for
/// a page, a read that comes back without one not asked for again while the
/// editor holds its document, an ask of another document never holding a
/// page back, and the pages noted for a document dropped with it.
@Suite("Page read asks")
struct PageReadAsksTests {
    @Test("A page is asked for once at a time, and again after a read is held for it")
    func onceAtATime() {
        var asks = PageReadAsks()
        let document = UUID()
        let page = PageReadAsks.Page(document: document, index: 2)
        let first = asks.begin(page), whileOut = asks.begin(page)
        let besideIt = asks.begin(PageReadAsks.Page(document: document, index: 3))
        let redraws = asks.end(page, now: document, held: true)
        let again = asks.begin(page)
        #expect(first)
        #expect(!whileOut, "an ask for the page is out")
        #expect(besideIt, "another page is asked for beside it")
        #expect(redraws, "a held read redraws the page")
        #expect(again, "once the ask ends, the page can be asked for again")
    }

    @Test("A read that comes back without one is not asked for again while its document is open, and is asked for in the next document")
    func aReadThatComesBackWithoutOne() {
        var asks = PageReadAsks()
        let document = UUID()
        let page = PageReadAsks.Page(document: document, index: 0)
        let first = asks.begin(page)
        let redraws = asks.end(page, now: document, held: false)
        let again = asks.begin(page), laterStill = asks.begin(page)
        let otherPage = asks.begin(PageReadAsks.Page(document: document, index: 1))
        let nextDocument = asks.begin(PageReadAsks.Page(document: UUID(), index: 0))
        #expect(first)
        #expect(!redraws, "no read, no redraw")
        #expect(!again && !laterStill, "not asked for again while the document is open")
        #expect(otherPage, "the document's other pages are still asked for")
        #expect(nextDocument, "the same page of another document is asked for")
    }

    @Test("An ask of a document no longer open neither holds back the open document's page, nor redraws, nor notes a read missing")
    func anAskOfAnotherDocument() {
        var asks = PageReadAsks()
        let old = UUID(), open = UUID()
        let oldPage = PageReadAsks.Page(document: old, index: 0)
        let openPage = PageReadAsks.Page(document: open, index: 0)
        let oldAsked = asks.begin(oldPage)
        let openAsked = asks.begin(openPage)
        let endedWithout = asks.end(oldPage, now: open, held: false)
        let notNoted = asks.begin(oldPage)
        let endedHeld = asks.end(oldPage, now: open, held: true)
        let openStillOut = asks.begin(openPage)
        let openRedraws = asks.end(openPage, now: open, held: true)
        #expect(oldAsked)
        #expect(openAsked, "the old document's ask holds nothing back")
        #expect(!endedWithout, "an ask that ends in another document redraws nothing")
        #expect(notNoted, "and notes no read missing")
        #expect(!endedHeld, "a read held then redraws nothing either")
        #expect(!openStillOut, "the open document's ask is still out")
        #expect(openRedraws)
    }

    @Test("The pages noted for a document are dropped once another document's page is asked for, or an ask ends with another document open")
    func notesDroppedWithTheDocument() {
        let old = UUID(), open = UUID()
        let page = PageReadAsks.Page(document: old, index: 0)
        var asks = PageReadAsks()
        _ = asks.begin(page)
        _ = asks.end(page, now: old, held: false)
        let noted = asks.cameBackWithout
        _ = asks.begin(PageReadAsks.Page(document: open, index: 0))
        var ending = PageReadAsks()
        _ = ending.begin(page)
        _ = ending.end(page, now: old, held: false)
        let other = PageReadAsks.Page(document: old, index: 1)
        _ = ending.begin(other)
        _ = ending.end(other, now: open, held: false)
        #expect(noted == [page], "precondition: the page is noted")
        #expect(asks.cameBackWithout.isEmpty, "an ask of the next document drops it")
        #expect(ending.cameBackWithout.isEmpty, "an ask that ends with the next document open drops it")
    }
}

/// The editor's coordinator asks for a page's read through its asks, under
/// the open document's token.
@MainActor
@Suite("The editor asks for a page's read by the open document")
struct PageReadAsksWiringTests {
    @Test("Drawing a page before its read asks for it under the open document's token, again under the next document's, and the plan is made with the read once it is held")
    func theCoordinatorAsksByTheOpenDocument() async throws {
        let first = try OverlayDrawnPlanTests.document()
        let documentState = DocumentState()
        documentState.sourceDocument = first
        let suite = "PageReadAsksWiringTests.theCoordinatorAsksByTheOpenDocument"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let settings = SettingsState(defaults: defaults)
        let state = RedactionState()
        let region = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.5, y: 0.6, width: 0.2, height: 0.03), source: .manual)
        state.addRegion(region, page: 0, undoManager: nil)
        let coordinator = PDFViewCoordinator()
        coordinator.documentState = documentState
        coordinator.redactionState = state
        coordinator.settingsState = settings
        let view = PDFView(frame: CGRect(x: 0, y: 0, width: 300, height: 420))
        view.document = first
        let page = try #require(first.page(at: 0))
        let overlay = try #require(coordinator.pdfView(view, overlayViewFor: page) as? RedactionOverlayView)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 420))
        overlay.frame = window.bounds
        window.addSubview(overlay)
        window.isHidden = false
        overlay.configure(with: [region], selectedIDs: [])
        try #require(documentState.pageReads[0] == nil, "precondition: the page's read is not held")

        // No wait between: no ask can end before these lines run.
        overlay.setNeedsDisplay()
        overlay.boxLayers.applyPendingPass()
        let firstToken = documentState.sourceDocumentToken
        var asks = coordinator.pageReadAsks
        let firstOut = !asks.begin(PageReadAsks.Page(document: firstToken, index: 0))
        #expect(firstOut, "the page's read is asked for under the open document's token")

        documentState.sourceDocument = try OverlayDrawnPlanTests.document()
        let nextToken = documentState.sourceDocumentToken
        try #require(nextToken != firstToken, "precondition: the next document has its own token")
        // As a draw of the page notes it.
        coordinator.noteDrawn(pageIndex: 0, regions: [region])
        asks = coordinator.pageReadAsks
        let nextOut = !asks.begin(PageReadAsks.Page(document: nextToken, index: 0))
        #expect(nextOut, "the same page of the next document is asked for, though the first document's ask is still out")

        for _ in 0..<400 where state.drawnPlans[0]?.madeWithoutRead != false {
            try await Task.sleep(for: .milliseconds(25))
            overlay.boxLayers.applyPendingPass()
        }
        #expect(documentState.pageReads[0] != nil, "the next document's page read is held")
        #expect(state.drawnPlans[0]?.madeWithoutRead == false,
                "the page redraws once its read is held, and its plan is made with the read")
        withExtendedLifetime((coordinator, window)) {}
    }
}
