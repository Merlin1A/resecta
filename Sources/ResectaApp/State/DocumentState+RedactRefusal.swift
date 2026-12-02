import Foundation
import RedactionEngine

// Why Redact may not start now: the refusal's cases and the one ordered
// list that decides between them. Moved here whole from DocumentState.swift
// so the refusal can gain cases without that file passing its line limit.

extension DocumentState {

    /// Why Redact may not start now. The button, ⇧⌘R and the run funnel
    /// (`PipelineCoordinator.runFullPipeline`) read this one rule.
    enum RedactRefusal: Equatable {
        case selectedMatches  // unapplied search selections; a run would drop them
        // Boxes the run's admission refuses, all for one reason, with the
        // pages (from 0, ascending) that hold them: a run would paint none of
        // them. Too thin to paint is named before off the page.
        case regionsCannotBePainted(count: Int, pages: [Int], reason: RegionAdmission.Refusal)
        case noRegions        // no region survives the minimum-dimension filter
        case busy             // another phase, a run in flight, a pending review or a touch held on the canvas; no hint
        /// A search that counts left a page not read, and it is not yet
        /// answered: the stop at Redact, a sheet that needs an answer. It
        /// carries the pages it names, so Redact Anyway answers exactly the
        /// pages the sheet showed.
        case pagesNotRead(Set<RedactStop.Page>)
        /// The plan a run would paint is not the one the preview last drew:
        /// a box or a setting changed since. No run starts, and the preview
        /// is drawn again; the user starts the run again having seen it.
        case planNotShown

        /// How a refusal is shown: a notice that leaves, a sheet that needs
        /// an answer, or the preview drawn again with its line.
        enum Presentation: Equatable {
            case notice
            case sheet
            case redraw
        }

        var presentation: Presentation {
            switch self {
            case .pagesNotRead: return .sheet
            case .planNotShown: return .redraw
            case .selectedMatches, .regionsCannotBePainted, .noRegions, .busy: return .notice
            }
        }

        /// The hint the button speaks and the funnel shows.
        var hint: String {
            switch self {
            case .selectedMatches: return "Apply or clear the selected matches first"
            // One page is named; two or more are counted, so every form stays
            // short whatever the pages and the boxes (pages run 1 to 500).
            case .regionsCannotBePainted(let count, let pages, .tooThinToPaint):
                if pages.count > 1 { return "Boxes on \(pages.count) pages are too small to redact. Make each larger or delete it." }
                let page = (pages.first ?? 0) + 1
                if count == 1 { return "A box on page \(page) is too small to redact. Make it larger or delete it." }
                return "Boxes on page \(page) are too small to redact. Make each larger or delete it."
            case .regionsCannotBePainted(let count, let pages, .offThePage):
                // Such a box may be neither seen nor tapped: the remedy is the
                // page's Select All, which picks every box stored on it. On
                // several pages the steps name the lowest alone; once it is
                // cleared, Redact refuses again and names the next.
                if pages.count > 1 {
                    return "Boxes off \(pages.count) pages. Start on page \((pages.min() ?? 0) + 1): Select All on Page, delete, re-add."
                }
                let page = (pages.first ?? 0) + 1
                if count == 1 { return "A box lies off page \(page). Select All on Page there, delete, re-add boxes." }
                return "Boxes lie off page \(page). Select All on Page there, delete, re-add boxes."
            case .noRegions: return "Draw boxes or apply Scan or Search results first"
            case .busy, .pagesNotRead, .planNotShown: return ""
            }
        }
    }

    /// Whether the stop at Redact is returned. On: the editor's sheet slot
    /// shows the stop's sheet for the case, with a row for every reason, and
    /// keeps the session it parks in a slot of its own.
    static let pagesNotReadReturned = true

    /// The one order of the refusals: the selected matches, boxes the run
    /// cannot paint, the missing regions, a run that cannot start, then the
    /// cases that need an answer, pages not read first (its answer can add
    /// boxes, and so change the plan), then the plan not shown.
    static func refusal(
        unappliedSelections: Bool, unpaintable: RedactRefusal?, hasRegions: Bool, canStart: Bool,
        pagesToName: Set<RedactStop.Page>, planShown: Bool = true
    ) -> RedactRefusal? {
        if unappliedSelections { return .selectedMatches }
        if let unpaintable { return unpaintable }
        if !hasRegions { return .noRegions }
        if !canStart { return .busy }
        if !pagesToName.isEmpty { return .pagesNotRead(pagesToName) }
        if !planShown { return .planNotShown }
        return nil
    }

    /// The boxes the run's admission would refuse, and the pages holding
    /// them, for one reason: too thin to paint when any is, else off the
    /// page; nil when admission refuses none. Admission is the run's own
    /// (`RedactionRegion.admission`), read on the regions as they stand.
    static func regionsCannotBePainted(_ redactionState: RedactionState) -> RedactRefusal? {
        for reason in [RegionAdmission.Refusal.tooThinToPaint, .offThePage] {
            var count = 0
            var pages: [Int] = []
            for (page, regions) in redactionState.regions {
                let refused = regions.filter { RedactionRegion.admission(normalizedRect: $0.normalizedRect) == reason }
                if !refused.isEmpty { count += refused.count; pages.append(page) }
            }
            if count > 0 { return .regionsCannotBePainted(count: count, pages: pages.sorted(), reason: reason) }
        }
        return nil
    }

    /// True while the live search session holds selections not yet applied
    /// (a selected row no live region covers, or an auto-selected set never
    /// reviewed) — the sheet's own dismiss rule. Redact refuses on it; Home
    /// asks before closing on it.
    static func hasUnappliedSelections(_ redactionState: RedactionState) -> Bool {
        redactionState.activeSearch?.hasUnappliedSelections(
            liveApplied: redactionState.liveAppliedSearchResultIDs) ?? false
    }

    /// The refusal that holds now, or nil when Redact may start, in the one
    /// order above. A finger held on the canvas refuses as busy: the run
    /// would burn the stored place of a box the screen shows elsewhere.
    /// `planShown` is the run funnel's comparison of the plan with the one
    /// the preview last drew (`PipelineCoordinator.planShown(under:)`); the
    /// button does not make plans to draw itself, so it passes nothing.
    func redactRefusal(with redactionState: RedactionState, planShown: Bool = true) -> RedactRefusal? {
        Self.refusal(
            unappliedSelections: Self.hasUnappliedSelections(redactionState),
            unpaintable: Self.regionsCannotBePainted(redactionState),
            hasRegions: redactionState.hasEffectiveRegions,
            canStart: canStartPipeline && !redactionState.canvasHoldsATouch,
            pagesToName: Self.pagesNotReadReturned
                ? RedactStop.namedPages(runs: redactionState.closedSearchRuns, answered: redactionState.redactStopAnswered)
                : [],
            planShown: planShown)
    }
}
