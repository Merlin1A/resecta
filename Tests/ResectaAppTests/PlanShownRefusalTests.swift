import Testing
import Foundation
import PDFKit
import UIKit
@testable import ResectaApp
@testable import RedactionEngine

// A run starts only on the plan the preview last drew. Every way a run
// starts (Redact, Restart on the paused notice, Run Verification with the
// output missing or stale, the re-run after iOS reclaimed the output)
// passes the run funnel's comparison, and the run-entry capture compares
// again from its one region state. A refusal starts nothing and renders,
// writes and clears nothing: the preview is drawn again and its line is
// owed until the next start or an edit.

@Suite("A run starts only on the plan the preview drew", .serialized, .tags(.coordination))
@MainActor
struct PlanShownRefusalTests {

    /// The cases, by name; the table's length is asserted.
    static let cases = ["PS-1", "PS-2", "PS-3", "PS-4", "PS-5", "PS-6", "PS-7", "PS-8", "PS-9", "PS-10", "PS-11"]

    @Test("The table holds eleven cases")
    func elevenCases() {
        #expect(Self.cases.count == 11)
    }

    /// A loaded coordinator in the editing phase with one box on page 0,
    /// and the canvas that drew it, at the quality the run would use.
    struct Fixture {
        let coord: PipelineCoordinator
        let canvas: PDFViewCoordinator
    }

    private func drawn(_ suite: String) async throws -> Fixture {
        let name = "PlanShownRefusalTests.\(suite)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let coord = makeLoadedCoordinator(defaults: defaults)
        coord.settingsState.exportDPI = 300
        await coord.documentState.fillPageReads(for: [0])
        coord.redactionState.addRegion(.mock(rect: CGRect(x: 0.2, y: 0.4, width: 0.4, height: 0.05)),
                                       page: 0, undoManager: nil)
        let canvas = PDFViewCoordinator()
        canvas.documentState = coord.documentState
        canvas.redactionState = coord.redactionState
        canvas.settingsState = coord.settingsState
        canvas.qualityCap = coord.dpiCap
        canvas.noteDrawn(pageIndex: 0, regions: coord.redactionState.regions[0] ?? [])
        try #require(coord.redactionState.drawnPlans[0] != nil, "the page keeps the plan it was drawn from")
        return Fixture(coord: coord, canvas: canvas)
    }

    private func runSettings(_ f: Fixture) -> PipelineCoordinator.RunSettings {
        .snapshot(from: f.coord.settingsState)
    }

    /// A start through the funnel that must be refused: no run, the
    /// preview asked to draw again, the line owed, and nothing cleared
    /// (an earlier run's output, when there is one, stays registered).
    private func expectRefused(
        _ f: Fixture, earlierOutput: Bool = true, _ label: String,
        sourceLocation: SourceLocation = #_sourceLocation, start: () -> Void
    ) {
        let output = earlierOutput
            ? URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("plan-shown-\(UUID().uuidString).pdf")
            : nil
        f.coord.redactionState.outputURL = output
        let requests = f.coord.documentState.planRedrawRequest
        let regions = f.coord.redactionState.regions
        start()
        #expect(f.coord.documentState.activePipelineTask == nil, "\(label): no run started", sourceLocation: sourceLocation)
        #expect(f.coord.documentState.planRedrawRequest == requests + 1,
                "\(label): the preview is asked to draw again", sourceLocation: sourceLocation)
        #expect(f.coord.documentState.planRedrawOwed != nil, "\(label): the line is owed", sourceLocation: sourceLocation)
        #expect(f.coord.redactionState.outputURL == output, "\(label): nothing cleared", sourceLocation: sourceLocation)
        #expect(f.coord.redactionState.regions == regions, "\(label): the boxes as they were", sourceLocation: sourceLocation)
        #expect(f.coord.documentState.phaseKind == .editing, "\(label): back in editing", sourceLocation: sourceLocation)
        f.coord.redactionState.outputURL = nil
    }

    /// Starts through the funnel and expects a run, then stops it.
    private func expectStarts(_ f: Fixture, _ label: String, sourceLocation: SourceLocation = #_sourceLocation) async {
        f.coord.runFullPipeline(documentOverride: .secureRasterization)
        let task = f.coord.documentState.activePipelineTask
        #expect(task != nil, "\(label): the run started", sourceLocation: sourceLocation)
        #expect(f.coord.documentState.planRedrawOwed == nil, "\(label): a start ends the line", sourceLocation: sourceLocation)
        task?.cancel()
        await task?.value
    }

    /// The Run Verification card on a results screen with no output, and
    /// the purge re-run: both take the preamble out of `.verified`, then
    /// enter the funnel.
    private func startFromResults(_ f: Fixture) {
        f.coord.documentState.phase = .verified(report: .skipped(reason: .error))
        DocumentEditorView.prepareForPurgeRerun(documentState: f.coord.documentState,
                                                redactionState: f.coord.redactionState)
        f.coord.runFullPipeline(documentOverride: .secureRasterization)
    }

    @Test("PS-1: Redact on the plan as last drawn starts the run, and the run's plan is the drawn one")
    func ps1PlanAsDrawnStarts() async throws {
        let f = try await drawn("ps1")
        let settings = runSettings(f)
        #expect(f.coord.planShown(under: settings))
        let page = try #require(f.coord.documentState.sourceDocument?.page(at: 0))
        let runPlan = PlanShown.plan(pageIndex: 0, regions: f.coord.redactionState.regions[0] ?? [], page: page,
                                     read: f.coord.documentState.pageReads[0], settings: f.coord.planSettings(under: settings))
        #expect(runPlan.boxes == f.coord.redactionState.drawnPlans[0]?.boxes)
        #expect(!runPlan.boxes.isEmpty)
        await expectStarts(f, "PS-1")
    }

    @Test("PS-2: Redact after Widen Boxes changed since the preview drew: refused")
    func ps2RedactAfterTheSwitch() async throws {
        let f = try await drawn("ps2")
        f.coord.settingsState.boxesAcrossColumn.toggle()
        expectRefused(f, "PS-2") { f.coord.runFullPipeline(documentOverride: .secureRasterization) }
    }

    @Test("PS-3: Restart on the paused notice after a setting changed: refused, the switch and the quality each, and the pause stays")
    func ps3RestartAfterASetting() async throws {
        for change in ["switch", "quality"] {
            let f = try await drawn("ps3-\(change)")
            f.coord.documentState.wasPausedByBackground = true
            if change == "switch" { f.coord.settingsState.boxesAcrossColumn.toggle() } else { f.coord.settingsState.exportDPI = 150 }
            expectRefused(f, "PS-3 \(change)") { f.coord.runFullPipeline(documentOverride: .secureRasterization) }
            #expect(f.coord.documentState.wasPausedByBackground, "PS-3 \(change): a refused Restart leaves the pause up")
        }
    }

    @Test("PS-4: Run Verification with the output missing, after the fill changed: refused")
    func ps4RunVerificationAfterTheFill() async throws {
        let f = try await drawn("ps4")
        #expect(DocumentEditorView.runVerificationRoute(hasOutput: false, isVerificationStale: false,
                                                        hasUnappliedSelections: false) == .fullPipeline)
        f.coord.settingsState.fillColor = f.coord.settingsState.fillColor == .black ? .white : .black
        expectRefused(f, earlierOutput: false, "PS-4") { startFromResults(f) }
    }

    @Test("PS-5: the re-run after iOS reclaimed the output, after the quality changed: refused")
    func ps5ReRunAfterTheQuality() async throws {
        let f = try await drawn("ps5")
        f.coord.settingsState.exportDPI = 150
        expectRefused(f, earlierOutput: false, "PS-5") { startFromResults(f) }
    }

    @Test("PS-6: a box changed after the funnel read the plan: the capture's own read refuses")
    func ps6CaptureReadsAgain() async throws {
        let f = try await drawn("ps6")
        let settings = runSettings(f)
        #expect(f.coord.planShown(under: settings), "the funnel's read alone lets the run start")
        await #expect(throws: PlanNotShownAtEntry.self) {
            _ = try await PipelineRunner.captureRunEntry(
                coordinator: f.coord, effectiveMode: .secureRasterization, runSettings: settings
            ) {
                f.coord.redactionState.addRegion(.mock(rect: CGRect(x: 0.2, y: 0.7, width: 0.3, height: 0.05)),
                                                 page: 0, undoManager: nil)
                return .empty
            }
        }
    }

    @Test("PS-7: after the preview is drawn again, the same start runs")
    func ps7AfterTheRedrawItRuns() async throws {
        let f = try await drawn("ps7")
        f.coord.settingsState.exportDPI = 150
        expectRefused(f, "PS-7 first start") { f.coord.runFullPipeline(documentOverride: .secureRasterization) }
        f.canvas.drawThePlanAgain()
        #expect(f.coord.planShown(under: runSettings(f)))
        await expectStarts(f, "PS-7")
    }

    @Test("PS-8: pages not read and the plan not shown together: the pages' sheet first, then the plan")
    func ps8PagesNotReadFirst() {
        let pages: Set<RedactStop.Page> = [RedactStop.Page(page: 2, reason: .line(.recognitionOff))]
        #expect(DocumentState.refusal(unappliedSelections: false, unpaintable: nil, hasRegions: true, canStart: true,
                                      pagesToName: pages, planShown: false) == .pagesNotRead(pages))
        #expect(DocumentState.refusal(unappliedSelections: false, unpaintable: nil, hasRegions: true, canStart: true,
                                      pagesToName: [], planShown: false) == .planNotShown,
                "once the sheet is answered the plan is read again")
        #expect(DocumentState.refusal(unappliedSelections: false, unpaintable: nil, hasRegions: true, canStart: false,
                                      pagesToName: [], planShown: false) == .busy)
        let unpaintable = DocumentState.RedactRefusal.regionsCannotBePainted(count: 1, pages: [0], reason: .tooThinToPaint)
        #expect(DocumentState.refusal(unappliedSelections: false, unpaintable: unpaintable, hasRegions: true, canStart: true,
                                      pagesToName: [], planShown: false) == unpaintable,
                "boxes the run cannot paint are named before the plan")
    }

    @Test("PS-9: the line stays with no start and no edit; an edit or the next start ends it")
    func ps9LineStays() async throws {
        let f = try await drawn("ps9")
        f.coord.settingsState.boxesAcrossColumn.toggle()
        expectRefused(f, "PS-9") { f.coord.runFullPipeline(documentOverride: .secureRasterization) }
        func shows() -> Bool {
            f.coord.documentState.planRedrawLineShows(regionVersion: f.coord.redactionState.regionVersion,
                                                      settings: f.coord.planSettings(under: runSettings(f)))
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(shows(), "time alone does not end the line")
        f.coord.redactionState.addRegion(.mock(rect: CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.05)),
                                         page: 0, undoManager: nil)
        #expect(!shows(), "an edit of a box ends it")

        let g = try await drawn("ps9-start")
        g.coord.settingsState.exportDPI = 150
        expectRefused(g, "PS-9 second") { g.coord.runFullPipeline(documentOverride: .secureRasterization) }
        g.canvas.drawThePlanAgain()
        await expectStarts(g, "PS-9 the next start")
    }

    // MARK: - A page drawn before its read

    /// One box on page 0, drawn by the canvas before the page's read is
    /// held: the page keeps the plan made as placed, marked as made without
    /// the read.
    private func drawnBeforeTheRead(_ suite: String) throws -> Fixture {
        let name = "PlanShownRefusalTests.\(suite)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let coord = makeLoadedCoordinator(defaults: defaults)
        coord.settingsState.exportDPI = 300
        coord.redactionState.addRegion(.mock(rect: CGRect(x: 0.2, y: 0.4, width: 0.4, height: 0.05)),
                                       page: 0, undoManager: nil)
        let canvas = PDFViewCoordinator()
        canvas.documentState = coord.documentState
        canvas.redactionState = coord.redactionState
        canvas.settingsState = coord.settingsState
        canvas.qualityCap = coord.dpiCap
        canvas.noteDrawn(pageIndex: 0, regions: coord.redactionState.regions[0] ?? [])
        try #require(RunRecord.planReadsWords, "the plan reads the page's words")
        try #require(coord.redactionState.drawnPlans[0]?.madeWithoutRead == true,
                     "the page keeps the plan made without its read")
        return Fixture(coord: coord, canvas: canvas)
    }

    @Test("PS-10: a page drawn before its read: refused; with its read held and the page drawn again, the same start runs")
    func ps10DrawnBeforeTheRead() async throws {
        let f = try drawnBeforeTheRead("before-the-read")
        #expect(!f.coord.planShown(under: runSettings(f)), "the plan made without the read is not the run's plan")
        expectRefused(f, "PS-10 before the read") { f.coord.runFullPipeline(documentOverride: .secureRasterization) }
        await f.coord.documentState.fillPageReads(for: [0])
        try #require(f.coord.documentState.pageReads[0] != nil, "the page's read is held")
        f.canvas.drawThePlanAgain()
        #expect(f.coord.redactionState.drawnPlans[0]?.madeWithoutRead == false, "drawn again with the read")
        await expectStarts(f, "PS-10 after the read")
    }

    @Test("PS-11: a page whose read failed: the refusal yields and the run starts; a later read takes the page off")
    func ps11FailedReadYields() async throws {
        let f = try drawnBeforeTheRead("failed-read")
        // The read asked for came back without the page: drawn again, the
        // page keeps the plan made without its read at every draw.
        f.coord.documentState.notePageReads(asked: [0])
        #expect(f.coord.documentState.pageReadsFailed == [0], "the page's read failed")
        #expect(f.coord.planShown(under: runSettings(f)), "the plan-not-shown refusal yields on that page")
        #expect(f.coord.documentState.redactRefusal(with: f.coord.redactionState,
                                                    planShown: f.coord.planShown(under: runSettings(f))) == nil,
                "no refusal holds: the run may start")
        await expectStarts(f, "PS-11 the read failed")
        await f.coord.documentState.fillPageReads(for: [0])
        #expect(f.coord.documentState.pageReads[0] != nil && f.coord.documentState.pageReadsFailed.isEmpty,
                "a read that holds the page takes it off the failed list")
    }

    // MARK: - The rule for a page not drawn as it is

    /// A two-page document: page 0 drawn with no boxes, page 1 with a box
    /// and never drawn.
    private func neverDrawnPage(_ suite: String) async throws -> Fixture {
        let name = "PlanShownRefusalTests.\(suite)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let coord = makeLoadedCoordinator(document: makeMultiPagePDFDocument(pages: 2), defaults: defaults)
        coord.settingsState.exportDPI = 300
        await coord.documentState.fillPageReads(for: [0, 1])
        coord.redactionState.addRegion(.mock(rect: CGRect(x: 0.2, y: 0.4, width: 0.4, height: 0.05)),
                                       page: 1, undoManager: nil)
        let canvas = PDFViewCoordinator()
        canvas.documentState = coord.documentState
        canvas.redactionState = coord.redactionState
        canvas.settingsState = coord.settingsState
        canvas.qualityCap = coord.dpiCap
        canvas.noteDrawn(pageIndex: 0, regions: [])
        try #require(coord.redactionState.drawnPlans[1] == nil, "page 1 was never drawn")
        return Fixture(coord: coord, canvas: canvas)
    }

    @Test("A page with a box and never drawn is compared by the settings last drawn under: the same pass, a changed one refuses")
    func neverDrawnPageComparesTheSettings() async throws {
        let f = try await neverDrawnPage("never-drawn")
        #expect(f.coord.planShown(under: runSettings(f)), "settings as last drawn: the run may start")
        f.coord.settingsState.boxesAcrossColumn.toggle()
        #expect(!f.coord.planShown(under: runSettings(f)), "a setting changed since the last draw refuses")
        f.coord.settingsState.boxesAcrossColumn.toggle()
        f.coord.settingsState.fillColor = f.coord.settingsState.fillColor == .black ? .white : .black
        #expect(!f.coord.planShown(under: runSettings(f)), "the fill changed refuses")
    }

    @Test("A page drawn before a settings change is compared plan for plan and refuses; drawn again it passes")
    func stalePageAfterASettingsChange() async throws {
        let f = try await drawn("stale-page")
        let kept = try #require(f.coord.redactionState.drawnPlans[0])
        #expect(kept.pageVersion == f.coord.redactionState.pageVersion(0) && kept.fromStoredRegions == true,
                "the kept plan is of the stored regions as they are")
        f.coord.settingsState.exportDPI = 150
        #expect(!f.coord.planShown(under: runSettings(f)), "the plan kept under the old quality refuses")
        f.canvas.drawThePlanAgain()
        #expect(f.coord.redactionState.drawnPlans[0]?.exportDPI != kept.exportDPI, "the kept plan is made again")
        #expect(f.coord.planShown(under: runSettings(f)))
    }

    @Test("A page last drawn from a working copy is compared by the settings, not by its plan")
    func workingCopyPageComparesTheSettings() async throws {
        let f = try await drawn("working-copy")
        let stored = try #require(f.coord.redactionState.regions[0])
        let moved = stored.map { RedactionRegion(id: $0.id, normalizedRect: $0.normalizedRect.offsetBy(dx: 0.05, dy: 0), source: .manual) }
        f.canvas.noteDrawn(pageIndex: 0, regions: moved)
        #expect(f.coord.redactionState.drawnPlans[0]?.fromStoredRegions == false, "a plan of a working copy")
        #expect(f.coord.planShown(under: runSettings(f)), "settings as last drawn: the run may start")
        f.coord.settingsState.boxesAcrossColumn.toggle()
        #expect(!f.coord.planShown(under: runSettings(f)), "a setting changed since refuses")
    }

    @Test("After a refusal the redraw makes every current kept plan again, on screen or not, and the start passes")
    func redrawThenPass() async throws {
        let name = "PlanShownRefusalTests.redraw-then-pass"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let coord = makeLoadedCoordinator(document: makeMultiPagePDFDocument(pages: 2), defaults: defaults)
        coord.settingsState.exportDPI = 300
        await coord.documentState.fillPageReads(for: [0, 1])
        for page in [0, 1] {
            coord.redactionState.addRegion(.mock(rect: CGRect(x: 0.2, y: 0.4, width: 0.4, height: 0.05)),
                                           page: page, undoManager: nil)
        }
        let canvas = PDFViewCoordinator()
        canvas.documentState = coord.documentState
        canvas.redactionState = coord.redactionState
        canvas.settingsState = coord.settingsState
        canvas.qualityCap = coord.dpiCap
        for page in [0, 1] { canvas.noteDrawn(pageIndex: page, regions: coord.redactionState.regions[page] ?? []) }
        let f = Fixture(coord: coord, canvas: canvas)
        f.coord.settingsState.boxesAcrossColumn.toggle()
        expectRefused(f, "the first start") { f.coord.runFullPipeline(documentOverride: .secureRasterization) }
        // No overlay is on screen: only the kept plans are made again.
        f.canvas.drawThePlanAgain()
        for page in [0, 1] {
            #expect(f.coord.redactionState.drawnPlans[page]?.switchOn == f.coord.settingsState.boxesAcrossColumn,
                    "page \(page)'s kept plan is made again under the switch now")
        }
        await expectStarts(f, "the same start after the redraw")
    }

    @Test("A fill changed in Settings and handed on as the view does: the plan is drawn again in it and Redact starts")
    func aFillChangeHandedOnStarts() async throws {
        let f = try await drawn("fill-handed-on")
        f.canvas.fillColor = f.coord.settingsState.fillColor
        let fill: FillColor = f.coord.settingsState.fillColor == .black ? .white : .black
        f.coord.settingsState.fillColor = fill
        f.canvas.fillColor = f.coord.settingsState.fillColor
        #expect(f.coord.redactionState.drawnPlans[0]?.fillColor == fill, "the kept plan is made again in the new fill")
        await expectStarts(f, "Redact after the fill change")
    }

    @Test("The case is the preview drawn again: no notice, no sheet, no hint")
    func presentation() {
        let refusal = DocumentState.RedactRefusal.planNotShown
        #expect(refusal.presentation == .redraw)
        #expect(refusal.message == nil)
        #expect(refusal.hint.isEmpty)
    }

    @Test("A refusal from the capture ends the run without the failure path: nothing is cleared")
    func recoveryArm() {
        let settings = PipelineCoordinator.RunSettings(pipelineMode: .secureRasterization, autoVerify: true,
                                                       paranoidMode: false, fillColor: .black, exportDPI: 300)
        let full = PipelineRunKind.full(effectiveMode: .secureRasterization, runSettings: settings)
        let verifyOnly = PipelineRunKind.verifyOnly(outputURL: URL(fileURLWithPath: "/tmp/plan-shown.pdf"),
                                                    effectiveMode: .secureRasterization)
        guard case .planNotShown = PipelineCoordinator.recovery(for: full, after: .refused, phaseKind: .editing) else {
            Issue.record("from editing: the plan-not-shown arm"); return
        }
        guard case .none = PipelineCoordinator.recovery(for: full, after: .refused, phaseKind: .empty) else {
            Issue.record("a closed session: nothing"); return
        }
        guard case .returnToEditing(clearOutput: false) = PipelineCoordinator.recovery(
            for: full, after: .refused, phaseKind: .redacting) else {
            Issue.record("elsewhere: back to editing, the output kept"); return
        }
        guard case .none = PipelineCoordinator.recovery(for: verifyOnly, after: .refused, phaseKind: .verifying) else {
            Issue.record("verify-only: nothing"); return
        }
    }

    @Test("Source pin: the run starts under the settings its plan was compared with: nothing waits, hops or writes a setting between the two snapshots")
    func oneSettingsSnapshot() throws {
        let text = try BeforeYouRedactSheetTests.source("Sources/ResectaApp/State/PipelineCoordinator.swift")
        // Both steps are synchronous on the main actor: neither is async.
        let funnelSignature = "func runFullPipeline(documentOverride: PipelineMode?) {"
        let startSignature = "func startFullPipeline(documentOverride: PipelineMode?) {"
        let funnel = try BeforeYouRedactSheetTests.body(of: funnelSignature, in: text)
        let start = try BeforeYouRedactSheetTests.body(of: startSignature, in: text)
        let snapshot = "let runSettings = RunSettings.snapshot(from: settingsState)"
        let compared = try #require(funnel.range(of: snapshot), "the funnel compares the plan under its own snapshot")
        #expect(funnel.contains("planShown: planShown(under: runSettings)"))
        let call = try #require(funnel.range(of: "startFullPipeline(documentOverride: documentOverride)"))
        #expect(compared.upperBound < call.lowerBound)
        let taken = try #require(start.range(of: snapshot), "the start takes the run's snapshot")
        #expect(start[taken.upperBound...].contains("launch(.full(effectiveMode: effectiveMode, runSettings: runSettings))"))
        // Between the funnel's snapshot and the start's, the two are equal
        // only while nothing waits, hops off the main actor or writes a
        // setting.
        let between = String(funnel[compared.upperBound..<call.lowerBound]) + String(start[..<taken.lowerBound])
        for hop in ["await", "Task", "DispatchQueue", "MainActor.run", "async", "Timer", "perform("] {
            #expect(!between.contains(hop), "nothing waits or hops between the two snapshots: \(hop)")
        }
        let write = try Regex(#"settingsState\.[A-Za-z]+(\s*=[^=]|\.toggle\(\))"#)
        #expect(between.firstMatch(of: write) == nil, "no setting is written between the two snapshots")
    }

    @Test("Source pin: the four ways a run starts each enter the run funnel")
    func fourCallersEnterTheFunnel() throws {
        let callers = [
            "Sources/ResectaApp/Views/DocumentEditorToolbar.swift",
            "Sources/ResectaApp/Views/DocumentEditorView+ResumeBanner.swift",
            "Sources/ResectaApp/Views/DocumentEditorView.swift",
            "Sources/ResectaApp/Views/DocumentEditorView+ScenePhase.swift",
        ]
        for path in callers {
            let source = try loadRepoFile(path)
            #expect(source.components(separatedBy: "coordinator.runFullPipeline(").count == 2,
                    "\(path) starts its run through the funnel, once")
        }
    }
}

private func loadRepoFile(
    _ relativePath: String, from file: StaticString = #filePath
) throws -> String {
    let repoRoot = URL(fileURLWithPath: "\(file)")
        .deletingLastPathComponent()   // Tests/ResectaAppTests
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // <repo root>
    return try String(contentsOf: repoRoot.appendingPathComponent(relativePath), encoding: .utf8)
}
