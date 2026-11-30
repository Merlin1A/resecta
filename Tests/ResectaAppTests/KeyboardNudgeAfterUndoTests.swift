import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// A run of arrow-key nudges ends when anything else writes the regions
// inside its window: an Undo, a Redo, or another edit such as a drag. The
// next press records its own undo step, so every move it makes can be
// undone, and an Undo after it puts the box back where that write left it.
// Driven through `DocumentEditorKeyboard.performNudge` on a real state and
// an undo manager set up as the editor's (grouped by event, as in
// `KeyboardNudgeFirstEditTests`), one hand-drawn box on the bundled sample's
// first page, every press 0.3 seconds after the last, inside the window.

@Suite("Keyboard nudge after an undo")
@MainActor
struct KeyboardNudgeAfterUndoTests {
    typealias Keyboard = DocumentEditorKeyboard
    typealias G = FirstEditGestureTests

    final class Bench {
        let state = RedactionState()
        let undo = UndoManager()
        let document = DocumentState()
        let settings: SettingsState
        let pdf: PDFDocument
        let id: UUID
        var run: Keyboard.NudgeRun?
        var now = Date(timeIntervalSince1970: 1000)

        init(pdf: PDFDocument, settings: SettingsState, box: RedactionRegion) {
            self.pdf = pdf
            self.settings = settings
            id = box.id
            document.sourceDocument = pdf
            state.addRegion(box, page: 0, undoManager: nil)
            state.selectedRegionIDs = [box.id]
        }
    }

    static let start = CGRect(x: 0.40, y: 0.40, width: 0.10, height: 0.05)

    static func bench() throws -> Bench {
        let suite = "KeyboardNudgeAfterUndoTests"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let b = Bench(pdf: try FirstEditSamplePageTests.samplePDF(), settings: SettingsState(defaults: defaults),
                      box: G.hand(start))
        try #require(b.undo.groupsByEvent, "grouped by event, as the editor's")
        return b
    }

    /// The run loop turns, which ends the event and closes its group.
    static func endEvent(_ b: Bench, _ label: String) throws {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        let closed = b.undo.groupingLevel == 0
        try #require(closed, "\(label): its event ended and closed its group")
    }

    /// One left press 0.3 seconds after the last, as its own event; whether
    /// it recorded an undo step (its event's group was open when it
    /// returned). A press that records none leaves Undo as it was.
    static func press(_ b: Bench, _ label: String) throws -> Bool {
        b.now += 0.3
        let (dx, dy) = try KeyboardNudgeFirstEditTests.step("left", on: b.pdf)
        let couldUndo = b.undo.canUndo
        let result = Keyboard.performNudge(on: b.state, document: b.document, settings: b.settings, page: 0,
                                           dx: dx, dy: dy, run: &b.run, undoManager: b.undo, now: b.now)
        #expect(result == .moved, "\(label): the press moved the box")
        let opened = b.undo.groupingLevel == 1
        try endEvent(b, label)
        if !opened {
            let canUndo = b.undo.canUndo
            #expect(canUndo == couldUndo, "\(label): no step, and Undo as it was")
        }
        return opened
    }

    static func rect(_ b: Bench) throws -> CGRect {
        try #require(b.state.regions[0]?.first { $0.id == b.id }, "the box is stored").normalizedRect
    }

    static func undo(_ b: Bench, _ label: String) throws {
        b.undo.undo()
        try endEvent(b, label)
    }

    @Test("A press inside the window after an Undo records its own step, and Undo puts the box back where the Undo left it")
    func aPressAfterAnUndo() throws {
        let b = try Self.bench()
        let first = try Self.press(b, "press 1")
        #expect(first, "press 1 starts the run with its step")
        let second = try Self.press(b, "press 2")
        #expect(!second, "press 2 is inside the run")
        try Self.undo(b, "Undo of the run")
        let undone = try Self.rect(b)
        #expect(undone == Self.start, "the Undo took the run's step: \(undone)")
        let third = try Self.press(b, "press 3, after the Undo")
        #expect(third, "a press after an Undo records its own step")
        let moved = try Self.rect(b)
        #expect(moved != Self.start, "press 3 moved the box")
        let canUndo = b.undo.canUndo
        #expect(canUndo, "press 3's move can be undone")
        try Self.undo(b, "Undo of press 3")
        let back = try Self.rect(b)
        #expect(back == Self.start, "Undo puts the box back where the Undo left it: \(back)")
    }

    @Test("A press inside the window after a Redo records its own step, and Undo puts the box back where the Redo left it")
    func aPressAfterARedo() throws {
        let b = try Self.bench()
        let first = try Self.press(b, "press 1")
        #expect(first, "press 1 starts the run with its step")
        let second = try Self.press(b, "press 2")
        #expect(!second, "press 2 is inside the run")
        let runEnd = try Self.rect(b)
        try Self.undo(b, "Undo of the run")
        b.undo.redo()
        try Self.endEvent(b, "Redo of the run")
        let redone = try Self.rect(b)
        #expect(redone == runEnd, "the Redo put back the run's end: \(redone)")
        let third = try Self.press(b, "press 3, after the Redo")
        #expect(third, "a press after a Redo records its own step")
        try Self.undo(b, "Undo of press 3")
        let back = try Self.rect(b)
        #expect(back == runEnd, "Undo puts the box back where the Redo left it: \(back)")
        try Self.undo(b, "Undo of the run")
        let first0 = try Self.rect(b)
        #expect(first0 == Self.start, "the run's step still undoes to where the run began: \(first0)")
    }

    @Test("A press inside the window after another edit of the box records its own step, and Undo puts the box back where the edit left it")
    func aPressAfterAnotherEdit() throws {
        let b = try Self.bench()
        let first = try Self.press(b, "press 1")
        #expect(first, "press 1 starts the run with its step")
        let afterFirst = try Self.rect(b)
        let dragged = afterFirst.offsetBy(dx: 0, dy: 0.05)
        let wrote = b.state.moveRegion(b.id, page: 0, newRect: dragged, undoManager: b.undo)
        #expect(wrote, "the drag wrote the box")
        try Self.endEvent(b, "the drag")
        let second = try Self.press(b, "press 2, after the drag")
        #expect(second, "a press after another edit records its own step")
        try Self.undo(b, "Undo of press 2")
        let back = try Self.rect(b)
        #expect(back == dragged, "Undo puts the box back where the drag left it: \(back)")
        try Self.undo(b, "Undo of the drag")
        let beforeDrag = try Self.rect(b)
        #expect(beforeDrag == afterFirst, "then where press 1 left it: \(beforeDrag)")
        try Self.undo(b, "Undo of press 1")
        let begun = try Self.rect(b)
        #expect(begun == Self.start, "then where it began: \(begun)")
    }
}
