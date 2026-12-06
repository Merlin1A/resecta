import SwiftUI

/// The box card: the second small card, which steps through every box of
/// the document in reading order. It sits where the Search card sits at
/// its compact float, at the same height, and is drawn from the same parts
/// and constants: the parked arrows (`ResultNavSite.parked`, the circular
/// icon style), a Done capsule drawn as Apply is, and the card's own
/// numbers (`CompactCard`, `CompactFloatDetent.rowHeight`) read by name,
/// so a retune moves both cards. It is a card of its
/// own, not a shared component: the Search card's cluster builders belong
/// to the search session.
///
/// One row, Delete leading, the arrows ↑ ↓ between and Done trailing, then
/// one centred line of text under it: "Box 3 of 17 · Page 1". The line hides from XXXL up, as
/// the Search card's counter does; each step is still spoken.
///
/// The card pads its top by the Search card's grabber inset and the card's
/// own top padding, and draws no grabber: it has one detent and nothing to
/// drag up to, and a swipe down ends the walk. So its row sits where the
/// Search card's row sits.
///
/// The card writes the toast hosts' clearance, as the Search sheet does, so
/// a message posted during the walk is drawn above it. It reconciles the
/// session after every change that can move the walk (a box made, moved or
/// deleted; the selection; the page shown; the phase; a scroll request
/// consumed).
///
/// Delete removes the selection when it is exactly one box, through the
/// editor's one delete door, and always posts the delete notice with Undo.
/// The selection bar steps aside while the card is up, so this is the
/// walk's Delete.
struct BoxWalkCard: View {
    let session: BoxWalkSession
    /// The toast hosts' clearance as the editor's bottom chrome stands at
    /// the moment of the write (parked while the walk is live).
    let toastClearance: () -> CGFloat
    /// Deletes the selection, with the notice for one box.
    let onDelete: () -> Void

    @Environment(RedactionState.self) private var redactionState
    @Environment(DocumentState.self) private var documentState
    @Environment(ToastQueueManager.self) private var toastManager
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The box the card last spoke the walk's line for.
    @State private var lastSpokenID: UUID?

    /// The type size from which the line under the row is hidden.
    nonisolated static let countLineHiddenFrom: DynamicTypeSize = .xxxLarge

    var body: some View {
        // The line pads its top by the Search card's one named gap; the
        // stack adds none, so the two cards' lines sit alike.
        VStack(spacing: 0) {
            BoxWalkCardRow(
                back: { step(.back) }, forward: { step(.forward) }, done: { session.end(.done) },
                delete: onDelete,
                deleteEnabled: Self.deleteEnabled(selectedCount: redactionState.selectedRegionIDs.count))
            if Self.showsCountLine(at: dynamicTypeSize) {
                Text(Self.countLine(session.count, page: shownPage))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(ResectaTokens.SemanticColor.supportText)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, CompactCard.sideInset)
                    .accessibilityLabel(Self.spokenLine(session.count, page: shownPage))
                    .accessibilityIdentifier("boxWalkCounter")
                    .accessibilitySortPriority(BoxWalkCardRow.SortPriority.counter)
                    // Outside the line's element, so its frame starts under the gap.
                    .padding(.top, CompactCard.countLineGap)
            }
        }
        .padding(.top, CompactFloatDetent.grabberInset + CompactCard.rowTopPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Boxes")
        .accessibilityIdentifier("boxWalkCard")
        .onAppear {
            toastManager.bottomClearance = toastClearance()
            speakTheWalksLine()
        }
        .onDisappear { toastManager.bottomClearance = toastClearance() }
        .onChange(of: dynamicTypeSize) { _, _ in toastManager.bottomClearance = toastClearance() }
        .onChange(of: redactionState.regionVersion) { _, _ in session.reconcile() }
        .onChange(of: redactionState.selectedRegionIDs) { _, _ in session.reconcile() }
        .onChange(of: documentState.currentPageIndex) { _, _ in session.reconcile() }
        .onChange(of: documentState.runChromePhaseKind) { _, _ in session.reconcile() }
        .onChange(of: documentState.lastConsumedCanvasScrollToken) { _, _ in session.reconcile() }
        // The walk moved without its arrows: it followed the selection, or
        // a delete moved it on.
        .onChange(of: session.currentID) { _, newID in
            if Self.speaksOnMove(newID: newID, lastSpoken: lastSpokenID) { speakTheWalksLine() }
        }
    }

    /// One step, then its spoken line.
    private func step(_ direction: BoxWalk.Direction) {
        session.step(direction)
        speakTheWalksLine()
    }

    private func speakTheWalksLine() {
        lastSpokenID = session.currentID
        toastManager.announce(Self.spokenLine(session.count, page: shownPage))
    }

    /// Delete is live with exactly one box selected: the one whose handles
    /// show. The card shows no selection count, so it never deletes several.
    nonisolated static func deleteEnabled(selectedCount: Int) -> Bool {
        selectedCount == 1
    }

    /// Whether the walk's line is spoken when the current box changes by a
    /// follow or a delete's move. The arrows speak their own line, so a box
    /// already spoken for is not spoken again.
    nonisolated static func speaksOnMove(newID: UUID?, lastSpoken: UUID?) -> Bool {
        guard let newID else { return false }
        return newID != lastSpoken
    }

    /// The current box's page, counted from 1; the page the walk last
    /// framed while the current box is gone and not yet replaced.
    private var shownPage: Int {
        (session.currentID.flatMap { redactionState.pageIndex(for: $0) } ?? session.pageSeen) + 1
    }

    /// The line under the row.
    nonisolated static func countLine(_ count: BoxWalkSession.Count, page: Int) -> String {
        "Box \(count.k) of \(count.n) \u{00B7} Page \(page)"
    }

    /// The line as spoken, and on each step: a comma for the dot, so
    /// VoiceOver reads no symbol.
    nonisolated static func spokenLine(_ count: BoxWalkSession.Count, page: Int) -> String {
        "Box \(count.k) of \(count.n), page \(page)"
    }

    nonisolated static func showsCountLine(at size: DynamicTypeSize) -> Bool {
        size < countLineHiddenFrom
    }
}

/// The box card's row: Delete leading, the arrows ↑ ↓ between, 8 apart, and
/// Done trailing, the filled capsule that Apply is; the three are spread
/// evenly. ⌘G and ⇧⌘G ride the arrows, as on the Search card, whose pair
/// they are: up for the box before, down for the next (the two cards are
/// never up together). Delete has no shortcut of its own: ⌘⌫ is the …
/// menu's. The row's floor is the Search card's.
struct BoxWalkCardRow: View {
    let back: () -> Void
    let forward: () -> Void
    let done: () -> Void
    let delete: () -> Void
    let deleteEnabled: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// VoiceOver's order: the walk's own controls first, so Delete is never
    /// the first element focused.
    enum SortPriority {
        static let back: Double = 5
        static let forward: Double = 4
        static let counter: Double = 3
        static let delete: Double = 2
        static let done: Double = 1
    }

    private typealias Bar = DocumentEditorView

    var body: some View {
        HStack(spacing: 0) {
            deleteButton
            Spacer(minLength: ResectaTokens.Spacing.sm)
            HStack(spacing: ResultNavSite.parked.pairSpacing) {
                Button {
                    back()
                } label: {
                    SearchAndRedactSheet.circularIconLabel(
                        "chevron.up", diameter: ResultNavSite.parked.diameter,
                        glyphPointSize: ResultNavSite.parked.glyphPointSize)
                }
                .buttonStyle(.circularIcon)
                .accessibilityLabel("Previous box")
                .accessibilityIdentifier("boxWalkPrevious")
                .accessibilitySortPriority(SortPriority.back)
                .keyboardShortcut("g", modifiers: [.command, .shift])
                Button {
                    forward()
                } label: {
                    SearchAndRedactSheet.circularIconLabel(
                        "chevron.down", diameter: ResultNavSite.parked.diameter,
                        glyphPointSize: ResultNavSite.parked.glyphPointSize)
                }
                .buttonStyle(.circularIcon)
                .accessibilityLabel("Next box")
                .accessibilityIdentifier("boxWalkNext")
                .accessibilitySortPriority(SortPriority.forward)
                .keyboardShortcut("g", modifiers: .command)
            }
            Spacer(minLength: ResectaTokens.Spacing.sm)
            Button {
                done()
            } label: {
                Text("Done")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, CompactCard.applyPadding)
                    .frame(minHeight: CompactCard.applyHeight)
                    .background(ResectaTokens.BrandTeal.fill, in: Capsule())
                    .contentShape(Rectangle())
            }
            .buttonStyle(.capsulePress)
            .accessibilityIdentifier("boxWalkDone")
            .accessibilitySortPriority(SortPriority.done)
        }
        .padding(.horizontal, CompactCard.sideInset)
        .frame(minHeight: CompactFloatDetent.rowHeight)
    }

    /// The selection bar's Delete, drawn on the card: its word in a capsule
    /// of Apply's height on the circle wash, or, at the sizes where the bar
    /// shows symbols, its trash symbol in a circle. Dimmed, both button
    /// styles take the bar's dimmed opacity.
    @ViewBuilder
    private var deleteButton: some View {
        if Bar.selectionBarUsesSymbols(dynamicTypeSize) {
            Button {
                delete()
            } label: {
                Image(systemName: Bar.selectionBarDeleteSymbol)
                    .font(.system(size: ResultNavSite.parked.glyphPointSize))
                    .foregroundStyle(Bar.selectionBarDeleteSymbolColour)
                    .frame(width: ResultNavSite.parked.diameter, height: ResultNavSite.parked.diameter)
                    .background(CircularIconButtonStyle.wash, in: Circle())
                    .frame(width: ResectaTokens.TouchTarget.minimum, height: ResectaTokens.TouchTarget.minimum)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.circularIcon)
            .modifier(DeleteButtonTraits(enabled: deleteEnabled))
        } else {
            Button {
                delete()
            } label: {
                Text(Bar.selectionBarDeleteWord)
                    .font(.headline)
                    .foregroundStyle(Bar.selectionBarDeleteWordColour)
                    .lineLimit(1)
                    .padding(.horizontal, CompactCard.applyPadding)
                    .frame(minHeight: CompactCard.applyHeight)
                    .background(CircularIconButtonStyle.wash, in: Capsule())
                    .contentShape(Rectangle())
            }
            .buttonStyle(.capsulePress)
            .modifier(DeleteButtonTraits(enabled: deleteEnabled))
        }
    }
}

/// What the card's Delete carries in both of its forms.
private struct DeleteButtonTraits: ViewModifier {
    let enabled: Bool

    private typealias Bar = DocumentEditorView

    func body(content: Content) -> some View {
        content
            .disabled(!enabled)
            .accessibilityLabel(Bar.selectionBarDeleteSpoken(1))
            .accessibilityIdentifier("boxWalkDelete")
            .accessibilitySortPriority(BoxWalkCardRow.SortPriority.delete)
            .accessibilityShowsLargeContentViewer {
                Label(Bar.selectionBarDeleteWord, systemImage: Bar.selectionBarDeleteSymbol)
            }
    }
}
