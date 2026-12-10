import Testing
import Foundation
@testable import ResectaApp

/// The pages an observer read, in order. Appended from the observation's
/// change handler, on the thread that writes.
private nonisolated final class PageReadLog: @unchecked Sendable {
    var pages: [Int] = []
}

// The page the editor shows, as its observers see it. An observer is told
// of a change while the change is under way, and on iOS 27 SwiftUI can
// redraw a view inside that notice: what the observer reads then is what
// the view draws, and the view is not told of the same change again. So the
// page is stored before anyone is told, and an observer reads the new page.

@Suite("The page index, as its observers read it")
@MainActor
struct PageIndexObservationTests {

    @Test("An observer told of a page change reads the new page, after every step")
    func anObserverReadsTheNewPage() {
        let document = DocumentState()
        let log = PageReadLog()
        for (from, to) in [(0, 1), (1, 2), (2, 1), (1, 0)] {
            document.currentPageIndex = from
            withObservationTracking { _ = document.currentPageIndex } onChange: {
                log.pages.append(MainActor.assumeIsolated { document.currentPageIndex })
            }
            document.currentPageIndex = to
            #expect(log.pages.last == to, "from \(from) to \(to)")
            #expect(document.currentPageIndex == to)
        }
        #expect(log.pages == [1, 2, 1, 0])
    }

    @Test("A write of the page already held tells no observer, and the next change does")
    func aWriteOfTheSamePageTellsNoOne() {
        let document = DocumentState()
        let log = PageReadLog()
        document.currentPageIndex = 2
        withObservationTracking { _ = document.currentPageIndex } onChange: {
            log.pages.append(MainActor.assumeIsolated { document.currentPageIndex })
        }
        document.currentPageIndex = 2
        #expect(log.pages.isEmpty)
        document.currentPageIndex = 3
        #expect(log.pages == [3])
    }
}
