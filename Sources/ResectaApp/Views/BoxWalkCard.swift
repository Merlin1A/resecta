import SwiftUI

/// The box card: the second small card, which steps through every box of
/// the document in reading order. It sits where the Search card sits at
/// its compact float, at the same height, and is drawn from the same parts
/// and constants: the parked arrows (`ResultNavSite.parked`, the circular
/// icon style), and a Done capsule drawn as Apply is. It is a card of its
/// own, not a shared component: the Search card's cluster builders belong
/// to the search session.
///
/// One row, the arrows ↑ ↓ leading and Done trailing, then one centred line
/// of text under it: "Box 3 of 17 · Page 1". The line hides from XXXL up, as
/// the Search card's counter does; each step is still spoken.
///
/// The card pads its top by the Search card's grabber inset and draws no
/// grabber: it has one detent and nothing to drag up to, and a swipe down
/// ends the walk. So its row sits where the Search card's row sits.
///
/// The card writes the toast hosts' clearance, as the Search sheet does, so
/// a message posted during the walk is drawn above it. It reconciles the
/// session after every change that can move the walk (a box made, moved or
/// deleted; the selection; the page shown; the phase; a scroll request
/// consumed).
struct BoxWalkCard: View {
    let session: BoxWalkSession
    /// The toast hosts' clearance as the editor's bottom chrome stands at
    /// the moment of the write (parked while the walk is live).
    let toastClearance: () -> CGFloat

    @Environment(RedactionState.self) private var redactionState
    @Environment(DocumentState.self) private var documentState
    @Environment(ToastQueueManager.self) private var toastManager
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The gap between the row and the line under it.
    private static let countLineGap: CGFloat = 6

    /// The type size from which the line under the row is hidden.
    nonisolated static let countLineHiddenFrom: DynamicTypeSize = .xxxLarge

    var body: some View {
        VStack(spacing: Self.countLineGap) {
            BoxWalkCardRow(
                back: { step(.back) }, forward: { step(.forward) }, done: { session.end(.done) })
            if Self.showsCountLine(at: dynamicTypeSize) {
                Text(Self.countLine(session.count, page: shownPage))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(ResectaTokens.SemanticColor.supportText)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, ResectaTokens.Spacing.md)
                    .accessibilityLabel(Self.spokenLine(session.count, page: shownPage))
                    .accessibilityIdentifier("boxWalkCounter")
            }
        }
        .padding(.top, CompactFloatDetent.grabberInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Boxes")
        .accessibilityIdentifier("boxWalkCard")
        .onAppear {
            toastManager.bottomClearance = toastClearance()
            toastManager.announce(Self.spokenLine(session.count, page: shownPage))
        }
        .onDisappear { toastManager.bottomClearance = toastClearance() }
        .onChange(of: dynamicTypeSize) { _, _ in toastManager.bottomClearance = toastClearance() }
        .onChange(of: redactionState.regionVersion) { _, _ in session.reconcile() }
        .onChange(of: redactionState.selectedRegionIDs) { _, _ in session.reconcile() }
        .onChange(of: documentState.currentPageIndex) { _, _ in session.reconcile() }
        .onChange(of: documentState.runChromePhaseKind) { _, _ in session.reconcile() }
        .onChange(of: documentState.lastConsumedCanvasScrollToken) { _, _ in session.reconcile() }
    }

    /// One step, then its spoken line.
    private func step(_ direction: BoxWalk.Direction) {
        session.step(direction)
        toastManager.announce(Self.spokenLine(session.count, page: shownPage))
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

/// The box card's row: the arrows ↑ ↓ leading, 8 apart, and Done trailing,
/// the filled capsule that Apply is. ⌘G and ⇧⌘G ride the arrows, as on the
/// Search card, whose pair they are: up for the box before, down for the
/// next (the two cards are never up together). The row's floor is
/// the Search card's.
struct BoxWalkCardRow: View {
    let back: () -> Void
    let forward: () -> Void
    let done: () -> Void

    var body: some View {
        HStack(spacing: 0) {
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
                .keyboardShortcut("g", modifiers: .command)
            }
            Spacer(minLength: ResectaTokens.Spacing.sm)
            Button {
                done()
            } label: {
                Text("Done")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, ResectaTokens.Spacing.md)
                    .frame(minHeight: ResectaTokens.TouchTarget.minimum)
                    .background(ResectaTokens.BrandTeal.fill, in: Capsule())
                    .contentShape(Rectangle())
            }
            .buttonStyle(.capsulePress)
            .accessibilityIdentifier("boxWalkDone")
        }
        .padding(.horizontal, ResectaTokens.Spacing.md)
        .frame(minHeight: ResectaTokens.TouchTarget.minimum)
    }
}
