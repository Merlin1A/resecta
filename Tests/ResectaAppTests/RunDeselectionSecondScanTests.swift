import CoreGraphics
import Foundation
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// What the run is told the person left unticked, when Scan is run more than
// once. A second Scan lists every value again under new ids, a boxed one
// unticked because its box is there. The list names what was left open, as
// printed words: not that copy, not a value boxed since, and once each.

@Suite("Run deselection: a second Scan", .tags(.search))
@MainActor
struct RunDeselectionSecondScanTests {

    private static func value(_ text: String, y: CGFloat, ticked: Bool, height: CGFloat = 0.03) -> SearchResult {
        value(text, at: CGRect(x: 0.1, y: y, width: 0.3, height: height), ticked: ticked)
    }

    /// With `match`, one line of a match that wraps: each line is listed with the match's words.
    private static func value(_ text: String, at box: CGRect, ticked: Bool, match: UUID? = nil) -> SearchResult {
        SearchResult(
            pageIndex: 0, normalizedRect: box,
            matchedText: text, contextSnippet: "…\(text)…", source: .textLayer, term: "Email",
            isSelected: ticked, piiCategory: .email, piiConfidence: 0.9, occurrenceID: match)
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

    // MARK: - One print listed in two boxes
    //
    // On a scanned page with a hidden text layer, a Scan lists a word in the box
    // fitted to its ink, or, when the ink could not be read in time, in the wide
    // box the ink must lie in. Two Scans of one page can so list one print in
    // two boxes, the fitted one a small part of the wide one.

    /// A word on a US Letter page, in points: its hidden glyphs' box, and how
    /// far its ink lies from them.
    nonisolated struct Word: Sendable, CustomTestStringConvertible {
        let width: CGFloat, height: CGFloat, drift: CGSize
        var testDescription: String { "\(width) by \(height) pt, ink \(drift.width) pt along and \(drift.height) pt up" }

        private func onPage(_ box: CGRect) -> CGRect {
            CGRect(x: box.minX / 612, y: box.minY / 792, width: box.width / 612, height: box.height / 792)
        }

        private func glyphs(_ y: CGFloat) -> CGRect { CGRect(x: 72, y: y, width: width, height: height) }

        func fitted(_ y: CGFloat) -> CGRect { onPage(glyphs(y).offsetBy(dx: drift.width, dy: drift.height)) }
        func wide(_ y: CGFloat) -> CGRect { onPage(DocumentSearcher.driftBound(around: glyphs(y))) }
        func boxes(_ y: CGFloat, wideFirst: Bool) -> (first: CGRect, second: CGRect) {
            wideFirst ? (wide(y), fitted(y)) : (fitted(y), wide(y))
        }
    }

    /// Words 60 to 250 points wide, their ink on the hidden glyphs or as far
    /// from them as was measured.
    nonisolated static let words: [Word] = [(60, 10), (100, 12), (180, 12), (250, 14)].flatMap { width, height in
        [CGSize.zero, CGSize(width: 28.7, height: 7.1)].map { Word(width: width, height: height, drift: $0) }
    }

    @Test("The two boxes share under a fifth of both together, and the fitted one lies in the wide one", arguments: words)
    func wideAndFittedBoxes(_ word: Word) {
        let fitted = word.fitted(600), wide = word.wide(600)
        #expect(DetectionSweep.intersectionOverUnion(fitted, wide) < 0.2)
        #expect(wide.contains(fitted))
    }

    /// Which box the first Scan lists and whether the box placed for it is
    /// deleted before the second list is applied, or after.
    nonisolated enum TwoBoxes: CaseIterable, Sendable {
        case fittedFirst, fittedFirstBoxGoneEarly, wideFirst, wideFirstBoxGoneEarly
        var wideFirst: Bool { self == .wideFirst || self == .wideFirstBoxGoneEarly }
        var goneEarly: Bool { self == .fittedFirstBoxGoneEarly || self == .wideFirstBoxGoneEarly }
    }

    @Test("A boxed value the second Scan lists in the other box is not left unticked, before or after its box is deleted",
          arguments: words, TwoBoxes.allCases)
    func boxedValueListedInTheOtherBox(_ word: Word, _ boxes: TwoBoxes) async throws {
        let state = RedactionState()
        let (first, second) = word.boxes(600, wideFirst: boxes.wideFirst)
        try await Self.scanAndApply([Self.value("a", at: first, ticked: true), Self.value("b", y: 0.3, ticked: false)], on: state)
        if boxes.goneEarly { try Self.deleteBox(of: "a", on: state) }
        try await Self.scanAndApply(
            [Self.value("a", at: second, ticked: false), Self.value("b", y: 0.3, ticked: false), Self.value("c", y: 0.1, ticked: true)], on: state)
        #expect(Self.leftOpen(state) == ["b"])
        if !boxes.goneEarly { try Self.deleteBox(of: "a", on: state) }
        #expect(Self.leftOpen(state) == ["b"], "the value whose box was deleted is not excused")
    }

    /// Ticked in the second list and skipped, because a box drawn by hand holds
    /// it: no record of a box names it, only the tick.
    @Test("A value left unticked in one box and ticked in the other leaves the list", arguments: words, [false, true])
    func tickedInTheOtherBox(_ word: Word, wideFirst: Bool) async throws {
        let state = RedactionState()
        let (first, second) = word.boxes(600, wideFirst: wideFirst)
        try await Self.scanAndApply([Self.value("a", at: first, ticked: false), Self.value("b", y: 0.3, ticked: true)], on: state)
        #expect(Self.leftOpen(state) == ["a"])
        let box = RedactionRegion(id: UUID(), normalizedRect: word.wide(600).insetBy(dx: -0.01, dy: -0.01), source: .manual)
        state.addRegion(box, page: 0, undoManager: nil)
        try await Self.scanAndApply([Self.value("a", at: second, ticked: true), Self.value("c", y: 0.1, ticked: true)], on: state)
        #expect(Self.leftOpen(state).isEmpty)
        state.removeRegion(box.id, page: 0, undoManager: nil)
        #expect(Self.leftOpen(state).isEmpty, "ticked, so not excused once the drawn box is deleted")
    }

    /// The spare name would excuse the other print of the same words.
    @Test("A value two Scans left unticked, each in its own box, is named once, and excuses no other print of its words",
          arguments: words, [false, true])
    func leftOpenInBothBoxes(_ word: Word, wideFirst: Bool) async throws {
        let state = RedactionState()
        let (first, second) = word.boxes(600, wideFirst: wideFirst)
        try await Self.scanAndApply(
            [Self.value("a", at: first, ticked: false), Self.value("a", at: word.fitted(300), ticked: true)], on: state)
        try await Self.scanAndApply(
            [Self.value("a", at: second, ticked: false), Self.value("a", at: word.fitted(300), ticked: false),
             Self.value("c", y: 0.1, ticked: true)], on: state)
        try Self.deleteBox(of: "a", on: state)
        #expect(state.runEntryDeselectionSnapshot()?.items.map(\.normalizedRect) == [first], "the open print, once")
    }

    // Named limits: the wide box cannot tell the print it stands for from the
    // same words on the next line. A value left open there is then not named,
    // so the checks report it, though it was left open on purpose. The other
    // way round, a value would go unreported.

    @Test("Named limit: the same words left unticked on the next line, inside the wide box of a boxed value, are not named")
    func openPrintInsideABoxedPrintsWideBox() async throws {
        let state = RedactionState(), word = Word(width: 100, height: 12, drift: .zero)
        try await Self.scanAndApply(
            [Self.value("a", at: word.wide(600), ticked: true), Self.value("a", at: word.fitted(586), ticked: false),
             Self.value("a", at: word.fitted(500), ticked: false)], on: state)
        #expect(state.runEntryDeselectionSnapshot()?.items.map(\.normalizedRect) == [word.fitted(500)])
    }

    @Test("Named limit: the same words left unticked on two lines, one inside the other's wide box, are named once")
    func twoOpenPrintsInOneWideBox() async throws {
        let state = RedactionState(), word = Word(width: 100, height: 12, drift: .zero)
        try await Self.scanAndApply(
            [Self.value("a", at: word.wide(600), ticked: false), Self.value("a", at: word.fitted(586), ticked: false),
             Self.value("b", y: 0.1, ticked: true)], on: state)
        #expect(state.runEntryDeselectionSnapshot()?.items.map(\.normalizedRect) == [word.wide(600)])
    }

    @Test("The same words left unticked on the next line are named when both prints are listed in fitted boxes")
    func openPrintOnTheNextLine() async throws {
        let state = RedactionState(), word = Word(width: 100, height: 12, drift: .zero)
        try await Self.scanAndApply(
            [Self.value("a", at: word.fitted(600), ticked: true), Self.value("a", at: word.fitted(586), ticked: false),
             Self.value("a", at: word.fitted(572), ticked: false)], on: state)
        #expect(state.runEntryDeselectionSnapshot()?.items.map(\.normalizedRect) == [word.fitted(586), word.fitted(572)])
    }

    @Test("A match left unticked that runs over two lines is named line by line, and still is when a box over it is there at the next apply")
    func openMatchOverTwoLines() async throws {
        let state = RedactionState(), word = Word(width: 250, height: 14, drift: .zero), match = UUID()
        let lines = [word.wide(600), word.wide(584)]
        let open = lines.map { Self.value("a", at: $0, ticked: false, match: match) }
        func named() -> [CGRect] { (state.runEntryDeselectionSnapshot()?.items ?? []).filter { $0.matchedText == "a" }.map(\.normalizedRect) }
        let sheet = try await Self.scanAndApply(open + [Self.value("b", y: 0.1, ticked: true), Self.value("c", y: 0.3, ticked: false)], on: state)
        #expect(named() == lines)
        let box = try #require(state.regions[0]?.first, "b has its box")
        state.resizeRegion(box.id, page: 0, newRect: CGRect(x: 0, y: 0.6, width: 1, height: 0.35), undoManager: nil)
        try await Self.scanAndApply(open + [Self.value("c", y: 0.3, ticked: true)], in: sheet, on: state)
        #expect(named() == lines, "left open before the box came to lie over it")
    }
}
