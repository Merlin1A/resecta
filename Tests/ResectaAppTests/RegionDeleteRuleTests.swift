import Testing
import Foundation
import CoreGraphics
@testable import ResectaApp
import RedactionEngine

// One rule for deleting the selection, at every door: the selected regions
// go at once, as one undo step; when more than one went, a "Deleted N
// regions." notice offers Undo, which undoes that step only while nothing
// has changed the regions since; and a delete ends Add to Selection.

@MainActor
@Suite("Region delete rule")
struct RegionDeleteRuleTests {

    private static func state(selecting count: Int, of total: Int = 3) -> RedactionState {
        let state = RedactionState()
        var ids: [UUID] = []
        for i in 0..<total {
            let region = RedactionRegion(
                id: UUID(), normalizedRect: CGRect(x: 0.1, y: 0.1 + 0.1 * Double(i), width: 0.2, height: 0.04),
                source: .manual)
            state.addRegion(region, page: 0, undoManager: nil)
            ids.append(region.id)
        }
        state.selectedRegionIDs = Set(ids.prefix(count))
        return state
    }

    /// The delete as one event's undo group.
    private static func delete(
        _ state: RedactionState, _ undoManager: UndoManager, _ toasts: ToastQueueManager,
        noticeForOne: Bool = false
    ) -> RegionDeleteRule.Outcome {
        undoManager.beginUndoGrouping()
        let outcome = RegionDeleteRule.deleteSelection(
            redactionState: state, undoManager: undoManager, toastManager: toasts, noticeForOne: noticeForOne)
        undoManager.endUndoGrouping()
        return outcome
    }

    private static func manager() -> UndoManager {
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        return undoManager
    }

    @Test("Three selected go at once as one undo step, with one notice that offers Undo")
    func deletesWithANotice() throws {
        let state = Self.state(selecting: 3)
        let undoManager = Self.manager()
        let toasts = ToastQueueManager()
        let outcome = Self.delete(state, undoManager, toasts)
        #expect((state.regions[0] ?? []).isEmpty)
        #expect(undoManager.canUndo)
        #expect(outcome.deletedCount == 3)
        #expect(outcome.endsAddToSelection)
        let toast = try #require(toasts.activeToasts.first)
        #expect(toasts.activeToasts.count == 1)
        #expect(toast.message == "Deleted 3 boxes.")
        #expect(toast.actionLabel == "Undo")
        #expect(toast.severity == .info)
        #expect(toast.actionHandler != nil, "a run start withdraws the notice: it carries an action")
        toast.actionHandler?()
        #expect(state.regions[0]?.count == 3, "the notice's Undo restores the three in one step")
    }

    @Test("A later change makes the old notice's Undo do nothing")
    func staleUndoDoesNothing() throws {
        let state = Self.state(selecting: 2)
        let undoManager = Self.manager()
        let toasts = ToastQueueManager()
        _ = Self.delete(state, undoManager, toasts)
        let toast = try #require(toasts.activeToasts.first)
        undoManager.beginUndoGrouping()
        state.addRegion(RedactionRegion(
            id: UUID(), normalizedRect: CGRect(x: 0.5, y: 0.5, width: 0.1, height: 0.1), source: .manual),
            page: 0, undoManager: undoManager)
        undoManager.endUndoGrouping()
        toast.actionHandler?()
        #expect(state.regions[0]?.count == 2, "the remaining region and the new one stay; nothing is undone")
    }

    @Test("A delete's Undo ends when a box changes after it")
    func deleteUndoEndsWhenABoxChanges() throws {
        let state = Self.state(selecting: 3)
        let undoManager = Self.manager()
        let toasts = ToastQueueManager()
        _ = Self.delete(state, undoManager, toasts)
        let toast = try #require(toasts.activeToasts.first)
        toasts.revalidate()
        #expect(toasts.activeToasts.map(\.id) == [toast.id], "nothing has changed: the Undo stays")
        undoManager.beginUndoGrouping()
        state.addRegion(RedactionRegion(
            id: UUID(), normalizedRect: CGRect(x: 0.5, y: 0.5, width: 0.1, height: 0.1), source: .manual),
            page: 0, undoManager: undoManager)
        undoManager.endUndoGrouping()
        toasts.revalidate()
        #expect(toasts.activeToasts.isEmpty, "a box drawn after the delete ends its Undo")
        #expect(toasts.waitingToasts.isEmpty)
    }

    @Test("One selected region is deleted with no notice; Add to Selection still ends")
    func oneRegionNoNotice() {
        let state = Self.state(selecting: 1)
        let toasts = ToastQueueManager()
        let outcome = Self.delete(state, Self.manager(), toasts)
        #expect(state.regions[0]?.count == 2)
        #expect(toasts.activeToasts.isEmpty)
        #expect(outcome.deletedCount == 1)
        #expect(outcome.endsAddToSelection)
    }

    @Test("The box card's door: one box deleted posts the notice for one, with an Undo that holds only while nothing changes")
    func oneBoxWithTheNoticeForOne() throws {
        let state = Self.state(selecting: 1)
        let undoManager = Self.manager()
        let toasts = ToastQueueManager()
        let outcome = Self.delete(state, undoManager, toasts, noticeForOne: true)
        #expect(state.regions[0]?.count == 2)
        #expect(outcome.deletedCount == 1)
        let toast = try #require(toasts.activeToasts.first)
        #expect(toasts.activeToasts.count == 1)
        #expect(toast.message == "Deleted 1 box.")
        #expect(toast.actionLabel == "Undo")
        toast.actionHandler?()
        #expect(state.regions[0]?.count == 3, "the notice's Undo restores the box")

        let later = Self.state(selecting: 1)
        let laterUndo = Self.manager()
        let laterToasts = ToastQueueManager()
        _ = Self.delete(later, laterUndo, laterToasts, noticeForOne: true)
        let stale = try #require(laterToasts.activeToasts.first)
        laterUndo.beginUndoGrouping()
        later.addRegion(RedactionRegion(
            id: UUID(), normalizedRect: CGRect(x: 0.5, y: 0.5, width: 0.1, height: 0.1), source: .manual),
            page: 0, undoManager: laterUndo)
        laterUndo.endUndoGrouping()
        stale.actionHandler?()
        #expect(later.regions[0]?.count == 3, "a later change: the old notice's Undo does nothing")
        laterToasts.revalidate()
        #expect(laterToasts.activeToasts.isEmpty)
    }

    @Test("Two selected post the notice with the default and with the notice for one; the sentences for one and for several")
    func severalPostEitherWay() throws {
        for noticeForOne in [false, true] {
            let state = Self.state(selecting: 2)
            let toasts = ToastQueueManager()
            _ = Self.delete(state, Self.manager(), toasts, noticeForOne: noticeForOne)
            let toast = try #require(toasts.activeToasts.first, "noticeForOne \(noticeForOne)")
            #expect(toast.message == "Deleted 2 boxes.")
        }
        #expect(RegionDeleteRule.deletedMessage(count: 1) == "Deleted 1 box.")
        #expect(RegionDeleteRule.deletedMessage(count: 2) == "Deleted 2 boxes.")
    }

    @Test("Nothing selected: nothing happens")
    func nothingSelected() {
        let state = Self.state(selecting: 0)
        let toasts = ToastQueueManager()
        let outcome = Self.delete(state, Self.manager(), toasts)
        #expect(state.regions[0]?.count == 3)
        #expect(toasts.activeToasts.isEmpty)
        #expect(!outcome.endsAddToSelection)
    }
}
