import Foundation
import Testing
@testable import ResectaApp

/// The page reads the editor asks for its kept plans: one ask at a time for
/// a page, a read that comes back without one not asked for again while its
/// document is open, and an ask of another document never holding a page
/// back.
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
}
