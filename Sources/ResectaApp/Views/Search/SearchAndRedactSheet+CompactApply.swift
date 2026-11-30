import SwiftUI

// The compact handle's per-item Apply — split from
// `SearchAndRedactSheet.swift` under the M-6
// hub cap, the `+Trigger.swift` decomposition: the strip in the hub
// mounts `applyCurrentResultButton`; its gate and action live here
// beside it. Internal, not private, because the hub's strip is the
// caller.
//
// Compact is a glanceable handle — title
// + result-nav cluster + per-item Apply; every OTHER control lives at
// medium+, and the canvas owns interaction below the sheet. The button
// carries the current match — kind, page, text (`WalkSummary`) — as its
// accessibility value: the page shows the mark, so the
// strip draws nothing for it, and VoiceOver hears it here. The Apply
// marks ONLY the walk's current match: one draft
// region through the one `applyFindings` seam — the single-result
// origin, resolved by id at call time — and ONE two-leg `commitApply`
// step on the same per-window UndoManager the editor toolbar's
// Undo/Redo pair drives. Apply and stay put: the sheet
// stays parked, the phase stays `.editing`, focus does not move; the
// button reads applied (disabled) and the user chevrons on; Undo
// restores it. Implicit accept — the checkbox neither gates nor is
// required (the nudge precedent). No confirm dialog: the mark
// is undoable and toasted (no second presentation at
// compact). No keyboard shortcut — Return keeps its all-selected
// semantics. The parked sheet is drawn at 0.96 (the attached regime,
// `CompactFloatDetent`), so the 46-pt layout floor serves 44.2 pt
// effective.

extension SearchAndRedactSheet {

    // MARK: - Toast clearance at the compact float

    /// How far the bottom toast hosts lift, from the one bottom-chrome
    /// model (`ParkedChromeLayout`, the editor's own inputs read here):
    /// the hug while this sheet is parked at the compact float — so the
    /// "Marked 1 …" toast clears the strip instead of sitting beneath it
    /// — plus the page bar's measured height (the editor stores it) while
    /// the bar is up and uncovered;
    /// zero with the sheet up at a taller detent, where the sheet-local
    /// host renders inside the sheet. `sheetPresented: false` is the
    /// value the sheet leaves behind on disappearance (the bar alone).
    func toastBottomClearance(sheetPresented: Bool) -> CGFloat {
        ParkedChromeLayout(
            sheetPresented: sheetPresented,
            detent: selectedDetent,
            walkLive: searchState.isWalkLive,
            pageCount: documentState.pageCount,
            sizeClass: horizontalSizeClass,
            phase: documentState.phaseKind,
            hugHeight: CompactFloatDetent.hug(for: dynamicTypeSize),
            pageBarHeight: toastManager.pageBarHeight
        ).toastClearance
    }

    /// The sheet-local toast host's lift at a medium or large detent: the
    /// clearance plus the footer's height while the footer is up, so a
    /// notice sits above Select All and Apply, never over them.
    static func sheetToastLift(clearance: CGFloat, footerHeight: CGFloat, footerShown: Bool) -> CGFloat {
        clearance + (footerShown ? footerHeight : 0)
    }

    // MARK: - Per-item Apply (compact handle)

    /// A filled capsule — `BrandTeal.fill`, white headline label,
    /// `.capsulePress` — that reads applied once the current match is
    /// marked: ✓ "Applied" (the applied-filter chip's word) on the
    /// circle wash, `.secondary` label, disabled without the disabled
    /// dim; with no current match the capsule dims to the disabled
    /// opacity, and the line under the row says why (`dimmedReason`, by
    /// what the walk leaves; from xxxLarge the hint says it). The 46-pt LAYOUT floor and the `contentShape` sit AFTER
    /// the chrome — the hit area is the drawn frame, never an expansion.
    /// Identifier BEFORE `.disabled` so it stays on the AX surface while
    /// disabled (the detent-layout leg reads the disabled → enabled
    /// round-trip through it); the a11y label reads "Apply" then
    /// "Applied". The label's inset is the medium spacing token; the strip adds the
    /// leading inset.
    func applyCurrentResultButton() -> some View {
        Group {
            if applyCurrentResultApplied {
                Button(action: applyCurrentResult) {
                    Label(AppliedFilter.applied.rawValue, systemImage: "checkmark")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, CompactCard.applyPadding)
                        .frame(minHeight: max(ResectaTokens.TouchTarget.minimum, CompactCard.applyHeight))
                        .background(CircularIconButtonStyle.wash, in: Capsule())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Button(action: applyCurrentResult) {
                    Text("Apply")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .padding(.horizontal, CompactCard.applyPadding)
                        .frame(minHeight: max(ResectaTokens.TouchTarget.minimum, CompactCard.applyHeight))
                        .background(ResectaTokens.BrandTeal.fill, in: Capsule())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.capsulePress)
            }
        }
        // The spoken name follows the drawn state — "Applied" once the
        // match is marked (the dimmed "Apply" read as a broken
        // control) — and the value keeps the position.
        .accessibilityLabel(Self.applyAccessibilityLabel(applied: applyCurrentResultApplied))
        .accessibilityValue(walkAccessibilityValue)
        .accessibilityHint(Self.applyHint(hasCurrent: searchState.currentResult != nil,
                                          left: searchState.walkLeft, size: dynamicTypeSize))
        .accessibilityIdentifier("applyCurrentResultButton")
        .disabled(applyCurrentResultDisabled)
    }

    /// The per-item Apply capsule's spoken name in its two states: the
    /// applied-filter chip's word once the match is marked.
    nonisolated static func applyAccessibilityLabel(applied: Bool) -> String {
        applied ? AppliedFilter.applied.rawValue : "Apply"
    }

    /// Why Apply is dimmed, drawn under the row: only with no current
    /// match, and not from xxxLarge.
    nonisolated static func dimmedReason(hasCurrent: Bool, left: SearchState.WalkLeft,
                                         size: DynamicTypeSize) -> String? {
        guard !hasCurrent, size < .xxxLarge else { return nil }
        return reasonText(left)
    }

    nonisolated static let dimmedReasonText = "Step to a match to apply it."
    nonisolated static let noneShownReasonText = "Filters hide every match."
    nonisolated static let allAppliedReasonText = "Every shown match is applied."

    /// The reason for what the walk leaves: a step to take only when one
    /// lands on a match still to apply.
    nonisolated static func reasonText(_ left: SearchState.WalkLeft) -> String {
        switch left {
        case .noneShown: noneShownReasonText
        case .allApplied: allAppliedReasonText
        case .oneToApply: dimmedReasonText
        }
    }

    /// Apply's hint: the reason, from xxxLarge with no current match, where
    /// no line is drawn; otherwise what Apply does.
    nonisolated static func applyHint(hasCurrent: Bool, left: SearchState.WalkLeft,
                                      size: DynamicTypeSize) -> String {
        if !hasCurrent, size >= .xxxLarge { return reasonText(left) }
        return "Marks the current match for redaction."
    }

    // MARK: - The current match, for VoiceOver

    /// The walk's current match: the search walk's current result; nil
    /// before the first step.
    private var currentWalkSummary: WalkSummary? {
        return searchState.currentResult.map {
            searchState.walkSummary(for: $0, pageCount: documentState.pageCount)
        }
    }

    /// The button's value — kind, page, text — or nothing with no current.
    private var walkAccessibilityValue: String {
        currentWalkSummary?.accessibilityValue ?? ""
    }

    // MARK: - The search origin's reads

    /// The applied read for the current match —
    /// `SearchState.currentMatchAppliedOrCovered`: every line of the match
    /// with a box applied or dedup-covered, the header Apply's graying
    /// predicate folded over the match's lines.
    private var applyCurrentResultApplied: Bool {
        searchState.currentMatchAppliedOrCovered
    }

    /// Live only with a current match on board that the apply path
    /// still has work for, while regions can mutate. The walk's "current"
    /// is `SearchState.currentResult` (nil until the first step), the lead
    /// line of its match; the apply (`.searchResult(id:)`) takes every line
    /// of that match, so "Applied" is read over every line too
    /// (`currentMatchAppliedOrCovered`). A match wrapped onto two lines
    /// whose first line an earlier box covers is not applied until the
    /// second is.
    private var applyCurrentResultDisabled: Bool {
        guard searchState.currentResult != nil else { return true }
        return searchState.currentMatchAppliedOrCovered
            || !documentState.canMutateRegions
    }

    /// One result, by id, through the one search-origin apply
    /// (`applySearchSelection`): the id is captured BEFORE the await
    /// (the walk or a re-flush can move `currentResult` while the apply
    /// waits its turn; the seam resolves the id against the live results
    /// and refuses a stale one with zero mutations). On success the
    /// survivors join the applied set and the dedup-covered ids the
    /// graying set, then what the apply says through `ApplyFeedback`
    /// (the receipt, or "Applied" once the result set's reminder was
    /// drawn). Focus does not move and the page does not navigate.
    private func applyCurrentResult() {
        guard let id = searchState.currentResult?.id else { return }
        applySearchSelection(origin: .searchResult(id: id), navigateToFirst: false)
    }
}
