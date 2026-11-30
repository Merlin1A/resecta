import Testing
import Foundation
@testable import ResectaApp

// A run of arrow-key nudges on one selection is one undo step: a nudge
// continues the run when it moves the same selection within the window and
// writes only regions the run has written.
@Suite("Keyboard nudge run", .tags(.overlay))
@MainActor
struct KeyboardNudgeRunTests {

    @Test("The same selection within the window continues the run")
    func sameSelectionContinues() {
        let ids: Set<UUID> = [UUID()]
        let start = Date(timeIntervalSince1970: 100)
        let run = DocumentEditorKeyboard.NudgeRun(selection: ids, at: start, written: ids, regionVersion: 7)
        #expect(DocumentEditorKeyboard.nudgeContinuesRun(
            previous: run, selection: ids, writing: ids, regionVersion: 7, now: start.addingTimeInterval(0.3)))
    }

    @Test("A new selection, a pause past the window, or no run starts a new step")
    func otherwiseANewStep() {
        let ids: Set<UUID> = [UUID()]
        let start = Date(timeIntervalSince1970: 100)
        let run = DocumentEditorKeyboard.NudgeRun(selection: ids, at: start, written: ids, regionVersion: 7)
        #expect(!DocumentEditorKeyboard.nudgeContinuesRun(
            previous: run, selection: [UUID()], writing: ids, regionVersion: 7, now: start.addingTimeInterval(0.3)))
        #expect(!DocumentEditorKeyboard.nudgeContinuesRun(
            previous: run, selection: ids, writing: ids, regionVersion: 7, now: start.addingTimeInterval(DocumentEditorKeyboard.nudgeRunWindow + 0.1)))
        #expect(!DocumentEditorKeyboard.nudgeContinuesRun(
            previous: nil, selection: ids, writing: ids, regionVersion: 7, now: start))
    }

    @Test("A press that writes a region the run has not written starts a new step")
    func aNewlyWrittenRegionStartsANewStep() {
        let held = UUID(), moved = UUID()
        let start = Date(timeIntervalSince1970: 100)
        let run = DocumentEditorKeyboard.NudgeRun(selection: [held, moved], at: start, written: [moved], regionVersion: 7)
        let continues = DocumentEditorKeyboard.nudgeContinuesRun(
            previous: run, selection: [held, moved], writing: [held, moved], regionVersion: 7, now: start.addingTimeInterval(0.3))
        #expect(!continues)
        let same = DocumentEditorKeyboard.nudgeContinuesRun(
            previous: run, selection: [held, moved], writing: [moved], regionVersion: 7, now: start.addingTimeInterval(0.3))
        #expect(same)
    }

    @Test("A press after anything else wrote the regions starts a new step")
    func aWriteSinceTheRunStartsANewStep() {
        let ids: Set<UUID> = [UUID()]
        let start = Date(timeIntervalSince1970: 100)
        let run = DocumentEditorKeyboard.NudgeRun(selection: ids, at: start, written: ids, regionVersion: 7)
        let after = DocumentEditorKeyboard.nudgeContinuesRun(
            previous: run, selection: ids, writing: ids, regionVersion: 8, now: start.addingTimeInterval(0.3))
        #expect(!after)
    }
}
