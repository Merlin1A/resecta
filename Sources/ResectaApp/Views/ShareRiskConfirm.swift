import SwiftUI
import RedactionEngine

// The share-risk confirm, moved out of `DocumentEditorView.swift` (the
// hub) along its `// MARK: - Share-risk confirm sheet` seam: the three
// pure predicates over a `VerificationReport` plus the caller's
// acknowledgement (`shareNeedsFailConfirm` · `shareNeedsSkippedConfirm` ·
// `shareNeedsIncompleteWarnConfirm`), the confirm copy, the completion
// function, the verdict value (`ShareRiskConfirmKind`), the presentation
// modifier, the sheet and the slide control. The hub keeps
// `handleExportTap` (the routing) and `beginExport` (the share sheet);
// the hub's `body` mounts `ShareRiskConfirmPresentation` as before.

extension DocumentEditorView {

    // MARK: - Share-risk predicates
    /// FAIL override / "Option B": a standing FAIL verdict (not yet
    /// user-overridden) means Share must route through a one-time "Share
    /// Anyway" confirmation before exporting — it no longer hard-blocks the
    /// Share card. Pure + `static` so the predicate is one source of truth and
    /// is unit-testable without a SwiftUI host (mirrors
    /// `VerificationResultsView.shareDisabled`).
    /// An ATTENTION verdict (un-redacted residual text) keeps the same
    /// one-time confirm: the tier re-class changes presentation, not the
    /// share-time acknowledgment. WARN and PASS stay confirm-free.
    /// `report` alone can no longer answer whether
    /// the confirm is needed — `report.userOverrodeFailure` is a write-only
    /// mirror now (see `DocumentState.failShareAcknowledged`), because a
    /// value that lived and died with the report couldn't be re-armed when
    /// the user backed out of the share sheet without sending.
    /// The predicate takes `acknowledged` as an explicit parameter instead,
    /// sourced at the call site from `DocumentState.failShareAcknowledged`
    /// — `acknowledged == true` makes the confirm a no-op for THIS send
    /// ("confirm once per attempt", not "once per report").
    static func shareNeedsFailConfirm(report: VerificationReport, acknowledged: Bool) -> Bool {
        (report.overallStatus.isFail || report.overallStatus.isAttention)
            && !acknowledged
    }

    /// Skipped-share confirm predicate: a SKIPPED report (verification never
    /// ran — any skip reason) not yet acknowledged for sharing routes the
    /// Share tap through a one-time confirm before exporting. Same shape as
    /// `shareNeedsFailConfirm(report:acknowledged:)`: pure + `static` so it
    /// is unit-testable without a SwiftUI host, and the acknowledgement
    /// conjunct makes it one-time per attempt. WARN and PASS deliberately
    /// stay confirm-free. `acknowledged` is sourced at the call site
    /// from `DocumentState.skippedShareAcknowledged` — see
    /// `shareNeedsFailConfirm(report:acknowledged:)`'s doc comment for why
    /// the report's own `userAcknowledgedSkippedShare` is a write-only
    /// mirror rather than the read source now.
    static func shareNeedsSkippedConfirm(report: VerificationReport, acknowledged: Bool) -> Bool {
        report.overallStatus.isSkipped && !acknowledged
    }

    /// Incomplete-WARN share-risk confirm predicate. A WARN takes this
    /// confirm when a check did not run in full on the output: any SKIPPED
    /// layer (the digest-less verify-only degrade, with or without routine
    /// WARN layers beside it) or any could-not-verify WARN layer
    /// (`CouldNotVerifyWarn.matches`). Either way the confirm sheet lists
    /// the could-not-verify and skipped checks under its own title and
    /// list header. A WARN made
    /// only of routine notes (a structural or metadata note, a positional
    /// graze, an attestation mismatch) stays confirm-free.
    /// `report` alone can't carry the acknowledgement (`VerificationReport`
    /// lives in the fenced Packages/RedactionEngine), so unlike its two
    /// siblings this predicate takes `acknowledged` as an explicit
    /// parameter, sourced at the call site from
    /// `DocumentState.incompleteWarnShareAcknowledged`. Pure + `static` for
    /// the same testability reason as the two siblings.
    /// The Share tap's gate (moved from `handleExportTap`): the confirm
    /// family the tap routes through, or nil to share directly. In order:
    /// a standing FAIL/ATTENTION verdict (FAIL override / "Option B"; WARN,
    /// INFO and PASS and an overridden FAIL fall through), an unacknowledged
    /// SKIPPED report (the redaction was never verified), an incomplete WARN
    /// (skipped digest-dependent layers or a could-not-verify WARN) — the
    /// three exclusive by `overallStatus` — then, on any verdict, source
    /// annotations over text no box covers (`concealedPages`), then possible
    /// items left (`shareNeedsPossibleItemsConfirm`); every family's sheet
    /// carries the last two families' lines as well. One gate for every
    /// reason to ask before a send.
    static func shareConfirmKind(
        report: VerificationReport, documentState: DocumentState, concealedPages: [Int]
    ) -> ShareRiskConfirmKind? {
        if shareNeedsFailConfirm(report: report, acknowledged: documentState.failShareAcknowledged) {
            return .failOrAttention(report)
        }
        if shareNeedsSkippedConfirm(report: report, acknowledged: documentState.skippedShareAcknowledged) {
            return .skipped(report)
        }
        if shareNeedsIncompleteWarnConfirm(report: report, acknowledged: documentState.incompleteWarnShareAcknowledged) {
            return .incompleteWarn(report)
        }
        if shareNeedsConcealedAnnotationsConfirm(
            pages: concealedPages, acknowledged: documentState.concealedAnnotationsShareAcknowledged) {
            return .concealedAnnotations(report)
        }
        if shareNeedsPossibleItemsConfirm(
            report: report, formFieldCount: documentState.sourceFilledFormFieldCount,
            acknowledged: documentState.possibleItemsShareAcknowledged) {
            return .possibleItems(report)
        }
        return nil
    }

    /// Possible-items confirm predicate: the Detection Sweep reports possible
    /// items remaining on the output (`possibleItemLines`), or the original's
    /// filled form values were not carried into it, not yet acknowledged for
    /// this send — on every verdict, PASS included.
    static func shareNeedsPossibleItemsConfirm(report: VerificationReport, formFieldCount: Int, acknowledged: Bool) -> Bool {
        !acknowledged && !possibleItemLines(report: report, formFieldCount: formFieldCount).isEmpty
    }

    /// The possible-items lines, the same words as the results screen: the
    /// sweep's remaining-items sentence under its title, and the form values'
    /// results sentence. Empty when neither applies.
    static func possibleItemLines(report: VerificationReport, formFieldCount: Int) -> [String] {
        var lines = report.layers.filter(VerificationRowModel.hasItemsRemaining).map {
            "\(VerificationRowModel.title(for: $0)): \(VerificationRowModel.sweepRemainingCaption($0))"
        }
        if formFieldCount > 0 {
            lines.append(ResultsFinding.filledFormValuesNotCarried(count: formFieldCount).sentence)
        }
        return lines
    }

    /// Concealing-annotations confirm predicate: annotations in the source
    /// covered text no redaction box covers (`ConcealingAnnotations.pages`),
    /// not yet acknowledged for this send — on EVERY verdict, PASS included:
    /// the checks read the output, where the annotation is gone and the text
    /// is ordinary page text. Read last in `handleExportTap`; when another
    /// family presents, its sheet carries the same line.
    static func shareNeedsConcealedAnnotationsConfirm(pages: [Int], acknowledged: Bool) -> Bool {
        !pages.isEmpty && !acknowledged
    }

    static func shareNeedsIncompleteWarnConfirm(
        report: VerificationReport, acknowledged: Bool
    ) -> Bool {
        guard report.overallStatus.isWarn, !acknowledged else { return false }
        let skippedCount = report.layers.filter(\.status.isSkipped).count
        if skippedCount > 0 { return true }
        return report.layers.contains(where: CouldNotVerifyWarn.matches)
    }

    /// Titles for the bespoke share-risk confirm sheet, one per family:
    /// FAIL/ATTENTION, incomplete-WARN, SKIPPED.
    static let shareRiskConfirmTitle = "Share with reported issues?"
    static let shareIncompleteConfirmTitle = "Share with incomplete checks?"
    static let shareSkippedConfirmTitle = "Share without verification?"
    static let sharePossibleItemsConfirmTitle = "Share with possible items left?"

    /// List headers: the FAIL/ATTENTION family's, and the incomplete-WARN
    /// family's.
    static let shareRiskConfirmListHeader = "These checks reported issues or did not run in full:"
    static let shareIncompleteListHeader = "These checks did not run in full:"

    /// One fact line per row, composed from the check's title, the outcome
    /// and the 1-based pages — "Boxed Text in the File: needs review on page
    /// 2" — so the sheet stays content-free: no engine sentence (one of
    /// them names a font) and no matched text.
    static func confirmFactLine(layer: LayerResult, outcome: String) -> String {
        confirmFactLine(layer: layer, outcome: outcome, pages: VerificationRowModel.namedPages(layer))
    }

    /// The same line with the pages of one of a check's two rows.
    static func confirmFactLine(layer: LayerResult, outcome: String, pages: [Int]?) -> String {
        let title = VerificationRowModel.title(for: layer)
        let location = VerificationRowModel.pageLocation(pages).map { " \($0)" } ?? ""
        return "\(title): \(outcome)\(location)"
    }

    /// At-risk item lines for the FAIL/ATTENTION confirm family: every
    /// failed or needs-review layer, in engine order, then the same
    /// report's could-not-verify and skipped checks — the confirmation
    /// lists every check that did not run in full, as the published
    /// documents say, not only the ones that reported issues. Static so
    /// the derivation is unit-testable without a SwiftUI host.
    static func atRiskItemLines(report: VerificationReport) -> [String] {
        let atRisk: [String] = report.layers.compactMap { layer in
            if layer.status.isFail { return confirmFactLine(layer: layer, outcome: "failed") }
            if layer.status.isAttention { return confirmFactLine(layer: layer, outcome: "needs review") }
            return nil
        }
        return atRisk + couldNotVerifyItemLines(report: report).filter { !atRisk.contains($0) }
    }

    /// Item lines for the incomplete-WARN confirm family: every check that
    /// could not verify part of the output (`CouldNotVerifyWarn.matches`),
    /// every failed or needs-review check that also could not read part of
    /// its input (its line built from that part's pages, never the issue's),
    /// and every skipped check, in engine order — "Box Fill: skipped".
    /// Static so the derivation is unit-testable without a
    /// SwiftUI host.
    static func couldNotVerifyItemLines(report: VerificationReport) -> [String] {
        report.layers.compactMap { layer in
            if layer.status.isSkipped { return "\(VerificationRowModel.title(for: layer)): skipped" }
            if CouldNotVerifyWarn.matches(layer) {
                return confirmFactLine(layer: layer, outcome: "could not verify")
            }
            return couldNotVerifyPartLine(layer: layer)
        }
    }

    /// The line for the part a failed or needs-review check could not read,
    /// its pages the part's own, never the issue's: "OCR Check: could not
    /// verify on page 2". Nil for any other result. The results screen's
    /// row for that part reads the same line.
    static func couldNotVerifyPartLine(layer: LayerResult) -> String? {
        guard layer.status.isFail || layer.status.isAttention, layer.couldNotVerifyPart != nil else { return nil }
        let title = VerificationRowModel.title(for: layer)
        let location = VerificationRowModel.pageLocation(layer.couldNotVerifyPartPages).map { " \($0)" } ?? ""
        return "\(title): could not verify\(location)"
    }

    /// Skip-fact line for the SKIPPED confirm family, by why the report was
    /// skipped; the sheet draws the choices as the slide control + Go back,
    /// so this line names only the fact. No default: a new reason does not
    /// build until it has its line.
    static func shareRiskConfirmSkipFactLine(reason: VerificationReport.SkipReason) -> String {
        switch reason {
        case .autoVerifyOff: "Verification did not run on this PDF."
        case .error: "Verification could not finish on this PDF."
        case .cancelled: "Verification stopped early on this PDF."
        }
    }

    /// Deselected-items fact line for the confirm sheet — the results
    /// screen's own deselection line, verbatim.
    static func deselectedItemsConfirmLine(count: Int, total: Int) -> String {
        VerificationResultsView.deselectionRowText(deselected: count, total: total)
    }

    /// Engagement-control completion label (the slide track's
    /// visible + accessible text).
    static let shareRiskConfirmSlideLabel = "Slide to share anyway"

    /// KI-4: the output was purged while backgrounded. `.verified →
    /// .failed` is not a legal pair, so the failure takes the route every
    /// other export failure takes, through `.exporting`.
    static func failExportForPurgedOutput(documentState: DocumentState) {
        documentState.transition(to: .exporting)
        documentState.transition(to: .failed(
            error: .exportError(.filePurged),
            returnPhase: .editing
        ))
    }

    /// Test seam: overridable in tests to assert the confirm's haptic fired
    /// without CoreHaptics/hardware (mirrors the "Test seam:" convention
    /// already used elsewhere, e.g. PipelineCoordinator's replay-order
    /// hooks). `playExportConfirmation()` is a minimal revival —
    /// see ResectaTokens.swift.
    static var shareRiskConfirmHaptic: () -> Void = {
        ResectaTokens.Haptics.playExportConfirmation()
    }

    /// Confirm-sheet completion. Records the acknowledgement for
    /// whichever family presented (routes through the same three
    /// DocumentState methods the old two `.alert`s used, plus the new
    /// third), fires the haptic seam once, then re-reads `documentState
    /// .phase` for the live report and exports it — re-reading rather than
    /// trusting `kind`'s captured report mirrors the former `.alert`
    /// actions' lifecycle (a phase change racing the presented sheet is
    /// possible in principle; the re-read is the same defense they used).
    /// A plain `static` function with explicit dependencies (no SwiftUI
    /// coupling) so a unit test can call it directly and assert on
    /// `documentState`, the haptic spy, and the `beginExport` spy.
    static func completeShareRiskConfirm(
        kind: ShareRiskConfirmKind,
        documentState: DocumentState,
        beginExport: (VerificationReport) -> Void
    ) {
        switch kind {
        case .failOrAttention:
            documentState.overrideVerificationFailure()
        case .skipped:
            documentState.acknowledgeSkippedShare()
        case .incompleteWarn:
            documentState.acknowledgeIncompleteWarnShare()
        case .concealedAnnotations, .possibleItems:
            break
        }
        // Every family's sheet carries the concealing-annotations and the
        // possible-items lines when they apply, so a completed confirm
        // acknowledges them as well.
        documentState.acknowledgeConcealedAnnotationsShare()
        documentState.acknowledgePossibleItemsShare()
        shareRiskConfirmHaptic()
        if case .verified(let report) = documentState.phase {
            beginExport(report)
        }
    }
}

// MARK: - Share-risk confirm sheet

/// The three families of confirm that route through the bespoke share-risk
/// confirm sheet, each carrying the report that triggered it (for display —
/// `completeShareRiskConfirm` re-reads `documentState.phase` for the actual
/// export, not this captured value). Mutually exclusive by construction:
/// `handleExportTap` sets at most one, gated by `overallStatus`, which can
/// never simultaneously satisfy more than one of the three predicates.
enum ShareRiskConfirmKind: Identifiable {
    /// FAIL override / "Option B", widened to ATTENTION (the residual
    /// tier — the tier re-class changes presentation, not the
    /// share-time acknowledgment).
    case failOrAttention(VerificationReport)
    /// Verification never ran (any `SkipReason`).
    case skipped(VerificationReport)
    /// WARN whose digest-dependent layers were skipped, or whose layers
    /// include a could-not-verify WARN (`CouldNotVerifyWarn`).
    case incompleteWarn(VerificationReport)
    /// Annotations in the source covered text no redaction box covers, and
    /// no other family applies (`ConcealingAnnotations`).
    case concealedAnnotations(VerificationReport)
    /// The Detection Sweep left possible items, or form values were not
    /// carried over, and no other family applies (`possibleItemLines`).
    case possibleItems(VerificationReport)

    var id: String {
        switch self {
        case .failOrAttention: "failOrAttention"
        case .skipped: "skipped"
        case .incompleteWarn: "incompleteWarn"
        case .concealedAnnotations: "concealedAnnotations"
        case .possibleItems: "possibleItems"
        }
    }

    /// The captured report, for display derivation.
    var report: VerificationReport {
        switch self {
        case .failOrAttention(let r), .skipped(let r), .incompleteWarn(let r), .concealedAnnotations(let r),
             .possibleItems(let r): r
        }
    }

    /// Accessibility identifier of the element that completes the share —
    /// the slide (`SlideToShareControl`), one accessibility element.
    /// `shareAnywayConfirm` / `shareSkippedConfirm` are the former
    /// `.alert` Share buttons' identifiers, kept stable across the
    /// alert→sheet restructure; `shareIncompleteWarnConfirm` is new.
    var accessibilityIdentifier: String {
        switch self {
        case .failOrAttention: "shareAnywayConfirm"
        case .skipped: "shareSkippedConfirm"
        case .incompleteWarn: "shareIncompleteWarnConfirm"
        case .concealedAnnotations: "shareConcealedAnnotationsConfirm"
        case .possibleItems: "sharePossibleItemsConfirm"
        }
    }

    /// The sheet's title for this family.
    var title: String {
        switch self {
        case .failOrAttention: DocumentEditorView.shareRiskConfirmTitle
        case .incompleteWarn: DocumentEditorView.shareIncompleteConfirmTitle
        case .skipped: DocumentEditorView.shareSkippedConfirmTitle
        case .concealedAnnotations: ConcealingAnnotations.confirmTitle
        case .possibleItems: DocumentEditorView.sharePossibleItemsConfirmTitle
        }
    }

    /// The list header for this family; nil for SKIPPED, whose fact line
    /// stands alone.
    var listHeader: String? {
        switch self {
        case .failOrAttention: DocumentEditorView.shareRiskConfirmListHeader
        case .incompleteWarn: DocumentEditorView.shareIncompleteListHeader
        case .skipped, .concealedAnnotations, .possibleItems: nil
        }
    }

    /// The lines the confirm sheet lists under `listHeader`: the at-risk
    /// layers for FAIL/ATTENTION, the could-not-verify and skipped layers
    /// for incomplete-WARN, none for SKIPPED (its fact line stands alone). A pure derivation from
    /// the captured report so the sheet's composition is unit-testable
    /// without a SwiftUI host.
    var itemLines: [String] {
        switch self {
        case .failOrAttention(let report):
            DocumentEditorView.atRiskItemLines(report: report)
        case .incompleteWarn(let report):
            DocumentEditorView.couldNotVerifyItemLines(report: report)
        case .skipped, .concealedAnnotations, .possibleItems:
            []
        }
    }
}

/// The bespoke share-risk confirm sheet, extracted from DocumentEditorView
/// .body so its modifier chain stays within the type-checker's expression
/// budget (mirrors the former two-.alert `ShareConfirmAlerts` this
/// replaces).
///
/// Replaces the former text-variant system `.alert`s for
/// FAIL/ATTENTION and SKIPPED, and adds the third incomplete-WARN family,
/// with one content-engaging step: the confirm
/// names the specific at-risk items and requires a swipe-class engagement
/// (never type-to-confirm) rather than a single default-focused alert
/// button. "Slide to share anyway" records the acknowledgement on
/// `documentState` (`completeShareRiskConfirm`), fires the restored
/// `playExportConfirmation()` haptic once, then re-reads the live report
/// and exports it — same post-share lifecycle the former `.alert` Share
/// actions used (02-FIX "Change set 2").
struct ShareRiskConfirmPresentation: ViewModifier {
    @Binding var kind: ShareRiskConfirmKind?
    let documentState: DocumentState
    /// The app's one capture monitor, passed down as a value (`ShieldedSheetContent`).
    let captureMonitor: ScreenCaptureMonitor
    let deselectionSnapshot: RedactionState.DeselectionSnapshot?
    let beginExport: (VerificationReport) -> Void
    /// 0-based pages where a source annotation covered text no box covers
    /// (`ConcealingAnnotations.pages`), read at the Share tap.
    var concealedPages: [Int] = []
    /// The confirm asks for a choice: brief messages wait under it.
    @Environment(ToastQueueManager.self) private var toastManager

    /// The confirmed family, held from the confirm until the sheet has
    /// gone. The export presents the system share sheet from the top view
    /// controller; started while this sheet is still up, it is presented
    /// on this sheet and dismissed with it, so it never shows and the
    /// editor is left on "Preparing for sharing…".
    @State private var confirmed: ShareRiskConfirmKind?

    func body(content: Content) -> some View {
        content
            .sheet(item: $kind, onDismiss: {
                guard let confirmedKind = confirmed else { return }
                confirmed = nil
                DocumentEditorView.completeShareRiskConfirm(
                    kind: confirmedKind,
                    documentState: documentState,
                    beginExport: beginExport
                )
            }) { activeKind in
                ShareRiskConfirmSheet(
                    kind: activeKind,
                    deselectionSnapshot: deselectionSnapshot, captureMonitor: captureMonitor,
                    concealedPages: concealedPages,
                    formFieldCount: documentState.sourceFilledFormFieldCount,
                    onConfirm: {
                        confirmed = activeKind
                        kind = nil
                    },
                    onCancel: { kind = nil }
                )
                .messageLayer(toastManager, role: .holdsOnly)
                .presentationDetents([.medium])
            }
    }
}

/// Confirm-sheet content. Title, list header and lines are per family. The deselected-items line
/// is cross-cutting — it renders whenever `shouldShowDeselectionRow` is
/// true, regardless of which family presented.
struct ShareRiskConfirmSheet: View {
    let kind: ShareRiskConfirmKind
    let deselectionSnapshot: RedactionState.DeselectionSnapshot?
    /// The app's one capture monitor, passed down as a value (`ShieldedSheetContent`).
    let captureMonitor: ScreenCaptureMonitor
    var concealedPages: [Int] = []
    /// The original's filled form fields (`DocumentState.sourceFilledFormFieldCount`).
    var formFieldCount: Int = 0
    let onConfirm: () -> Void
    let onCancel: () -> Void

    private var atRiskItems: [String] { kind.itemLines }

    /// The list header + one `Label` line per item — the FAIL/ATTENTION
    /// and incomplete-WARN arms' list.
    @ViewBuilder
    private var itemList: some View {
        if let header = kind.listHeader {
            Text(header)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
        }
        ForEach(Array(atRiskItems.enumerated()), id: \.offset) { _, line in
            Label {
                Text(line).font(.subheadline)
            } icon: {
                Image(systemName: "exclamationmark.circle")
                    .foregroundStyle(.secondary)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ResectaTokens.Spacing.lg) {
            Text(kind.title)
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            // The item list can in principle be long (many failed/attention
            // layers); the slide track below must never sit inside this (or
            // any) ScrollView — a SwiftUI DragGesture inside a ScrollView
            // kills the ScrollView's own scroll.
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: ResectaTokens.Spacing.sm) {
                    switch kind {
                    case .failOrAttention:
                        itemList
                    case .skipped(let report):
                        Text(DocumentEditorView.shareRiskConfirmSkipFactLine(reason: report.skipReason))
                            .font(.subheadline)
                    case .incompleteWarn:
                        // The checks that did not run in full, listed —
                        // never the masthead's sentence, which points at
                        // the results below the sheet.
                        itemList
                    case .concealedAnnotations, .possibleItems:
                        EmptyView()   // their lines are the cross-cutting ones below
                    }

                    // Cross-cutting like the deselection line: the source's
                    // annotations covered text no box covers.
                    if !concealedPages.isEmpty {
                        Text(ConcealingAnnotations.confirmLine(pages: concealedPages))
                            .font(.subheadline)
                    }
                    // Cross-cutting too: the sweep's possible items and the
                    // form values not carried over.
                    ForEach(DocumentEditorView.possibleItemLines(report: kind.report, formFieldCount: formFieldCount),
                            id: \.self) { line in
                        Text(line).font(.subheadline)
                    }

                    // The share reminder keeps its own rule — any item left
                    // unredacted is worth a line at the share decision,
                    // whichever ledger row carried the counts.
                    if let snapshot = deselectionSnapshot, snapshot.deselectedCount > 0 {
                        Text(DocumentEditorView.deselectedItemsConfirmLine(
                            count: snapshot.deselectedCount, total: snapshot.totalCount))
                            .font(.subheadline)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Spacer(minLength: 0)

            // Footer: plain VStack, never a ScrollView — see the comment
            // above the item-list ScrollView.
            VStack(spacing: ResectaTokens.Spacing.md) {
                SlideToShareControl(
                    label: DocumentEditorView.shareRiskConfirmSlideLabel,
                    accessibilityIdentifier: kind.accessibilityIdentifier,
                    onComplete: onConfirm
                )
                Button("Go back", action: onCancel)
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("shareRiskConfirmGoBack")
            }
        }
        .padding(ResectaTokens.Spacing.lg)
        .shieldedSheetContent(monitor: captureMonitor)
    }
}

/// Engagement control: a swipe-class, cheap-but-physical slide track
/// (never type-to-confirm). Two completion paths and nothing else: the
/// visible track is the touch path (drag the knob to the end), and the
/// track is one accessibility element whose default action completes it,
/// the assistive path (VoiceOver's double-tap, Switch Control's select).
/// Nothing invisible is hit-testable, so a tap on the confirm's blank
/// space never completes it. The element carries the family's stable
/// accessibility identifier; a UI test completes it by dragging.
struct SlideToShareControl: View {
    let label: String
    let accessibilityIdentifier: String
    let onComplete: () -> Void

    @State private var dragX: CGFloat = 0
    @State private var trackWidth: CGFloat = 0
    @State private var completed = false

    private let knobDiameter: CGFloat = 44

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.secondary.opacity(0.15))
            Text(label)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
            Circle()
                .fill(Color.accentColor)
                .frame(width: knobDiameter, height: knobDiameter)
                .overlay {
                    Image(systemName: "chevron.right.2")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                }
                .offset(x: dragX)
                .gesture(dragGesture)
        }
        .frame(height: knobDiameter)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { trackWidth = geo.size.width }
                    .onChange(of: geo.size.width) { _, newValue in trackWidth = newValue }
            }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(accessibilityIdentifier)
        .accessibilityAction { complete() }
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard !completed, trackWidth > knobDiameter else { return }
                let maxX = trackWidth - knobDiameter
                dragX = min(max(0, value.translation.width), maxX)
            }
            .onEnded { _ in
                guard !completed, trackWidth > knobDiameter else { return }
                let maxX = trackWidth - knobDiameter
                if dragX >= maxX * 0.9 {
                    dragX = maxX
                    complete()
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                        dragX = 0
                    }
                }
            }
    }

    private func complete() {
        guard !completed else { return }
        completed = true
        onComplete()
    }
}
