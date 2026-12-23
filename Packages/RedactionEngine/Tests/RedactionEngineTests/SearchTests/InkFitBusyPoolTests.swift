import Testing
import Foundation
import PDFKit
@testable import RedactionEngine

// The ink fit on a busy task pool (`PageImageInkFitTests`): its renders run on
// the search's own thread and no fit waits on a page read, so searches with
// more fits than the pool has threads leave other work moving, a cancelled
// search stops fitting, and a read that timed out is read again next time.

@Suite("Ink fit: a busy task pool")
struct InkFitBusyPoolTests {
    /// The statement as pictures under a hidden text layer
    /// (`TestFixtures.pictureUnderHiddenLayer`) with a mark in a blank corner
    /// of each page. Every caller gives a `dpi` no other caller has (301 to
    /// 306; 300 is other fixtures' own): the picture's width and height are in
    /// a page's content key, so its keys (and any stall set on them) are no
    /// other test's, whichever test runs first or beside it. The mark alone
    /// does not do that: of the picture's bytes the key holds the length only.
    static func export(mark: CGRect, dpi: CGFloat) async throws -> Data {
        let data = try TestFixtures.sampleStatementPDF()
        let pages = try #require(PDFDocument(data: data)).pageCount
        var regions: [Int: [RedactionRegion]] = [:]
        for index in 0..<pages { regions[index] = [RedactionRegion(id: UUID(), normalizedRect: mark, source: .manual)] }
        let url = try TestFixtures.pictureUnderHiddenLayerFile(data, regions: regions, dpi: dpi)
        defer { try? FileManager.default.removeItem(at: url) }
        return try Data(contentsOf: url)
    }

    /// The text layer only: no recognition leg (its Vision reads would be
    /// the time measured, not the fits).
    static var layerOnly: SearchOptions { var options = SearchOptions(); options.includeOCR = false; return options }

    static func search(_ doc: PDFDocument, _ mode: SearchMode, searcher: DocumentSearcher = DocumentSearcher()) async -> [SearchResult] {
        var out: [SearchResult] = []
        for await result in searcher.search(SendablePDFDocument(doc), mode: mode, progress: { _, _ in }) { out.append(result) }
        return out
    }

    /// How many searches are running at once: a search runs from its first
    /// hit to its end, and the most at any moment is kept.
    final class AtOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var now = 0, most = 0
        func began() { lock.withLock { now += 1; most = max(most, now) } }
        func ended() { lock.withLock { now -= 1 } }
        var peak: Int { lock.withLock { most } }
    }

    @Test("More hidden-layer searches than the task pool has threads fit side by side, not one at a time, and a regex scan beside them cancels promptly")
    func busyPoolLeavesOtherWorkMoving() async throws {
        let data = try await Self.export(mark: CGRect(x: 0.013, y: 0.011, width: 0.019, height: 0.008), dpi: 301)
        // The pages read first (as each search's first page read would), so
        // the searches below spend their time fitting.
        let reader = try #require(PDFDocument(data: data))
        for index in 0..<reader.pageCount { if let page = reader.page(at: index) { await DocumentSearcher.prepareInkFit(page) } }
        // No stall seam: the real renders and draw locks. One search alone first.
        let aloneStarted = Date()
        // A letter on most words: hundreds of fits a search.
        let mode = SearchMode.text("e", options: Self.layerOnly)
        let alone = await Self.search(try #require(PDFDocument(data: data)), mode)
        let aloneSeconds = Date().timeIntervalSince(aloneStarted)
        let count = ProcessInfo.processInfo.activeProcessorCount + 4
        let finished = OCRLegConcurrencyTests.ResultBox(), degraded = OCRLegConcurrencyTests.ResultBox()
        let atOnce = AtOnce()
        let started = Date()
        let searches = Task {
            await withTaskGroup(of: Int.self) { group in
                for _ in 0..<count {
                    group.addTask {
                        // A document of each search's own (no shared PDF objects).
                        guard let doc = PDFDocument(data: data) else { return 0 }
                        var results: [SearchResult] = []
                        let stream = DocumentSearcher().search(SendablePDFDocument(doc), mode: mode, progress: { _, _ in })
                        for await result in stream {
                            if results.isEmpty { atOnce.began() }
                            results.append(result)
                        }
                        if !results.isEmpty { atOnce.ended() }
                        degraded.add(results.filter(\.inkFitDegraded).count)
                        return results.count
                    }
                }
                for await hits in group { finished.add(hits) }
            }
        }
        // An unrelated regex scan, started while the searches fit and
        // cancelled at once: it returns only once a pool thread runs it. A
        // pool held by waits frees a thread for it only after
        // count - cores + 1 searches end; a pool that moves runs it within
        // the first search's time.
        try await Task.sleep(for: .milliseconds(300))
        let plain = SendablePDFDocument(try #require(PDFDocument(data: try TestFixtures.sampleStatementPDF())))
        let cancelled = ContinuousClock.now
        let scan = Task {
            var n = 0
            for await _ in DocumentSearcher().search(plain, mode: .regex("[0-9]{2}", options: Self.layerOnly), progress: { _, _ in }) { n += 1 }
            return n
        }
        scan.cancel()
        _ = await scan.value
        let waited = ContinuousClock.now - cancelled
        let finishedBeforeScan = finished.count
        #expect(finishedBeforeScan == 0,
                "the cancelled regex scan returned (after \(waited)) only once \(finishedBeforeScan) of \(count) fitting searches had finished")
        // Bounded: a pool held by waits on a lane would finish late or never.
        let deadline = Date().addingTimeInterval(120)
        while finished.count < count, Date() < deadline { try await Task.sleep(for: .milliseconds(200)) }
        let together = Date().timeIntervalSince(started)
        #expect(finished.count == count, "\(finished.count) of \(count) searches finished in 120 s")
        // Side by side, not one at a time: more searches run at once than
        // the pool has threads, which only searches that wait without
        // holding a thread can do. Searches held to one at a time run one;
        // searches that each hold a thread while they wait run at most as
        // many as the pool has threads. How long they take together is for
        // the timing runs on an optimised build, not this test (a debug
        // build's time is no measure of a stall).
        let threads = ProcessInfo.processInfo.activeProcessorCount
        #expect(atOnce.peak >= threads + 1,
                "at most \(atOnce.peak) of \(count) searches ran at once; the pool has \(threads) threads")
        #expect(finished.hits == alone.count * count, "every search returns the hits one alone does: \(finished.hits) of \(alone.count * count)")
        // Reported, not judged (a degraded box holds its word; how many
        // degrade under load is measured here).
        print("busy-pool: alone \(aloneSeconds) s, \(alone.filter(\.inkFitDegraded).count) of \(alone.count) degraded; "
              + "\(count) together \(together) s, \(atOnce.peak) at once, \(degraded.hits) of \(finished.hits) degraded; regex cancel \(waited)")
        searches.cancel()
    }

    @Test("A hidden-layer search cancelled while it fits returns promptly: its remaining words are not rendered")
    func cancelledSearchStopsFitting() async throws {
        let data = try await Self.export(mark: CGRect(x: 0.015, y: 0.013, width: 0.016, height: 0.009), dpi: 302)
        let doc = try #require(PDFDocument(data: data))
        for index in 0..<doc.pageCount { if let page = doc.page(at: index) { await DocumentSearcher.prepareInkFit(page) } }
        let shared = SendablePDFDocument(doc)
        // A letter on nearly every word: far more fits than the wait below allows.
        let search = Task {
            var n = 0
            for await _ in DocumentSearcher().search(shared, mode: .text("e", options: Self.layerOnly), progress: { _, _ in }) { n += 1 }
            return n
        }
        try await Task.sleep(for: .milliseconds(400))
        let cancelled = ContinuousClock.now
        search.cancel()
        _ = await search.value
        let waited = ContinuousClock.now - cancelled
        #expect(waited < .milliseconds(500), "the cancelled search took \(waited) to return; one render is a few ms")
    }

    @Test("A page with a draw that has not returned is not drawn again from another copy; another page still draws")
    func hungDrawIsNotRepeated() async throws {
        let data = try await Self.export(mark: CGRect(x: 0.017, y: 0.012, width: 0.015, height: 0.008), dpi: 303)
        // Two documents of the same content (two private copies, one page
        // content key), and another page of it.
        let one = try #require(PDFDocument(data: data)), two = try #require(PDFDocument(data: data))
        let first = try #require(PrivatePDFCopies.shared.copy(of: one)?.page(at: 1))
        let second = try #require(PrivatePDFCopies.shared.copy(of: two)?.page(at: 1))
        let elsewhere = try #require(PrivatePDFCopies.shared.copy(of: two)?.page(at: 2))
        let key = Int.random(in: 1...Int.max), otherKey = Int.random(in: 1...Int.max)
        let a = InkFitPage(first), b = InkFitPage(second), c = InkFitPage(elsewhere)
        try #require(a.drawLock !== b.drawLock, "each copy has its own draw lock")
        // A draw of the page that does not return in time (held until the
        // test releases it, judged hung past 0.3 s), on a thread of its own.
        let began = DispatchSemaphore(value: 0), stalled = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            _ = DocumentSearcher.drawn(a, key: key, hungAfter: 0.3) { began.signal(); _ = release.wait(timeout: .now() + 120) }
            stalled.signal()
        }
        // Past the hung bound after the draw began (a busy run can start it late).
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { began.wait(); done.resume() }
        }
        try await Task.sleep(for: .milliseconds(600))
        // The same page from the other copy: not drawn, while the draw is
        // still held (so the skip did not wait for it).
        let again: Bool? = DocumentSearcher.drawn(b, key: key, hungAfter: 0.3) { true }
        #expect(again == nil, "the page with a hung draw was drawn again from another copy")
        // Another page of that copy still draws.
        let other: Bool? = DocumentSearcher.drawn(c, key: otherKey, hungAfter: 0.3) { true }
        #expect(other == true, "another page did not draw beside the hung one")
        release.signal()
        // Once the slow draw returns (as a failed render would), the page draws again.
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { stalled.wait(); done.resume() }
        }
        let after: Bool? = DocumentSearcher.drawn(b, key: key, hungAfter: 0.3) { true }
        #expect(after == true, "the page did not draw after its slow draw returned")
    }

    @Test("A page whose read timed out in one search is read again by later ones, which fit it, not degraded")
    func timedOutReadIsReadAgainNextSearch() async throws {
        let data = try await Self.export(mark: CGRect(x: 0.012, y: 0.014, width: 0.018, height: 0.007), dpi: 304)
        let doc = try #require(PDFDocument(data: data))
        let page = try #require(doc.page(at: 0)), cgPage = try #require(page.pageRef)
        let key = InkTokenCache.key(page: page, cgPage: cgPage, visual: page.bounds(for: .cropBox).size)
        let mode = SearchMode.text("Hartwell", options: Self.layerOnly)
        // Search 1: the page's read stalls past its wait.
        DocumentSearcher.inkFitInjectedStalls.set((3.0, 0.5), for: key)
        let first = await Self.search(doc, mode).filter { $0.pageIndex == 0 }
        DocumentSearcher.inkFitInjectedStalls.set(nil, for: key)
        try #require(!first.isEmpty)
        #expect(first.allSatisfy { $0.inkFitDegraded }, "with its read stalled, the page's boxes are degraded")
        #expect(InkTokenCache.shared.value(for: key) == nil, "the stalled read leaves nothing cached")
        // Later searches, with the read working, await the read again and
        // fit (a busy run's Vision lane can make one of them wait past its
        // read's limit too; the page is never left enveloped for good).
        var later: [SearchResult] = []
        for _ in 0..<3 {
            later = await Self.search(doc, mode).filter { $0.pageIndex == 0 }
            if !later.isEmpty, later.allSatisfy({ !$0.inkFitDegraded }) { break }
        }
        #expect(later.count == first.count, "a later search returns the same words")
        // On the iOS 27 simulator two of these words' fits are degraded with
        // no stall at all (PageImageInkFitTests.expectsEveryFitNotDegraded).
        if PageImageInkFitTests.expectsEveryFitNotDegraded {
            withKnownIssue("On the Mac host a later search's read can still be degraded: macOS's Vision reads the page, and how long it takes varies", isIntermittent: true) {
                #expect(later.allSatisfy { !$0.inkFitDegraded }, "a later search fits the page: \(later.map(\.inkFitDegraded))")
            } when: { HostRun.isMac } matching: { issue in
                issue.comments.contains { $0.rawValue.hasPrefix("a later search fits the page: ") }
            }
        }
        #expect(InkTokenCache.shared.value(for: key)?.isEmpty == false, "a later search read the page")
    }
}
