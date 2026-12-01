import SwiftUI
import PDFKit
import RedactionEngine

// The editor's keyboard shortcuts, moved out of `DocumentEditorView.swift`
// (the hub) along its `// MARK: - Keyboard Shortcuts` seam: Escape,
// Command-A and the arrow-key nudge. The handlers live on
// `DocumentEditorKeyboard`, a modifier the hub's `body` mounts with a
// binding to its drawing tool (Escape clears it); it reads the same
// environment the hub does. The nudge's step stays a static on
// `DocumentEditorView`, where the tests read it.

extension DocumentEditorView {

    /// Nudge amount in normalized coordinates: ONE point of the page as
    /// shown, from the page's geometry (on a page turned 90 or 270 the
    /// crop box's sides are swapped); the pre-1.1.0 0.0025 stands in when
    /// there is no page.
    static func nudgeStep(page: PDFPage?) -> (dx: CGFloat, dy: CGFloat) {
        let step = page.map { RunRecord.PageGeometry(page: $0, box: .cropBox).pointStep }
            ?? CGSize(width: RunRecord.PageGeometry.fallbackStep, height: RunRecord.PageGeometry.fallbackStep)
        return (dx: step.width, dy: step.height)
    }

    /// `rect` nudged by one step and clamped to the page. PDF Y is
    /// bottom-left, so the up arrow (negative `dy` on screen) moves the
    /// rect up the page.
    static func nudgedRect(_ rect: CGRect, dx: CGFloat, dy: CGFloat) -> CGRect {
        var rect = rect
        rect.origin.x = max(0, min(rect.origin.x + dx, 1 - rect.width))
        rect.origin.y = max(0, min(rect.origin.y - dy, 1 - rect.height))
        return rect
    }
}

/// The editor's key handling. Mounted once by `DocumentEditorView.body`;
/// owns the `.onKeyPress` the editing shortcuts arrive through.
struct DocumentEditorKeyboard: ViewModifier {
    @Environment(DocumentState.self) private var documentState
    @Environment(RedactionState.self) private var redactionState
    @Environment(SettingsState.self) private var settingsState
    @Environment(\.undoManager) private var undoManager
    @Binding var activeTool: DocumentEditorView.DrawingTool?
    @Binding var isMultiSelectActive: Bool
    /// The nudge run in progress: its selection, its last key press and the
    /// regions it has written.
    @State private var nudgeRun: NudgeRun?

    struct NudgeRun: Equatable {
        let selection: Set<UUID>
        let at: Date
        /// The regions the run's presses have written: its undo step puts
        /// back these and no others.
        let written: Set<UUID>
        /// `RedactionState.regionVersion` as the run's last press left it.
        /// Every write to the regions bumps it, an Undo and a Redo included,
        /// so a version moved since says the run's step may no longer be the
        /// last on the undo stack.
        let regionVersion: Int
    }

    /// How long after one nudge the next still belongs to its run.
    static let nudgeRunWindow: TimeInterval = 1.0

    /// A nudge continues the run, and registers no undo step of its own,
    /// when it moves the same selection within the window and writes only
    /// regions the run has written: the run's first step undoes to where the
    /// run began and redoes to where it ended. A press that writes a region
    /// for the first time starts a run of its own, so that region's move has
    /// an undo step. So does a press after anything else wrote the regions
    /// (an Undo, a Redo, a drag, a draw, a delete): its move would land under
    /// that write's step, or under none once an Undo has taken the run's.
    static func nudgeContinuesRun(previous: NudgeRun?, selection: Set<UUID>, writing: Set<UUID>,
                                  regionVersion: Int, now: Date) -> Bool {
        guard let previous else { return false }
        return previous.selection == selection && writing.isSubset(of: previous.written)
            && previous.regionVersion == regionVersion
            && now.timeIntervalSince(previous.at) < nudgeRunWindow
    }

    /// What an arrow-key press did. `ignored`: not editing, or no selected
    /// region on the page in view, and the press is not taken. `held`: every
    /// selected region is at the page's edge that way; the press is taken
    /// and nothing is written. `moved`: the regions that could move were
    /// written.
    enum NudgeResult: Equatable {
        case ignored, held, moved
    }

    /// One arrow-key press on the selected regions of `page`, by the step
    /// `dx`, `dy` as `nudgedRect` takes it.
    ///
    /// Each region moves from its base: its first-edit start (`startOf`)
    /// while `FirstEdit.applies` to it and the reader has a start for it,
    /// else its stored rectangle. A region whose target is its base, in
    /// sixty-fourths of the page as shown, is held at the page's edge: it is
    /// not written, and keeps its anchoring. The write is `moveRegion` or
    /// `moveRegions`, with an undo step unless the press continues `run`.
    ///
    /// `startOf` nil reads the page's plan made now, from its stored regions
    /// and its read (`planAtPress`), never the kept plan: a press need not
    /// follow a drawing pass, and the press before it changed the regions.
    /// The plan is made once, and only when a selected region is anchored.
    static func performNudge(on state: RedactionState, document: DocumentState, settings: SettingsState,
                             page: Int, dx: CGFloat, dy: CGFloat, run: inout NudgeRun?,
                             undoManager: UndoManager?, now: Date,
                             startOf: FirstEdit.StartReader? = nil) -> NudgeResult {
        let selection = state.selectedRegionIDs
        let selected = (state.regions[page] ?? []).filter { selection.contains($0.id) }
        guard !selected.isEmpty else { return .ignored }
        let source = document.sourceDocument?.page(at: page)
        let reader: FirstEdit.StartReader
        if let startOf {
            reader = startOf
        } else {
            let plan = selected.contains(where: FirstEdit.applies(to:))
                ? planAtPress(page: page, regions: state.regions[page] ?? [], document: document, settings: settings)
                : nil
            reader = FirstEdit.reading { plan }
        }
        let shown = source.map { RunRecord.PageGeometry(page: $0, box: .cropBox).displayedSize } ?? .zero
        // A picture box whose press took no start is written unmarked.
        var unmarked: Set<UUID> = []
        let moves: [(id: UUID, newRect: CGRect)] = selected.compactMap { region in
            let start = FirstEdit.applies(to: region) ? reader(region.id) : nil
            let base = start?.share ?? region.normalizedRect
            let target = DocumentEditorView.nudgedRect(base, dx: dx, dy: dy)
            let held = shown == .zero ? target == base : FirstEdit.samePlace(target, base, displayedSize: shown)
            if held { return nil }
            if !FirstEdit.marks(region, tookStart: start != nil) { unmarked.insert(region.id) }
            return (id: region.id, newRect: target)
        }
        guard !moves.isEmpty else { return .held }
        for move in moves { assert(RedactionState.admitsEditorShare(move.newRect)) }
        let writing = Set(moves.map(\.id))
        let continues = nudgeContinuesRun(previous: run, selection: selection, writing: writing,
                                          regionVersion: state.regionVersion, now: now)
        let undo = continues ? nil : undoManager
        let moved = moves.count == 1
            ? state.moveRegion(moves[0].id, page: page, newRect: moves[0].newRect, undoManager: undo,
                               marks: !unmarked.contains(moves[0].id))
            : state.moveRegions(moves, page: page, undoManager: undo, unmarked: unmarked)
        if moved {
            run = NudgeRun(selection: selection, at: now, written: continues ? run?.written ?? writing : writing,
                           regionVersion: state.regionVersion)
        }
        return .moved
    }

    /// The page's plan made now from `regions`, by the one maker the kept
    /// plan and the run's entry use (`DrawnPlan`), with the page's crop box
    /// (through its geometry, as the step reads it) and rotation, the user's switch and the page's read
    /// (`DocumentState.pageReads`): with no read held it has no words, and
    /// gives no start. A start does not depend on the quality or the fill,
    /// so the chosen ones are passed. Kept nowhere.
    static func planAtPress(page: Int, regions: [RedactionRegion], document: DocumentState,
                            settings: SettingsState) -> DrawnPlan? {
        guard let source = document.sourceDocument?.page(at: page) else { return nil }
        let geometry = RunRecord.PageGeometry(page: source, box: .cropBox)
        return DrawnPlan(pageIndex: page, regions: regions, cropBox: geometry.cropBox.size,
                         rotation: source.rotation, switchOn: settings.boxesAcrossColumn,
                         exportDPI: settings.exportDPI, fillColor: settings.fillColor,
                         read: document.pageReads[page])
    }

    func body(content: Content) -> some View {
        content.onKeyPress(phases: .down, action: handleKeyPress)
    }

    private func handleKeyPress(_ press: KeyPress) -> KeyPress.Result {
        // Keyboard-shortcut entry point honors the
        // phase gate. The `runChromePhaseKind == .editing` guard mirrors the
        // `canStartPipeline` / `canMutateRegions` discipline so a
        // mid-pipeline arrow / Escape / Cmd-A press cannot mutate
        // `redactionState.regions` while `.detecting / .redacting /
        // .verifying` owns it. Every key-handler delegate
        // (handleEscapeKey, handleSelectAllKey, nudgeSelection)
        // re-asserts the same guard for defense-in-depth. Spot-check
        // passed — no behavioral change needed.
        guard documentState.runChromePhaseKind == .editing else { return .ignored }

        switch press.key {
        case .escape:
            return handleEscapeKey()
        case .upArrow:
            return nudgeSelection(dx: 0, dy: -nudgeDelta.dy)
        case .downArrow:
            return nudgeSelection(dx: 0, dy: nudgeDelta.dy)
        case .leftArrow:
            return nudgeSelection(dx: -nudgeDelta.dx, dy: 0)
        case .rightArrow:
            return nudgeSelection(dx: nudgeDelta.dx, dy: 0)
        default:
            if press.characters == "a", press.modifiers.contains(.command) {
                return handleSelectAllKey()
            }
            return .ignored
        }
    }

    private func handleEscapeKey() -> KeyPress.Result {
        guard documentState.runChromePhaseKind == .editing else { return .ignored }
        if !redactionState.selectedRegionIDs.isEmpty {
            redactionState.deselectAllRegions()
            return .handled
        }
        if activeTool != nil {
            activeTool = nil
            return .handled
        }
        if isMultiSelectActive {
            isMultiSelectActive = false
            return .handled
        }
        return .ignored
    }

    private func handleSelectAllKey() -> KeyPress.Result {
        guard documentState.runChromePhaseKind == .editing else { return .ignored }
        let page = documentState.currentPageIndex
        guard redactionState.canSelectAllOnPage(page) else { return .ignored }
        redactionState.selectAllOnPage(page)
        return .handled
    }

    // MARK: - Keyboard Nudge

    private var nudgeDelta: (dx: CGFloat, dy: CGFloat) {
        DocumentEditorView.nudgeStep(page: documentState.sourceDocument?.page(at: documentState.currentPageIndex))
    }

    private func nudgeSelection(dx: CGFloat, dy: CGFloat) -> KeyPress.Result {
        guard documentState.runChromePhaseKind == .editing else { return .ignored }
        // A press held at the page edge moves nothing, so it neither starts
        // nor extends a run: the next real move still records its step.
        let result = Self.performNudge(on: redactionState, document: documentState, settings: settingsState,
                                       page: documentState.currentPageIndex, dx: dx, dy: dy, run: &nudgeRun,
                                       undoManager: undoManager, now: Date())
        return result == .ignored ? .ignored : .handled
    }
}
