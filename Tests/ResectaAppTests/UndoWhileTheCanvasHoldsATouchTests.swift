import Testing
import Foundation
import CoreGraphics
import UIKit
@testable import ResectaApp
import RedactionEngine

// A box undone while a finger is down on the canvas. The overlay takes no
// new boxes during a gesture, so what it shows after the lift must be read
// again from the stored page: a box still drawn and no longer stored would
// be on the screen and not in the file.

@Suite("Undo while the canvas holds a touch", .tags(.coordination))
@MainActor
struct UndoWhileTheCanvasHoldsATouchTests {

    typealias Editor = RunDoorHeldTouchTests.Editor
    static let added = CGRect(x: 0.6, y: 0.8, width: 0.3, height: 0.1)

    /// A third box, added with an undo step and shown on the canvas.
    private func addBox(to editor: Editor) throws -> (id: UUID, undo: UndoManager) {
        let undo = UndoManager()
        undo.groupsByEvent = false
        let box = RedactionRegion(id: UUID(), normalizedRect: Self.added, source: .manual)
        undo.beginUndoGrouping()
        editor.state.addRegion(box, page: 0, undoManager: undo)
        undo.endUndoGrouping()
        editor.canvas.refreshAllOverlaysIfNeeded()
        try #require(editor.overlay.regions.contains { $0.id == box.id }, "the canvas shows the added box")
        return (box.id, undo)
    }

    @Test("With no finger down, an undone box leaves the canvas at the next update")
    func undoneWithNoTouch() throws {
        let editor = try Editor()
        let (id, undo) = try addBox(to: editor)
        undo.undo()
        editor.canvas.refreshAllOverlaysIfNeeded()
        #expect(editor.stored(id) == nil)
        #expect(editor.overlay.regions == editor.state.regions[0], "the canvas shows the stored boxes")
        withExtendedLifetime(editor) {}
    }

    @Test("With the Rectangle tool on, a touch that draws nothing: the undone box leaves the canvas at the lift")
    func undoneDuringATouchThatDrawsNothing() throws {
        let editor = try Editor()
        let (id, undo) = try addBox(to: editor)
        editor.overlay.isDrawingMode = true
        let touch = StubTouch(location: CGPoint(x: 20, y: 20), view: editor.overlay)
        editor.overlay.touchesBegan([touch], with: nil)

        undo.undo()
        editor.canvas.refreshAllOverlaysIfNeeded()   // the editor's own update pass
        try #require(editor.stored(id) == nil, "the box is no longer stored")

        editor.overlay.touchesEnded([touch], with: nil)
        editor.canvas.refreshAllOverlaysIfNeeded()   // and the pass after the lift
        #expect(!editor.overlay.regions.contains { $0.id == id }, "the undone box is off the canvas")
        #expect(editor.overlay.regions == editor.state.regions[0], "after the lift the canvas shows the stored boxes")
        withExtendedLifetime(editor) {}
    }

    /// A finger takes the box by its middle, drags it and stays down.
    private func drag(_ id: UUID, on editor: Editor) throws -> StubTouch {
        editor.select([id])
        let box = editor.onCanvas(Self.added)
        let middle = CGPoint(x: box.midX, y: box.midY)
        try #require(editor.overlay.hitTestResizeHandle(at: middle) == nil, "the touch takes the box, not a handle")
        return editor.hold(from: middle, to: CGPoint(x: middle.x - 40, y: middle.y + 40))
    }

    @Test("The same drag with nothing undone: after the lift the canvas shows the stored boxes")
    func draggedWithNoUndo() throws {
        let editor = try Editor()
        let (id, _) = try addBox(to: editor)
        let touch = try drag(id, on: editor)
        editor.overlay.touchesEnded([touch], with: nil)
        editor.canvas.refreshAllOverlaysIfNeeded()
        #expect(editor.stored(id) != nil && editor.stored(id) != Self.added, "the lift stored the new place")
        #expect(editor.overlay.regions == editor.state.regions[0])
        withExtendedLifetime(editor) {}
    }

    @Test("The box being dragged is undone: it leaves the canvas at the lift")
    func undoneWhileDragged() throws {
        let editor = try Editor()
        let (id, undo) = try addBox(to: editor)
        let touch = try drag(id, on: editor)

        undo.undo()
        editor.canvas.refreshAllOverlaysIfNeeded()
        try #require(editor.stored(id) == nil, "the box is no longer stored")
        editor.overlay.touchesEnded([touch], with: nil)
        editor.canvas.refreshAllOverlaysIfNeeded()
        #expect(!editor.overlay.regions.contains { $0.id == id }, "the undone box is off the canvas")
        #expect(editor.overlay.regions == editor.state.regions[0], "after the lift the canvas shows the stored boxes")
        withExtendedLifetime(editor) {}
    }

    @Test("The touch is cancelled, not lifted: the undone box leaves the canvas then")
    func undoneThenTheTouchIsCancelled() throws {
        let editor = try Editor()
        let (id, undo) = try addBox(to: editor)
        let touch = try drag(id, on: editor)

        undo.undo()
        editor.canvas.refreshAllOverlaysIfNeeded()
        try #require(editor.stored(id) == nil, "the box is no longer stored")
        editor.overlay.touchesCancelled([touch], with: nil)
        editor.canvas.refreshAllOverlaysIfNeeded()
        #expect(editor.overlay.regions == editor.state.regions[0], "after the cancel the canvas shows the stored boxes")
        withExtendedLifetime(editor) {}
    }

    @Test("The plan is drawn again from the stored boxes, not from what the canvas held")
    func planDrawnAgainFromTheStoredBoxes() throws {
        let editor = try Editor()
        let stored = try #require(editor.state.regions[0])
        let stale = stored + [RedactionRegion(id: UUID(), normalizedRect: Self.added, source: .manual)]
        editor.overlay.configure(with: stale, selectedIDs: [])
        try #require(editor.overlay.regions == stale, "the canvas holds a box the page does not store")
        editor.canvas.drawThePlanAgain()
        #expect(editor.overlay.regions == stored, "a run refused for its plan would be refused again")
        withExtendedLifetime(editor) {}
    }
}
