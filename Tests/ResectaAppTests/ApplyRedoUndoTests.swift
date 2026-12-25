import CoreGraphics
import Foundation
import RedactionEngine
import Testing
@testable import ResectaApp

// Undo, Redo, then Undo again: the last Undo takes back the step that was just
// redone, whatever that step was. When it takes back nothing, the Undo after it
// reaches the step before: with an Apply redone, the applied boxes stay and a
// box drawn before them goes, or every box of an earlier Apply does, and that
// print is no longer covered.

@Suite("Undo after a Redo takes back the step that was redone, not the one before it", .tags(.search))
@MainActor
struct ApplyRedoUndoTests {
    private typealias Rows = RowsBesideTwoAppliesTests

    // MARK: - What the steps work on

    private static func row(_ text: String, page: Int = 0, y: CGFloat = 0.2) -> SearchResult {
        SearchResult(pageIndex: page, normalizedRect: CGRect(x: 0.1, y: y, width: 0.2, height: 0.03), matchedText: text,
                     contextSnippet: text, source: .textLayer, term: PIICategory.email.rawValue, isSelected: true,
                     piiCategory: .email, piiConfidence: 0.9)
    }

    private static func drawn(x: CGFloat = 0.1, y: CGFloat) -> RedactionRegion {
        RedactionRegion(id: UUID(), normalizedRect: CGRect(x: x, y: y, width: 0.2, height: 0.05), source: .manual)
    }

    /// Each page's boxes by name: the words an applied box was placed for, or
    /// "drawn" for a box drawn by hand. A page with no box is left out.
    private static func boxes(_ state: RedactionState) -> [Int: [String]] {
        state.regions.filter { !$0.value.isEmpty }.mapValues { page in
            page.map { state.appliedMatchAudit[$0.id]?.matchedText ?? "drawn" }.sorted()
        }
    }

    // MARK: - An Apply after another step

    @Test("A box drawn by hand, then an Apply: the applied boxes go first and the drawn box last")
    func drawnBoxThenApply() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let state = RedactionState(), undo = makeUndoManager(), all = [0: ["A", "B", "drawn"]]
        withUndoGroup(undo) { state.addRegion(Self.drawn(y: 0.8), page: 0, undoManager: undo) }
        await Rows.apply([[Self.row("A"), Self.row("B", y: 0.4)]], to: state, defaults, undo: undo)
        try #require(Self.boxes(state) == all)
        undo.undo()
        try #require(Self.boxes(state) == [0: ["drawn"]], "the first Undo takes back the Apply")
        undo.redo()
        try #require(Self.boxes(state) == all, "Redo puts the applied boxes back")

        undo.undo()
        #expect(Self.boxes(state) == [0: ["drawn"]], "the Undo after the Redo takes back the Apply again")
        undo.undo()
        #expect(Self.boxes(state) == [:], "the next one takes back the drawn box, and no applied box is left")
        undo.redo()
        #expect(Self.boxes(state) == [0: ["drawn"]])
        undo.redo()
        #expect(Self.boxes(state) == all, "two Redos put both steps back")
    }

    @Test("Two Applies: the later one's box goes first, and the earlier one's boxes stay on their three pages until then")
    func twoApplies() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let state = RedactionState(), undo = makeUndoManager()
        let earlier = [0: ["A"], 1: ["A"], 2: ["A"]], both = [0: ["A"], 1: ["A"], 2: ["A"], 4: ["B"]]
        await Rows.apply([[Self.row("A", page: 0), Self.row("A", page: 1), Self.row("A", page: 2)], [Self.row("B", page: 4)]],
                         to: state, defaults, undo: undo)
        try #require(Self.boxes(state) == both)
        undo.undo()
        try #require(Self.boxes(state) == earlier)
        undo.redo()
        try #require(Self.boxes(state) == both)

        undo.undo()
        #expect(Self.boxes(state) == earlier, "the Undo after the Redo takes back the later Apply")
        undo.undo()
        #expect(Self.boxes(state) == [:], "the next one takes back the earlier Apply, and the later one's box is gone too")
    }

    @Test("A box moved, then an Apply: the applied box goes before the move is undone")
    func moveThenApply() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let state = RedactionState(), undo = makeUndoManager(), box = Self.drawn(y: 0.8)
        let old = box.normalizedRect, new = CGRect(x: 0.5, y: 0.6, width: 0.2, height: 0.05)
        func place() -> CGRect? { state.regions[0]?.first { $0.id == box.id }?.normalizedRect }
        state.addRegion(box, page: 0, undoManager: nil)
        withUndoGroup(undo) { state.moveRegion(box.id, page: 0, newRect: new, undoManager: undo) }
        await Rows.apply([[Self.row("A")]], to: state, defaults, undo: undo)
        undo.undo()
        undo.redo()
        try #require(Self.boxes(state) == [0: ["A", "drawn"]] && place() == new)

        undo.undo()
        #expect(Self.boxes(state) == [0: ["drawn"]], "the Undo after the Redo takes back the Apply")
        #expect(place() == new, "and leaves the box where it was moved to")
        undo.undo()
        #expect(place() == old, "the next one takes back the move")
        #expect(Self.boxes(state) == [0: ["drawn"]], "and the applied box is not left behind")
    }

    // MARK: - Every step of the editor

    /// The steps that change the boxes and can be undone, one each.
    enum Step: String, CaseIterable, Sendable {
        case add, duplicate, nearbyMatch, delete, deleteSeveral, deleteSelectionOnTwoPages, resize, move, moveSeveral, putBack, apply
    }

    /// Two boxes on page 1 and one on page 2, each with its record, then `step` as one step.
    private static func editor(after step: Step, _ defaults: UserDefaults, _ undo: UndoManager) async -> RedactionState {
        let state = RedactionState()
        let first = drawn(y: 0.8), second = drawn(x: 0.5, y: 0.8), other = drawn(y: 0.7)
        for (box, page) in [(first, 0), (second, 0), (other, 1)] {
            state.addRegion(box, page: page, undoManager: nil)
            state.regionMetadata[box.id] = .mock()
        }
        if step == .apply {
            await Rows.apply([[row("A"), row("B", page: 1, y: 0.4)]], to: state, defaults, undo: undo)
            return state
        }
        let place = CGRect(x: 0.3, y: 0.3, width: 0.3, height: 0.1), beside = CGRect(x: 0.6, y: 0.3, width: 0.2, height: 0.1)
        withUndoGroup(undo) {
            switch step {
            case .add: state.addRegion(drawn(y: 0.5), page: 0, undoManager: undo)
            case .duplicate: state.duplicateRegion(first.id, page: 0, undoManager: undo)
            case .nearbyMatch: state.acceptManualDrawNudge(row("A"), undoManager: undo)
            case .delete: state.removeRegion(first.id, page: 0, undoManager: undo)
            case .deleteSeveral: state.removeRegions([first.id, second.id], page: 0, undoManager: undo)
            case .deleteSelectionOnTwoPages:
                state.selectedRegionIDs = [first.id, other.id]
                state.deleteSelected(undoManager: undo)
            case .resize: state.resizeRegion(first.id, page: 0, newRect: place, undoManager: undo)
            case .move: state.moveRegion(first.id, page: 0, newRect: place, undoManager: undo)
            case .moveSeveral: state.moveRegions([(first.id, place), (second.id, beside)], page: 0, undoManager: undo)
            case .putBack:
                var changed = first
                changed.normalizedRect = place
                state.restoreRegions([changed], page: 0, undoManager: undo, actionName: RedactionState.UndoName.move)
            case .apply: break
            }
        }
        return state
    }

    /// What a step may change, box by box; the order of a page's boxes is left out.
    @MainActor private struct Facts {
        let parts: [(name: String, value: AnyHashable)]

        init(_ state: RedactionState) {
            let boxes = Set(state.regions.flatMap { page, all in all.map { box in "\(page) \(box)" } })
            let words = state.regionMetadata.mapValues { String(describing: $0) }
            let records = state.appliedMatchAudit.mapValues { String(describing: $0) }
            let left = state.pendingRunDeselectionParts.map { part in
                "\(part.session) \(part.snapshot.totalCount) \(part.snapshot.items.map(\.id))"
            }
            parts = [("boxes", AnyHashable(boxes)), ("pages", AnyHashable(state.regionPageIndex)), ("words", AnyHashable(words)),
                     ("records", AnyHashable(records)), ("left unticked", AnyHashable(left))]
        }

        /// The names of what differs from `other`.
        func differs(from other: Facts) -> [String] {
            zip(parts, other.parts).filter { $0.0.value != $0.1.value }.map { $0.0.name }
        }
    }

    /// Runs `step` with a finished file standing, and says whether the file went and the boxes read as changed.
    private static func dropsTheFile(_ state: RedactionState, _ step: () -> Void) throws -> Bool {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("apply-redo-undo-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("%PDF".utf8).write(to: file)
        state.outputURL = file
        state.regionsModifiedSinceVerification = false
        step()
        return state.outputURL == nil && !FileManager.default.fileExists(atPath: file.path) && state.regionsModifiedSinceVerification
    }

    @Test("Undo and Redo twice over: the second pair does what the first did, and each step drops the finished file", arguments: Step.allCases)
    func everyStepTwiceOver(_ step: Step) async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let undo = makeUndoManager(), state = await Self.editor(after: step, defaults, undo)
        var dropped: [Bool] = []
        let done = Facts(state)
        dropped.append(try Self.dropsTheFile(state) { undo.undo() })
        let undone = Facts(state)
        try #require(undone.differs(from: done).contains("boxes"), "precondition: the step changes the boxes and Undo takes it back")
        dropped.append(try Self.dropsTheFile(state) { undo.redo() })
        let redone = Facts(state)
        try #require(redone.differs(from: undone).contains("boxes"), "precondition: Redo puts it back")

        dropped.append(try Self.dropsTheFile(state) { undo.undo() })
        #expect(Facts(state).differs(from: undone) == [], "the second Undo leaves what the first left")
        dropped.append(try Self.dropsTheFile(state) { undo.redo() })
        #expect(Facts(state).differs(from: redone) == [], "the second Redo leaves what the first left")
        #expect(dropped == [true, true, true, true], "Undo, Redo, Undo, Redo: each drops the file made before it")
    }

    @Test("After the Redo of an Apply, Undo is offered under the Apply's name and changes the boxes")
    func undoIsOfferedByName() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let state = RedactionState(), undo = makeUndoManager(), name = RedactionState.UndoName.mark(2)
        await Rows.apply([[Self.row("A"), Self.row("B", y: 0.4)]], to: state, defaults, undo: undo)
        try #require(undo.undoActionName == name)
        undo.undo()
        undo.redo()
        #expect(undo.canUndo)
        #expect(undo.undoActionName == name)
        let before = state.regionVersion
        undo.undo()
        #expect(state.regionVersion > before, "the Undo that is offered changes the boxes")
        #expect(Self.boxes(state) == [:])
    }
}
