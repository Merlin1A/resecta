import CoreGraphics
import Foundation
import RedactionEngine
import Testing
@testable import ResectaApp

// What the run is told the person left unticked, when Scan is run more than
// once. A second Scan lists every value again under new ids, a boxed one
// unticked because its box is there. The list names what was left open, as
// printed words: not that copy, not a value boxed since, and once each.

@Suite("Run deselection: a second Scan", .tags(.search))
@MainActor
struct RunDeselectionSecondScanTests {

    private static func value(_ text: String, y: CGFloat, ticked: Bool, height: CGFloat = 0.03) -> SearchResult {
        SearchResult(
            pageIndex: 0, normalizedRect: CGRect(x: 0.1, y: y, width: 0.3, height: height),
            matchedText: text, contextSnippet: "…\(text)…", source: .textLayer, term: "Email",
            isSelected: ticked, piiCategory: .email, piiConfidence: 0.9)
    }

    /// Lists `results` as a Scan's, in `session` or in a sheet opened anew,
    /// and applies the ticked ones.
    @discardableResult
    private static func scanAndApply(_ results: [SearchResult], in session: SearchState = SearchState(),
                                     on state: RedactionState, undo: UndoManager? = nil) async throws -> SearchState {
        session.searchModeType = .piiScan
        session.results = results
        session.markScanCompleted()
        state.activeSearch = session
        undo?.beginUndoGrouping()
        let outcome = await state.applyFindings(.selectedSearchResults, undoManager: undo)
        undo?.endUndoGrouping()
        try #require((outcome?.applied ?? 0) + (outcome?.skippedOverlaps ?? 0) > 0, "the apply took the ticked results")
        return session
    }

    private static func leftOpen(_ state: RedactionState) -> [String] {
        (state.runEntryDeselectionSnapshot()?.items ?? []).map(\.matchedText)
    }

    private static func deleteBox(of text: String, on state: RedactionState) throws {
        let box = try #require(state.regions[0]?.first { state.appliedMatchAudit[$0.id]?.matchedText == text }, "\(text) has its box")
        state.removeRegion(box.id, page: 0, undoManager: nil)
    }

    @Test("A boxed value a second Scan lists again is not left unticked, before or after its box is deleted", arguments: [false, true])
    func copyOfABoxedValue(sheetOpenedAgain: Bool) async throws {
        let state = RedactionState()
        let first = try await Self.scanAndApply(
            [Self.value("a", y: 0.8, ticked: true), Self.value("b", y: 0.6, ticked: false), Self.value("c", y: 0.4, ticked: false)], on: state)
        try await Self.scanAndApply(
            [Self.value("a", y: 0.8, ticked: false), Self.value("b", y: 0.6, ticked: false), Self.value("c", y: 0.4, ticked: true)],
            in: sheetOpenedAgain ? SearchState() : first, on: state)
        #expect(Self.leftOpen(state) == ["b"])
        try Self.deleteBox(of: "a", on: state)
        #expect(Self.leftOpen(state) == ["b"], "the value whose box was deleted is not excused")
    }

    @Test("A value whose box was deleted or moved off it before the second list is applied is not left unticked", arguments: [false, true], [false, true])
    func boxGoneBeforeTheSecondApply(sheetOpenedAgain: Bool, moved: Bool) async throws {
        let state = RedactionState()
        let first = try await Self.scanAndApply(
            [Self.value("a", y: 0.8, ticked: true), Self.value("b", y: 0.6, ticked: false), Self.value("c", y: 0.4, ticked: false)], on: state)
        if moved {
            let box = try #require(state.regions[0]?.first)
            state.resizeRegion(box.id, page: 0, newRect: CGRect(x: 0.6, y: 0.1, width: 0.3, height: 0.03), undoManager: nil)
        } else {
            try Self.deleteBox(of: "a", on: state)
        }
        let undo = makeUndoManager()
        try await Self.scanAndApply(
            [Self.value("a", y: 0.8, ticked: false), Self.value("b", y: 0.6, ticked: false), Self.value("c", y: 0.4, ticked: true)],
            in: sheetOpenedAgain ? SearchState() : first, on: state, undo: undo)
        #expect(Self.leftOpen(state) == ["b"])
        undo.undo()
        #expect(Self.leftOpen(state).filter { $0 != "c" } == ["b"], "undoing the second apply does not excuse it either")
    }

    /// A box drawn by hand has no record of a match, so only the lists tell
    /// what it held: a value is unticked there because of the box, or it was
    /// ticked and skipped as covered.
    @Test("A value a hand-drawn box held is not left unticked once that box is deleted, unless the person had left it so before the box",
          arguments: [false, true], [false, true])
    func underAHandDrawnBox(openBefore: Bool, ticked: Bool) async throws {
        let state = RedactionState(), named = openBefore && !ticked ? ["a"] : []
        if openBefore {
            try await Self.scanAndApply([Self.value("a", y: 0.8, ticked: false), Self.value("b", y: 0.6, ticked: true)], on: state)
        }
        let box = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.05, y: 0.78, width: 0.4, height: 0.07), source: .manual)
        state.addRegion(box, page: 0, undoManager: nil)
        try await Self.scanAndApply([Self.value("a", y: 0.8, ticked: ticked), Self.value("c", y: 0.4, ticked: true)], on: state)
        #expect(Self.leftOpen(state) == named)
        state.removeRegion(box.id, page: 0, undoManager: nil)
        #expect(Self.leftOpen(state) == named)
    }

    /// A place with no height overlaps nothing, so only the result's own
    /// record tells that it was boxed.
    @Test("A value listed at a place with no height, applied from its card, is not left unticked, with its box there or deleted")
    func placeWithNoHeight() async throws {
        let state = RedactionState()
        let session = try await Self.scanAndApply(
            [Self.value("a", y: 0.8, ticked: false, height: 0), Self.value("b", y: 0.6, ticked: true), Self.value("d", y: 0.2, ticked: false)], on: state)
        #expect(Self.leftOpen(state) == ["a", "d"])
        let listed = try #require(session.results.first { $0.matchedText == "a" })
        let outcome = await state.applyFindings(.searchResult(id: listed.id), undoManager: nil)
        try #require(outcome?.applied == 1, "the card's Apply placed its box")
        #expect(Self.leftOpen(state) == ["d"])
        try Self.deleteBox(of: "a", on: state)
        #expect(Self.leftOpen(state) == ["d"])
    }

    @Test("A nearby match accepted after a hand-drawn box is not left unticked, with its box there or deleted, or when Scan is run again")
    func acceptedNearbyMatch() async throws {
        let state = RedactionState()
        let session = try await Self.scanAndApply([Self.value("a", y: 0.8, ticked: false), Self.value("b", y: 0.6, ticked: true)], on: state)
        #expect(Self.leftOpen(state) == ["a"])
        let offered = try #require(session.results.first { $0.matchedText == "a" })
        let box = try #require(state.acceptManualDrawNudge(offered, undoManager: nil))
        #expect(Self.leftOpen(state).isEmpty)
        state.removeRegion(box.id, page: 0, undoManager: nil)
        #expect(Self.leftOpen(state).isEmpty)
        try await Self.scanAndApply(
            [Self.value("a", y: 0.8, ticked: false), Self.value("b", y: 0.6, ticked: false), Self.value("c", y: 0.4, ticked: true)], on: state)
        #expect(Self.leftOpen(state).isEmpty)
    }

    @Test("A value left unticked in the first Scan and ticked in the second leaves the list; undoing that apply puts it back")
    func tickedInTheSecondScan() async throws {
        let state = RedactionState()
        let undo = makeUndoManager()
        try await Self.scanAndApply([Self.value("a", y: 0.8, ticked: false), Self.value("b", y: 0.6, ticked: true)], on: state)
        try await Self.scanAndApply([Self.value("a", y: 0.8, ticked: true), Self.value("b", y: 0.6, ticked: false)], on: state, undo: undo)
        #expect(Self.leftOpen(state).isEmpty)
        undo.undo()
        #expect(Self.leftOpen(state) == ["a"])
        undo.redo()
        try Self.deleteBox(of: "a", on: state)
        #expect(Self.leftOpen(state).isEmpty, "boxed from the second Scan, then deleted: not excused")
    }

    @Test("A value both Scans left unticked is named once, and the same words printed elsewhere are another value")
    func leftOpenTwice() async throws {
        let state = RedactionState()
        try await Self.scanAndApply(
            [Self.value("a", y: 0.8, ticked: false), Self.value("a", y: 0.5, ticked: false), Self.value("b", y: 0.3, ticked: true)], on: state)
        try await Self.scanAndApply(
            [Self.value("a", y: 0.8, ticked: false), Self.value("a", y: 0.5, ticked: false), Self.value("c", y: 0.1, ticked: true)], on: state)
        #expect(Self.leftOpen(state) == ["a", "a"])
        let rects = state.runEntryDeselectionSnapshot()?.items.map(\.normalizedRect.minY)
        #expect(rects == [0.8, 0.5], "each print once")
    }

    /// One value printed twice: the first print boxed, the second left open.
    /// The open print's place on the list says nothing of the boxed one.
    @Test("The same words printed twice, one boxed and one left unticked: only the open print is named, before or after the box is deleted",
          arguments: [false, true])
    func repeatedValue(sheetOpenedAgain: Bool) async throws {
        let state = RedactionState()
        let first = try await Self.scanAndApply(
            [Self.value("a", y: 0.8, ticked: true), Self.value("a", y: 0.6, ticked: false), Self.value("c", y: 0.4, ticked: false)], on: state)
        try await Self.scanAndApply(
            [Self.value("a", y: 0.8, ticked: false), Self.value("a", y: 0.6, ticked: false), Self.value("c", y: 0.4, ticked: true)],
            in: sheetOpenedAgain ? SearchState() : first, on: state)
        func places() -> [CGFloat] { (state.runEntryDeselectionSnapshot()?.items ?? []).map(\.normalizedRect.minY) }
        #expect(places() == [0.6])
        try Self.deleteBox(of: "a", on: state)
        #expect(places() == [0.6], "the boxed print is not excused once its box is deleted")
    }

    /// The coverage check lets a box speak for its neighbour's graze only
    /// through a match that was not left open, so a value left open stays on
    /// the list when the next line's box comes to lie over it.
    @Test("A value left unticked stays on the list when a neighbour's box covers it and another Scan lists it again",
          arguments: [false, true])
    func leftOpenUnderANeighboursBox(sheetOpenedAgain: Bool) async throws {
        let state = RedactionState()
        let first = try await Self.scanAndApply(
            [Self.value("a", y: 0.8, ticked: false), Self.value("b", y: 0.6, ticked: true)], on: state)
        let box = try #require(state.regions[0]?.first, "the neighbour has its box")
        state.resizeRegion(box.id, page: 0, newRect: CGRect(x: 0.05, y: 0.55, width: 0.5, height: 0.35), undoManager: nil)
        try await Self.scanAndApply(
            [Self.value("a", y: 0.8, ticked: false), Self.value("b", y: 0.6, ticked: false), Self.value("c", y: 0.2, ticked: true)],
            in: sheetOpenedAgain ? SearchState() : first, on: state)
        #expect(Self.leftOpen(state) == ["a"])
    }
}
