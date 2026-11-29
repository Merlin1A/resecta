import Foundation
import PDFKit
import RedactionEngine

/// What a run is compared with before it starts: the plan the preview last
/// drew. One maker makes a page's plan for the canvas (`PDFViewCoordinator
/// .noteDrawn`) and for the comparison, so the two can only differ where
/// the boxes or the settings do.
enum PlanShown {

    /// The settings a plan is drawn and run under: the switch, the chosen
    /// quality, the fill colour and the run's quality cap.
    struct Settings: Equatable {
        let switchOn: Bool
        let chosenDPI: Int
        let fillColor: FillColor
        let qualityCap: Int
    }

    /// The region version and the settings a page was drawn under. Kept
    /// for the preview's last draw (`RedactionState.lastDrawn`), and for a
    /// refused run's redraw, whose line shows while both are still the
    /// same: a box or a setting changed ends it.
    struct Inputs: Equatable {
        let regionVersion: Int
        let settings: Settings
    }

    /// The quality a page's plan is made at: the quality a run started now
    /// rasterises it at (`runQuality` under the cap). Where the run refuses
    /// the page for its size, no run fills it, and the chosen quality under
    /// the cap. The canvas's kept plans and the run's comparison read it.
    static func quality(chosenDPI: Int, qualityCap: Int, of page: PDFPage) -> Int {
        runQuality(chosenDPI: chosenDPI, dpiCap: qualityCap, cropBox: page.bounds(for: .cropBox).size,
                   rotation: page.rotation) ?? min(chosenDPI, qualityCap)
    }

    static func quality(of page: PDFPage, settings: Settings) -> Int {
        quality(chosenDPI: settings.chosenDPI, qualityCap: settings.qualityCap, of: page)
    }

    /// The plan of `pageIndex` from `regions`, at `quality(of:settings:)`.
    static func plan(
        pageIndex: Int, regions: [RedactionRegion], page: PDFPage, read: RunRecord.PageRead?, settings: Settings
    ) -> DrawnPlan {
        let cropBox = page.bounds(for: .cropBox).size
        let quality = Self.quality(of: page, settings: settings)
        return DrawnPlan(pageIndex: pageIndex, regions: regions, cropBox: cropBox, rotation: page.rotation,
                         switchOn: settings.switchOn, exportDPI: quality, fillColor: settings.fillColor, read: read)
    }

    /// Whether a run under `settings` paints the plan the preview last drew.
    /// A page whose kept plan is of its stored regions as they are is
    /// compared plan for plan: the boxes, the page's two sides S, the
    /// switch, the quality and the fill. A page with boxes and no such plan
    /// (never drawn, or changed since) is compared by the regions' version
    /// and the settings the preview last drew under. With nothing drawn yet
    /// there is no plan to differ from.
    /// A kept plan made before the page's read (`madeWithoutRead`) is not
    /// the plan a run paints: the run is refused, and the page drawn again
    /// asks for its read. A page whose read failed (`readsFailed`) is drawn
    /// that way at every draw, so there the refusal yields: the run paints
    /// the page with no words, and the stop at Redact for pages not read
    /// still comes first (`DocumentState.refusal`).
    static func shown(
        redactionState state: RedactionState, document: PDFDocument?,
        reads: [Int: RunRecord.PageRead], readsFailed: Set<Int> = [], settings: Settings
    ) -> Bool {
        guard let document else { return true }
        for (pageIndex, regions) in state.regions where !regions.isEmpty {
            let version = state.pageVersion(pageIndex)
            if let kept = state.drawnPlans[pageIndex], kept.pageVersion == version, kept.fromStoredRegions == true {
                if kept.madeWithoutRead {
                    if reads[pageIndex] == nil, readsFailed.contains(pageIndex) { continue }
                    return false
                }
                guard let page = document.page(at: pageIndex) else { continue }
                let plan = Self.plan(pageIndex: pageIndex, regions: regions, page: page, read: reads[pageIndex],
                                     settings: settings)
                    .stamped(pageVersion: version, fromStoredRegions: true)
                if plan != kept { return false }
            } else if let drawn = state.lastDrawn,
                      drawn != Inputs(regionVersion: state.regionVersion, settings: settings) {
                return false
            }
        }
        return true
    }
}

/// The run-entry capture's refusal of a plan the preview had not drawn.
struct PlanNotShownAtEntry: Error {}

extension PipelineCoordinator {

    /// The settings a run under `runSettings` would paint with.
    func planSettings(under runSettings: RunSettings) -> PlanShown.Settings {
        PlanShown.Settings(switchOn: runSettings.boxesAcrossColumn, chosenDPI: runSettings.exportDPI,
                           fillColor: runSettings.fillColor, qualityCap: dpiCap)
    }

    /// The one comparison both reads make: the run funnel's, and the
    /// run-entry capture's from its one region state.
    func planShown(under runSettings: RunSettings) -> Bool {
        PlanShown.shown(redactionState: redactionState, document: documentState.sourceDocument,
                        reads: documentState.pageReads, readsFailed: documentState.pageReadsFailed,
                        settings: planSettings(under: runSettings))
    }

    /// The refusal published: no run, nothing rendered, written or
    /// cleared; the preview is drawn again and its line is owed until the
    /// next start or an edit.
    func publishPlanNotShown(under runSettings: RunSettings) {
        documentState.planRedrawOwed = PlanShown.Inputs(
            regionVersion: redactionState.regionVersion, settings: planSettings(under: runSettings))
        documentState.planRedrawRequest += 1
    }
}

extension DocumentState {

    /// Whether the refusal's line shows: it is owed, and no box and no
    /// setting changed since the preview was drawn again.
    func planRedrawLineShows(regionVersion: Int, settings: PlanShown.Settings) -> Bool {
        planRedrawOwed == PlanShown.Inputs(regionVersion: regionVersion, settings: settings)
    }

    /// The one clear of the owed line: at the start of every run, the
    /// verify-only re-run included, and at the line's close.
    static func clearPlanRedraw(_ state: DocumentState) {
        state.planRedrawOwed = nil
    }
}
