import SwiftUI
import UIKit
import PDFKit
import RedactionEngine

// The editor's toolbar, moved out of `DocumentEditorView.swift` (the hub)
// along its `// MARK: - Toolbar Leading Items` · `Toolbar Trailing Items` ·
// `Toolbar Components` seams: the leading items (the draw and search
// entries, the results screen's Home), the trailing items (the Undo
// control, the iPad selection controls, Redact, Stop, Settings), the iPhone
// … menu, and the selection components they mount. A TYPE with explicit
// inputs: the state it reads, the bindings it writes, and the actions and
// views the editor hands it. `EditorToolbarContent` (below) lays it out as
// the editor's toolbar; on iPhone, `EditorToolbarLayout` decides which
// controls sit in the bar and which in the … menu.

struct DocumentEditorToolbar {
    let documentState: DocumentState
    let redactionState: RedactionState
    let coordinator: PipelineCoordinator
    let horizontalSizeClass: UserInterfaceSizeClass?
    let undoManager: UndoManager?
    @Binding var activeTool: DocumentEditorView.DrawingTool?
    @Binding var isMultiSelectActive: Bool
    /// The search sheet's detent: every Scan or Search entry opens at medium.
    @Binding var searchSheetDetent: PresentationDetent
    let documentOverride: PipelineMode?
    let redactButtonDisabled: Bool
    let redactButtonHint: String
    let handleHomeTap: () -> Void
    let homeButton: AnyView
    /// Settings, parking the search sheet first when it is up.
    let openSettings: () -> Void
    /// When the results last replaced the running checks (nil otherwise).
    var resultsAppearedAt: Date? = nil

    /// Whether the bar's trailing button takes a tap: not in the moment
    /// after the results appear, when a tap meant for Stop lands on
    /// Settings.
    static func acceptsTrailingTap(resultsAppearedAt: Date?, now: Date) -> Bool {
        guard let resultsAppearedAt else { return true }
        return now.timeIntervalSince(resultsAppearedAt) >= ResectaTokens.Results.lateTapGuard
    }

    /// The one reset of the canvas tools: the draw tool off and Add to
    /// Selection off. The editor calls it when a different document
    /// replaces the open one, so neither carries into the new document.
    /// The Rectangle tool's hint while VoiceOver is running.
    static let rectangleVoiceOverHint = "Drawing needs direct touch. Use Search or Scan."

    /// The iPhone editor's own … menu, on iOS 27.
    static let moreMenuIdentifier = "editorMoreMenu"

    /// The Rectangle tool's item on the bar, on and off: the shipped item's
    /// own size (measured at 44.67 by 36 pt on iOS 26.4 and 27.2), so turning
    /// the tool on moves nothing.
    static let rectangleToolSize = CGSize(width: 44.67, height: 36)

    /// The room the bar adds on each side of an item's own label (measured
    /// on iOS 26.4 and 27.2: a label 44.7 pt wide made an item 59.00 pt
    /// wide). The label is the item's size less this room on both sides.
    static let barItemSideRoom: CGFloat = 7.17

    /// The Rectangle tool's label: the glyph in a fixed frame, so the item
    /// is the shipped size in both states; while the tool is on, white on a
    /// pill filled with the brand teal's fill tier, as wide as the item.
    @ViewBuilder
    static func rectangleToolLabel(active: Bool) -> some View {
        Image(systemName: "rectangle.dashed")
            .foregroundStyle(active ? AnyShapeStyle(Color.white) : AnyShapeStyle(HierarchicalShapeStyle.primary))
            .frame(width: rectangleToolSize.width - 2 * barItemSideRoom, height: rectangleToolSize.height)
            .background {
                if active {
                    Capsule().fill(ResectaTokens.BrandTeal.fill).padding(.horizontal, -barItemSideRoom)
                }
            }
    }

    /// The Rectangle tool's accessibility label. iOS 27 drops a toolbar
    /// button's accessibility value, so there the label also carries
    /// drawing mode; earlier iOS keeps the plain label and the value says it.
    static func drawToolAccessibilityLabel(active: Bool) -> String {
        if #available(iOS 27, *), active { return "Rectangle, Drawing mode active" }
        return "Rectangle"
    }

    /// The Rectangle tool's full accessibility label: its state, then its
    /// hint, which only VoiceOver gets.
    static func drawToolAccessibilityLabel(active: Bool, voiceOverRunning: Bool) -> String {
        labelWithHint(drawToolAccessibilityLabel(active: active),
                      hint: voiceOverRunning ? rectangleVoiceOverHint : "")
    }

    /// A toolbar control's accessibility label. iOS 27 drops a toolbar
    /// button's accessibility hint, so there a non-empty hint follows the
    /// label after ", "; earlier iOS keeps the label and speaks the hint.
    static func labelWithHint(_ label: String, hint: String) -> String {
        if #available(iOS 27, *), !hint.isEmpty { return "\(label), \(hint)" }
        return label
    }

    /// The Stop control's hint while a run or a verification is in flight.
    static let stopHint = "Stops processing. Your document is preserved."

    func resetCanvasTools() {
        activeTool = nil
        isMultiSelectActive = false
    }

    // MARK: - Toolbar Leading Items

    /// Routine actions render neutral — the group's
    /// ambient tint is `.primary`, applied here (inside the property,
    /// not at the `.toolbar {}` call site — see the comment above). A per-
    /// element override still wins: the Add-to-Selection toggle's `nil`
    /// tint inherits this neutral, so only an active toggle stays teal. The
    /// Rectangle tool draws its own on state instead (`rectangleToolLabel`).
    @ViewBuilder
    var leadingToolbarItems: some View {
        Group {
        switch documentState.runChromePhaseKind {
        case .editing:
            // Drawing tools.
            // iPhone nav-bar overflow: keep a CONSTANT-width item per draw tool.
            // A wider active item (the former rectangle.dashed.badge.checkmark /
            // scribble.variable) grows the leading ToolbarItemGroup past the bar
            // width and collapses the whole group into the system "…" overflow
            // menu. "Active" is a white glyph on a filled teal pill as wide as
            // the item, behind a label of one fixed size (`rectangleToolLabel`),
            // the same on and off, so the item never changes size.
            Button {
                // Draw wins: entering the tool drops the
                // selection and the Add-to-Selection toggle so the next
                // drag draws instead of resizing or marquee-selecting.
                let entering = activeTool != .rectangle
                activeTool = entering ? .rectangle : nil
                let effects = DocumentEditorView.drawToolEntryEffects(entering: entering)
                if effects.clearSelection { redactionState.deselectAllRegions() }
                if effects.disableMultiSelect { isMultiSelectActive = false }
            } label: {
                Self.rectangleToolLabel(active: activeTool == .rectangle)
            }
            .accessibilityIdentifier("drawTool")
            .accessibilityValue(activeTool == .rectangle
                                ? "Drawing mode active" : "Tap to enter drawing mode")
            .accessibilityLabel(Self.drawToolAccessibilityLabel(
                active: activeTool == .rectangle, voiceOverRunning: UIAccessibility.isVoiceOverRunning))
            // A drag cannot draw under VoiceOver: the tool is off, and says why.
            .disabled(UIAccessibility.isVoiceOverRunning)
            .accessibilityHint(UIAccessibility.isVoiceOverRunning ? Self.rectangleVoiceOverHint : "")

            // Two peer entry points into the one search-and-scan sheet
            // (two interfaces over one chassis). Both open the same
            // sheet pre-switched to the tapped interface; they replace
            // the former Auto-Detect menu + Search & Redact button.
            //
            // [Scan] keeps the one-tap contract: the tap arms a
            // one-shot auto-run flag the sheet consumes on appear, so
            // one tap opens the sheet AND runs a full scan with no
            // second confirm. The run is trigger-driven from there
            // (chips / options configure the NEXT run).
            Button("Scan", systemImage: "doc.viewfinder") {
                let state = SearchState.scanSession()
                searchSheetDetent = .medium
                redactionState.activeSearch = state
            }
            .disabled(Self.searchEntriesDisabled(documentState: documentState, redactionState: redactionState))
            // Identifier is PLUMBING and carries over from the
            // Auto-Detect entry this button renames — UI tests anchor
            // on it, and it is deliberately not the display string.
            .accessibilityIdentifier("autoDetect")

            // [Search] opens the literal-search interface. A fresh
            // SearchState defaults to `.text` — the Search side.
            Button("Search", systemImage: "magnifyingglass") {
                searchSheetDetent = .medium
                redactionState.activeSearch = SearchState()
            }
            .disabled(Self.searchEntriesDisabled(documentState: documentState, redactionState: redactionState))
            .keyboardShortcut("f", modifiers: .command)
            .accessibilityIdentifier("searchRedact")
        case .verified:
            // Home lives top-left on the verification results screen
            // (the former Done label/glyph became Home — the same
            // `house` glyph as the editor's overflow entry). The action is
            // the Done teardown, lifted from VerificationActionBar when the
            // bottom bar was removed; the confirmation dialog (pinned
            // by VerificationActionBarDoneConfirmationTests)
            // still gates sessions that carry drawn regions. Identifier
            // kept (plumbing). Routed through
            // `handleHomeTap()` so a sheet that is somehow still presented
            // on this screen takes the park-then-dialog route
            // instead of the refused second presentation (a staged review
            // cannot be pending after an Apply, so the confirm gate
            // resolves to `hasDrawnRegions` here as before).
            Button("Home", systemImage: "house") {
                handleHomeTap()
            }
            .accessibilityIdentifier("verificationDoneButton")
        default:
            EmptyView()
        }
        }
        .tint(.primary)
    }

    // MARK: - Toolbar Trailing Items

    /// Same neutral-group rule as `leadingToolbarItems`
    /// above.
    @ViewBuilder
    var trailingToolbarItems: some View {
        Group {
        switch documentState.runChromePhaseKind {
        case .editing:
            // The iPad's editing bar (an iPhone's lays out through
            // `EditorToolbarContent`): Undo, the selection controls, Redact,
            // Settings.
            undoControl

            if horizontalSizeClass == .regular {
                selectionMenu
                selectMoreToggle
                deleteButton
            }

            redactButton

            settingsButton

        case .detecting, .redacting, .verifying:
            // ONE Stop for the whole run: its title follows the phase, the
            // button keeps its place at the processing to verifying hand-off,
            // so a tap in flight lands on it.
            let stopTitle = Self.stopLabel(for: documentState.runChromePhaseKind) ?? ""
            Button(stopTitle, systemImage: "stop.circle") {
                documentState.cancelActivePipeline(redactionState: redactionState)
            }
            .accessibilityIdentifier("stopProcessing")
            .accessibilityLabel(Self.labelWithHint(stopTitle, hint: Self.stopHint))
            .accessibilityHint(Self.stopHint)

        default:
            // .verified, .failed — settings gear only.
            // `.empty` flashes Color.clear and auto-returns home
            // (Phase 1 redesign) — this trailing branch is unreachable
            // for that phase but kept as a defense-in-depth fallback
            // during the 150ms debounce window.
            settingsButton
        }
        }
        .tint(.primary)
    }

    @ViewBuilder
    private var settingsButton: some View {
        Button("Settings", systemImage: "gearshape") {
            guard Self.acceptsTrailingTap(resultsAppearedAt: resultsAppearedAt, now: Date()) else { return }
            openSettings()
        }
        .accessibilityIdentifier("settings-button")
    }

    /// Redact — the ONE designated emphasis action in this toolbar,
    /// with an explicit brand tint so it stands out against the neutral
    /// group. One builder for both of its places: the bar's prominent
    /// glass button, and the … menu's row at the largest text sizes.
    @ViewBuilder
    var redactButton: some View {
        Button("Redact", systemImage: "scissors") { redactTapped() }
        .tint(ResectaTokens.BrandTeal.tint)
        // The gate (`+RedactGate`): disabled only when there is no region
        // to redact or a run cannot start; the shortcut inherits it.
        .disabled(redactButtonDisabled)
        .keyboardShortcut("r", modifiers: [.command, .shift])
        .accessibilityIdentifier("redactButton")
        .accessibilityLabel(Self.labelWithHint("Redact", hint: redactButtonHint))
        .accessibilityHint(redactButtonHint)
    }

    /// Redact's tap and ⇧⌘R: with selected matches not yet applied, the
    /// search sheet comes up to where they are, and the run funnel refuses
    /// with their notice; otherwise the run starts.
    func redactTapped() {
        if DocumentEditorView.redactTapRoute(documentState: documentState, redactionState: redactionState)
            == .raiseSheetAndExplain {
            searchSheetDetent = .medium
        }
        coordinator.runFullPipeline(documentOverride: documentOverride)
    }

    /// The iPhone … menu — same neutral-group rule — in the layout's
    /// sections: the selection actions, then Settings (and Redact first
    /// there at the largest sizes), then Home.
    func secondaryActionToolbarItems(layout: EditorToolbarLayout) -> some View {
        Group {
            ForEach(Array(layout.overflowSections.enumerated()), id: \.offset) { _, section in
                Section {
                    ForEach(section, id: \.self) { overflowRow($0) }
                }
            }
        }
        .tint(.primary)
    }

    @ViewBuilder
    private func overflowRow(_ control: EditorToolbarLayout.Control) -> some View {
        switch control {
        case .reviewBoxes: reviewBoxesButton
        case .selectRegions: selectionMenu
        case .addToSelection: selectMoreToggle
        case .delete: deleteButton
        case .markWholePage: markWholePageButton
        case .redact: redactButton
        case .settings: settingsButton
        case .home: homeButton
        case .undo, .overflow: EmptyView()
        }
    }

    /// The layout for the current text size and undo history.
    func layout(for dynamicTypeSize: DynamicTypeSize) -> EditorToolbarLayout {
        EditorToolbarLayout(
            dynamicTypeSize: dynamicTypeSize,
            canUndo: undoManager?.canUndo ?? false,
            canRedo: undoManager?.canRedo ?? false)
    }

    /// The iPhone editing bar: compact width, the editing phase.
    var isCompactEditing: Bool {
        documentState.runChromePhaseKind == .editing && horizontalSizeClass == .compact
    }

    // MARK: - Toolbar Components

    /// The … menu's first row: starts the walk through every box. Always
    /// shown, so the rows below it never move; dimmed while a walk may not
    /// start.
    private var reviewBoxesButton: some View {
        Button(PageNavigationBar.reviewBoxesLabel, systemImage: "chevron.right.2") {
            BoxWalkSession.start(redaction: redactionState, document: documentState)
        }
        .disabled(!BoxWalkSession.mayStart(redaction: redactionState, document: documentState))
        .accessibilityIdentifier("reviewBoxesMenuItem")
    }

    /// Mark Whole Page in the overflow: the page bar's own toggle on the
    /// page in view. It shows for every page count; the page bar's
    /// control is hidden on a one-page document.
    /// The row reads Mark Whole Page, or Unmark Whole Page with its check on
    /// a marked page — the page bar's words, through its one label static.
    @ViewBuilder
    private var markWholePageButton: some View {
        let marked = PageNavigationBar.isWholePageMarked(
            page: documentState.currentPageIndex, in: redactionState)
        Toggle(isOn: Binding(get: { marked }, set: { _ in toggleWholePage() })) {
            Label(PageNavigationBar.wholePageActionLabel(marked: marked), systemImage: "rectangle.inset.filled")
        }
        .accessibilityIdentifier("overflowMarkWholePage")
    }

    /// The overflow row's action — `PageNavigationBar.toggleWholePage`, the
    /// one home of the whole-page region.
    func toggleWholePage() {
        PageNavigationBar.toggleWholePage(
            redactionState: redactionState, documentState: documentState, undoManager: undoManager)
    }

    /// The one Undo control: a tap undoes, a touch and hold opens Undo and
    /// Redo named for their steps ("Undo Add Box"). With nothing to undo
    /// but a step to redo, a tap opens the menu; with neither it is off.
    /// The menu's rows are built when it opens, so their names are fresh;
    /// their ⌘Z and ⇧⌘Z stay registered while it is closed. The undo
    /// history is not observable, so the control reads the region version
    /// — every undoable editor step changes the regions — to re-evaluate.
    @ViewBuilder
    var undoControl: some View {
        let _ = redactionState.regionVersion
        let mode = EditorToolbarLayout.undoMode(
            canUndo: undoManager?.canUndo ?? false, canRedo: undoManager?.canRedo ?? false)
        Group {
            if mode == .tapUndoesHoldOpensMenu {
                Menu { undoRows } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                } primaryAction: {
                    undoManager?.undo()
                }
            } else {
                Menu { undoRows } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                }
            }
        }
        .menuOrder(.fixed)
        .disabled(mode == .unavailable)
        .accessibilityLabel(Self.labelWithHint("Undo", hint: EditorToolbarLayout.undoHint(for: mode)))
        .accessibilityHint(EditorToolbarLayout.undoHint(for: mode))
        .accessibilityIdentifier("undoButton")
    }

    @ViewBuilder
    private var undoRows: some View {
        Button(undoManager?.undoMenuItemTitle ?? "Undo", systemImage: "arrow.uturn.backward") {
            undoManager?.undo()
        }
        .disabled(!(undoManager?.canUndo ?? false))
        .keyboardShortcut("z", modifiers: .command)

        Button(undoManager?.redoMenuItemTitle ?? "Redo", systemImage: "arrow.uturn.forward") {
            undoManager?.redo()
        }
        .disabled(!(undoManager?.canRedo ?? false))
        .keyboardShortcut("z", modifiers: [.command, .shift])
        .accessibilityIdentifier("redoButton")
    }

    @ViewBuilder
    private var deleteButton: some View {
        let count = redactionState.selectedRegionIDs.count
        if count > 0 {
            // Deletes at once, any count, through the one delete rule.
            Button(deleteButtonLabel, systemImage: "trash") { deleteSelection() }
            .tint(.red)
            // Command-Delete: a bare Delete key belongs to the text field it edits.
            .keyboardShortcut(.delete, modifiers: [.command])
        }
    }

    // "Select More" toolbar toggle. While on, a tap on a region
    // adds to selection rather than replacing it — iPhone parity for
    // the iPad Shift+tap path. Visible only when the current page has
    // regions to select; it turns off on a page with none.
    @ViewBuilder
    private var selectMoreToggle: some View {
        let page = documentState.currentPageIndex
        if (redactionState.regions[page]?.count ?? 0) > 0 {
            // A Toggle row: its own On/Off state is the value VoiceOver
            // reads. Mutual exclusion with the Rectangle tool: whichever
            // was turned on last wins.
            Toggle(isOn: Binding(
                get: { isMultiSelectActive },
                set: { on in
                    isMultiSelectActive = on
                    if isMultiSelectActive { activeTool = nil }
                }
            )) {
                Label(RedactionOverlayView.selectMoreToggleTitle, systemImage: "checkmark.square")
            }
            // Teal only while on: the Redact button stays the one brand-tint
            // literal in the toolbar.
            .tint(isMultiSelectActive ? ResectaTokens.BrandTeal.tint : nil)
            .accessibilityIdentifier("selectMoreToggle")
        }
    }

    // Select All / Deselect All menu — touch-accessible on both platforms
    @ViewBuilder
    private var selectionMenu: some View {
        let page = documentState.currentPageIndex
        let pageRegionCount = redactionState.regions[page]?.count ?? 0
        let selectedCount = redactionState.selectedRegionIDs.count
        if pageRegionCount > 0 {
            Menu {
                Button("Select All on Page", systemImage: "checkmark.circle") {
                    redactionState.selectAllOnPage(page)
                }
                .disabled(!redactionState.canSelectAllOnPage(page))
                if selectedCount > 0 {
                    Button("Deselect All", systemImage: "xmark.circle") {
                        redactionState.deselectAllRegions()
                    }
                }
            } label: {
                // Verb-object menu label (was the bare noun
                // "Selection").
                // The off state is a none-selected STATE
                // indicator, not an action icon — plain "circle"
                // instead of the unfilled checkmark glyph.
                Label("Select Boxes", systemImage: selectedCount > 0
                      ? "checkmark.circle.fill" : "circle")
            }
        }
    }

    /// The … menu's Delete and ⌘⌫: the one delete rule (its notice for
    /// several), then Add to Selection ends through the one reset.
    func deleteSelection(noticeForOne: Bool = false) {
        let outcome = RegionDeleteRule.deleteSelection(
            redactionState: redactionState, undoManager: undoManager, toastManager: coordinator.toastManager,
            noticeForOne: noticeForOne)
        if outcome.endsAddToSelection { resetCanvasTools() }
    }

    /// The run's Stop title: processing while pages are detected or
    /// redacted (and from the Redact tap), verification while they are
    /// checked; nil where no run can be stopped.
    static func stopLabel(for kind: DocumentState.PhaseKind) -> String? {
        switch kind {
        case .detecting, .redacting: "Stop Processing"
        case .verifying: "Stop Verification"
        case .empty, .importing, .editing, .verified, .exporting, .failed: nil
        }
    }

    /// Search and Scan open the one search sheet: closed while the chrome
    /// shows a run, while a sheet is already up, and while a walk through
    /// the boxes holds the sheet slot.
    static func searchEntriesDisabled(documentState: DocumentState, redactionState: RedactionState) -> Bool {
        documentState.runChromePhaseKind != .editing || redactionState.activeSearch != nil
            || redactionState.boxWalk != nil
    }

    /// The delete's words, shared by the toolbar and the long-press menu.
    static func deleteLabel(count: Int) -> String {
        count > 1 ? "Delete \(count) Boxes" : "Delete Box"
    }

    var deleteButtonLabel: String {
        Self.deleteLabel(count: redactionState.selectedRegionIDs.count)
    }
}

/// The editor's toolbar content. On iPhone in the editing phase the trailing
/// side is the layout's pieces — the Undo control, Redact, the … menu —
/// each its own item with a fixed spacer between, and the inline title is
/// hidden (the bar leaves it no room); every other case keeps the trailing
/// group. The neutral tint is applied inside each item's view, never
/// chained in this builder.
struct EditorToolbarContent: ToolbarContent {
    let toolbar: DocumentEditorToolbar
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            toolbar.leadingToolbarItems
        }
        if toolbar.isCompactEditing {
            let layout = toolbar.layout(for: dynamicTypeSize)
            ToolbarItem(placement: .principal) {
                Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            }
            ToolbarItem(placement: .topBarTrailing) {
                toolbar.undoControl.tint(.primary)
            }
            if layout.trailing.contains(.redact) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    toolbar.redactButton
                        .buttonStyle(.glassProminent)
                        .labelStyle(.iconOnly)
                }
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            if #available(iOS 27, *) {
                // Our own … menu on iOS 27, where the system's
                // (`.secondaryAction`) shares one capsule with a disabled
                // Redact. Earlier iOS keeps the system's.
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        toolbar.secondaryActionToolbarItems(layout: layout)
                    } label: {
                        Label("More", systemImage: "ellipsis")
                    }
                    .tint(.primary)
                    .accessibilityIdentifier(DocumentEditorToolbar.moreMenuIdentifier)
                }
            } else {
                ToolbarItemGroup(placement: .secondaryAction) {
                    toolbar.secondaryActionToolbarItems(layout: layout)
                }
            }
        } else {
            ToolbarItemGroup(placement: .topBarTrailing) {
                toolbar.trailingToolbarItems
            }
        }
    }
}
