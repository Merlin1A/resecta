import Testing
import Foundation
import CoreGraphics
@testable import ResectaApp
import RedactionEngine

// The sheet's ✓ markers are derived from the live document, never stored
// apart from it: a result is applied while its applied region is live, and
// covered while a live region covers it. An unrelated edit cannot wipe a
// marker, an undo removes it, and a redo brings it back.
@Suite("Applied markers derived from the live regions", .tags(.search))
@MainActor
struct AppliedMarkerDerivationTests {

    private func session() -> SearchState {
        let state = SearchState(defaults: makeScratchDefaults().0)
        state.results = (0..<3).map { index in
            SearchResult(
                pageIndex: 0,
                normalizedRect: CGRect(x: 0.1, y: 0.1 + 0.2 * CGFloat(index), width: 0.2, height: 0.03),
                matchedText: "alpha", contextSnippet: "…alpha…", source: .textLayer, term: "alpha")
        }
        return state
    }

    @Test("A strip-applied result stays marked through an unrelated edit")
    func unrelatedEditKeepsTheMarker() async throws {
        let redaction = RedactionState()
        let search = session()
        redaction.activeSearch = search
        let third = try #require(search.results.last)

        _ = await redaction.applyFindings(.searchResult(id: third.id), undoManager: nil)
        redaction.addRegion(RedactionRegion(
            id: UUID(), normalizedRect: CGRect(x: 0.6, y: 0.8, width: 0.2, height: 0.1), source: .manual),
            page: 0, undoManager: nil)

        #expect(redaction.derivedSearchMarkers(for: search.results).applied == [third.id])
    }

    @Test("Undo unmarks an applied result and redo marks it again")
    func undoAndRedoFollowTheRegion() async throws {
        let redaction = RedactionState()
        let search = session()
        redaction.activeSearch = search
        let first = try #require(search.results.first)
        let undo = makeUndoManager()

        undo.beginUndoGrouping()
        _ = await redaction.applyFindings(.searchResult(id: first.id), undoManager: undo)
        undo.endUndoGrouping()
        #expect(redaction.derivedSearchMarkers(for: search.results).applied == [first.id])

        undo.undo()
        #expect(redaction.derivedSearchMarkers(for: search.results).applied.isEmpty)
        undo.redo()
        #expect(redaction.derivedSearchMarkers(for: search.results).applied == [first.id])
    }

    @Test("A result a live region covers reads covered, and one it does not reads neither")
    func coveredFollowsTheLiveRegions() throws {
        let redaction = RedactionState()
        let search = session()
        let first = try #require(search.results.first)
        redaction.addRegion(RedactionRegion(
            id: UUID(), normalizedRect: first.normalizedRect.insetBy(dx: -0.01, dy: -0.01), source: .manual),
            page: 0, undoManager: nil)

        let markers = redaction.derivedSearchMarkers(for: search.results)
        #expect(markers.covered == [first.id])
        #expect(markers.applied.isEmpty)
    }

    // MARK: - Applied only while one of its own boxes covers it

    private typealias Desk = RedactionStateMendTests.Desk
    private static func line(_ x: CGFloat, _ y: CGFloat) -> SearchResult { RedactionStateMendTests.line(x, y) }
    private static func around(_ result: SearchResult, by margin: CGFloat = 0.01) -> CGRect {
        RedactionStateMendTests.around(result, by: margin)
    }

    /// The left half of `result`'s box: no longer holds the whole word.
    private static func halfOff(_ result: SearchResult) -> CGRect {
        let word = result.normalizedRect
        return CGRect(x: word.minX, y: word.minY, width: word.width / 2, height: word.height)
    }

    private static let clear = CGRect(x: 0.5, y: 0.2, width: 0.2, height: 0.03)

    @Test("A card Apply's box pulled half off its word: Apply is live again, and a second Apply makes a new box")
    func pulledHalfOffReadsUnapplied() async throws {
        let one = Self.line(0.1, 0.8)
        let desk = Desk([one])
        desk.current(one)
        await desk.cardApply(one)
        desk.redaction.refreshSearchMarkers(on: desk.search)
        #expect(desk.search.appliedResultIDs == [one.id])
        #expect(desk.search.currentMatchAppliedOrCovered, "Applied, with Apply dimmed")
        let own = try #require(desk.region(of: one))

        desk.redaction.resizeRegion(own, page: 0, newRect: Self.halfOff(one), undoManager: nil)
        desk.redaction.refreshSearchMarkers(on: desk.search)
        #expect(desk.search.appliedResultIDs.isEmpty, "no tick on the row")
        #expect(desk.search.coveredResultIDs.isEmpty)
        #expect(!desk.search.currentMatchAppliedOrCovered, "Apply is live")

        let outcome = await desk.apply(one)
        #expect(outcome?.applied == 1, "a new box over the word")
        desk.redaction.refreshSearchMarkers(on: desk.search)
        #expect(desk.search.appliedResultIDs == [one.id], "Applied again")
        #expect(desk.redaction.regions[0]?.count == 2)
        #expect(desk.redaction.regions[0]?.first { $0.id == own }?.normalizedRect == Self.halfOff(one),
                "the pulled box stays where the person left it")
    }

    @Test("A card Apply's box pulled clear of its word while a drawn box covers it: the word reads covered")
    func pulledClearUnderADrawnBoxReadsCovered() async throws {
        let one = Self.line(0.1, 0.8)
        let desk = Desk([one])
        desk.current(one)
        await desk.cardApply(one)
        let own = try #require(desk.region(of: one))
        desk.box(Self.around(one))

        desk.redaction.resizeRegion(own, page: 0, newRect: Self.clear, undoManager: nil)
        let markers = desk.redaction.derivedSearchMarkers(for: desk.search.results)
        #expect(markers.applied.isEmpty, "no tick on the row")
        #expect(markers.covered == [one.id], "the drawn box holds the word: Apply stays dimmed")
    }

    @Test("Undo of the resize that pulled the box off marks the result applied again")
    func undoOfThePullMarksItAgain() async throws {
        let one = Self.line(0.1, 0.8)
        let desk = Desk([one])
        desk.current(one)
        await desk.cardApply(one)
        let own = try #require(desk.region(of: one))

        desk.undo.beginUndoGrouping()
        desk.redaction.resizeRegion(own, page: 0, newRect: Self.halfOff(one), undoManager: desk.undo)
        desk.undo.endUndoGrouping()
        #expect(desk.redaction.derivedSearchMarkers(for: desk.search.results).applied.isEmpty)

        desk.undo.undo()
        #expect(desk.redaction.derivedSearchMarkers(for: desk.search.results).applied == [one.id])
    }

    @Test("The gates still count a result whose own box was pulled off its word as applied")
    func theGatesStillCountItApplied() async throws {
        let one = Self.line(0.1, 0.8)
        let other = Self.line(0.1, 0.6)
        let desk = Desk([one, other])
        desk.current(one)
        await desk.cardApply(one)
        let own = try #require(desk.region(of: one))
        desk.redaction.pendingRunDeselectionParts = [(session: UUID(), snapshot: .init(items: [one, other], totalCount: 2))]

        desk.redaction.resizeRegion(own, page: 0, newRect: Self.clear, undoManager: nil)
        #expect(desk.redaction.derivedSearchMarkers(for: desk.search.results).applied.isEmpty, "the sheet's markers")
        #expect(desk.redaction.liveAppliedSearchResultIDs == [one.id], "the gates' join")
        #expect(desk.redaction.runEntryDeselectionSnapshot()?.items.map(\.id) == [other.id],
                "not filed as a result the person chose to keep")
    }

    @Test("A wrapped match with one line's box pulled off: not applied; a second Apply boxes that line only")
    func wrappedMatchWithOneLinePulledOff() async throws {
        let (lead, tail) = RedactionStateMendTests.wrapped()
        let desk = Desk([lead, tail])
        desk.current(lead)
        await desk.cardApply(lead)
        let leadBox = try #require(desk.region(of: lead))
        let tailBox = try #require(desk.region(of: tail))
        desk.redaction.refreshSearchMarkers(on: desk.search)
        #expect(desk.search.isMatchAppliedOrCovered(lead.id))

        desk.redaction.resizeRegion(tailBox, page: 0, newRect: Self.halfOff(tail), undoManager: nil)
        desk.redaction.refreshSearchMarkers(on: desk.search)
        #expect(desk.search.appliedResultIDs == [lead.id])
        #expect(!desk.search.isMatchAppliedOrCovered(lead.id), "the match is not applied")
        #expect(!desk.search.currentMatchAppliedOrCovered, "Apply is live")

        let outcome = await desk.apply(lead)
        #expect(outcome?.applied == 1, "one new box")
        #expect(outcome?.coveredResultIDs == [lead.id], "the covered line is skipped")
        let made = try #require(desk.redaction.regions[0]?.first { ![leadBox, tailBox].contains($0.id) })
        #expect(desk.redaction.appliedMatchAudit[made.id]?.resultID == tail.id, "on the uncovered line")
        desk.redaction.refreshSearchMarkers(on: desk.search)
        #expect(desk.search.appliedResultIDs == [lead.id, tail.id], "both lines ticked")
        #expect(desk.search.isMatchAppliedOrCovered(lead.id), "applied again")
    }
}
