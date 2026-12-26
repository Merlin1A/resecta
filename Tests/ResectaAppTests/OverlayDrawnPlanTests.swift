import PDFKit
import Testing
import UIKit
@testable import ResectaApp
@testable import RedactionEngine

// In the app: drawing a page's regions keeps the plan the page is drawn
// from, made by the one maker the run's entry uses, from the same regions and
// the source document's crop box and rotation, with the settings it was drawn
// under. What the overlay paints is unchanged.

@MainActor
@Suite("The overlay keeps the plan a page is drawn from")
struct OverlayDrawnPlanTests {

    /// A one-page document of A4's sides, turned a quarter.
    static func document() throws -> PDFDocument {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595.2756, height: 841.8898))
            .pdfData { $0.beginPage() }
        let pdf = try #require(PDFDocument(data: data))
        try #require(pdf.page(at: 0)).rotation = 90
        return pdf
    }

    @Test("Drawing a page keeps its plan as the run's entry makes it, with the quality and the fill")
    func drawingKeepsThePlan() async throws {
        let pdf = try Self.document()
        let regions = [RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.04), source: .manual),
                       RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.5, y: 0.6, width: 0.2, height: 0.03), source: .manual)]
        let documentState = DocumentState()
        documentState.sourceDocument = pdf
        await documentState.fillPageReads(for: [0])
        let read = try #require(documentState.pageReads[0], "the page's read is held")
        let state = RedactionState()
        // The page's stored regions, as the editor holds them: two changes to
        // page 0, so the page is at version 2.
        for region in regions { state.addRegion(region, page: 0, undoManager: nil) }
        let defaults = try #require(UserDefaults(suiteName: "OverlayDrawnPlanTests.drawingKeepsThePlan"))
        defaults.removePersistentDomain(forName: "OverlayDrawnPlanTests.drawingKeepsThePlan")
        let settings = SettingsState(defaults: defaults)
        settings.exportDPI = 150
        settings.fillColor = .white
        let coordinator = PDFViewCoordinator()
        coordinator.documentState = documentState
        coordinator.redactionState = state
        coordinator.settingsState = settings
        let overlay = RedactionOverlayView(frame: CGRect(x: 0, y: 0, width: 300, height: 420))
        overlay.coordinator = coordinator
        overlay.pageIndex = 0
        overlay.geometry = RunRecord.PageGeometry(page: try #require(pdf.page(at: 0)), box: .cropBox)
        overlay.configure(with: regions, selectedIDs: [])
        #expect(state.drawnPlans[0] == nil)

        _ = overlay.boxLayerPass(toDevice: .identity)

        let kept = try #require(state.drawnPlans[0])
        let page = try #require(pdf.page(at: 0))
        // The engine's DrawnPlanTests pin this maker's plan to the run entry's.
        // Kept at the page's version (2: its two stored regions) and drawn
        // from the stored regions.
        let expected = DrawnPlan(pageIndex: 0, regions: regions, cropBox: page.bounds(for: .cropBox).size,
                                 rotation: page.rotation, switchOn: false, exportDPI: 150, fillColor: .white, read: read)
            .stamped(pageVersion: 2, fromStoredRegions: true)
        #expect(page.rotation == 90)
        #expect(kept == expected)
        // The same plan unturned, with the same read: the page's turn is read.
        #expect(kept != DrawnPlan(pageIndex: 0, regions: regions, cropBox: page.bounds(for: .cropBox).size,
                                  rotation: 0, switchOn: false, exportDPI: 150, fillColor: .white, read: read)
            .stamped(pageVersion: 2, fromStoredRegions: true))
        #expect(kept.boxes.map(\.regionIDs) == regions.map { [$0.id] })
        #expect(kept.exportDPI == 150 && kept.fillColor == .white && kept.switchOn == false)

        // A changed setting is kept at the next drawing.
        settings.fillColor = .black
        _ = overlay.boxLayerPass(toDevice: .identity)
        #expect(state.drawnPlans[0]?.fillColor == .black)
    }

    /// A coordinator on `pdf` and `state`, at the chosen quality 300, whose
    /// document holds each page's read, as the run's entry does: for a page
    /// whose read it does not hold yet, the editor keeps only the plan made
    /// without it (`aPageDrawnBeforeItsRead`).
    static func coordinator(_ pdf: PDFDocument, _ state: RedactionState, suite: String) async throws -> PDFViewCoordinator {
        let documentState = DocumentState()
        documentState.sourceDocument = pdf
        await documentState.fillPageReads(for: Set(0..<pdf.pageCount))
        try #require(documentState.pageReads.count == pdf.pageCount, "every page's read is held")
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let settings = SettingsState(defaults: defaults)
        settings.exportDPI = 300
        let coordinator = PDFViewCoordinator()
        coordinator.documentState = documentState
        coordinator.redactionState = state
        coordinator.settingsState = settings
        return coordinator
    }

    @Test("A page drawn before its read is held keeps the plan made as placed, marked, and the quality it was shown at; when the read is held the page redraws and keeps the plan made with it")
    func aPageDrawnBeforeItsRead() async throws {
        let pdf = try Self.document()
        let documentState = DocumentState()
        documentState.sourceDocument = pdf
        let suite = "OverlayDrawnPlanTests.aPageDrawnBeforeItsRead"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let settings = SettingsState(defaults: defaults)
        settings.exportDPI = 300
        let state = RedactionState()
        let region = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.5, y: 0.6, width: 0.2, height: 0.03), source: .manual)
        state.addRegion(region, page: 0, undoManager: nil)
        let coordinator = PDFViewCoordinator()
        coordinator.documentState = documentState
        coordinator.redactionState = state
        coordinator.settingsState = settings
        let view = PDFView(frame: CGRect(x: 0, y: 0, width: 300, height: 420))
        view.document = pdf
        let page = try #require(pdf.page(at: 0))
        let overlay = try #require(coordinator.pdfView(view, overlayViewFor: page) as? RedactionOverlayView)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 420))
        overlay.frame = window.bounds
        window.addSubview(overlay)
        window.isHidden = false
        overlay.configure(with: [region], selectedIDs: [])
        try #require(documentState.pageReads[0] == nil, "precondition: the page's read is not held")

        // The pass before the read keeps the plan made as placed, marked.
        overlay.setNeedsDisplay()
        overlay.boxLayers.applyPendingPass()
        let cropBox = page.bounds(for: .cropBox).size
        let before = try #require(state.drawnPlans[0], "a page drawn before its read keeps a plan")
        #expect(before.madeWithoutRead)
        #expect(before == DrawnPlan.beforeRead(pageIndex: 0, regions: [region], cropBox: cropBox,
                                               rotation: page.rotation, switchOn: false, exportDPI: 300,
                                               fillColor: settings.fillColor)
            .stamped(pageVersion: 1, fromStoredRegions: true))
        #expect(state.shownDPIs[0] == 300, "a page drawn while its read is asked for notes the quality it was shown at")
        let passes = overlay.boxLayers.boxPassCount

        // The pass asked for the read; once it is held the page redraws.
        for _ in 0..<400 where documentState.pageReads[0] == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        let read = try #require(documentState.pageReads[0], "the pass asked for the page's read, and it is held")
        overlay.boxLayers.applyPendingPass()
        #expect(overlay.boxLayers.boxPassCount > passes, "the read's arrival redraws the page")
        let kept = try #require(state.drawnPlans[0])
        #expect(!kept.madeWithoutRead, "the plan is made again with the read")
        #expect(kept == DrawnPlan(pageIndex: 0, regions: [region], cropBox: cropBox, rotation: page.rotation,
                                  switchOn: false, exportDPI: 300, fillColor: settings.fillColor, read: read)
            .stamped(pageVersion: 1, fromStoredRegions: true))
        withExtendedLifetime((coordinator, window)) {}
    }

    @Test("Under the cap of 150 a drawn page keeps its plan at 150, the quality the run uses")
    func keptPlanReadsTheCap() async throws {
        let pdf = try Self.document()
        let state = RedactionState()
        let coordinator = try await Self.coordinator(pdf, state, suite: "OverlayDrawnPlanTests.keptPlanReadsTheCap")
        #expect(coordinator.qualityCap == 300)
        let regions = [RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.04), source: .manual)]
        coordinator.noteDrawn(pageIndex: 0, regions: regions)
        #expect(state.drawnPlans[0]?.exportDPI == 300)
        coordinator.qualityCap = 150
        coordinator.noteDrawn(pageIndex: 0, regions: regions)
        let page = try #require(pdf.page(at: 0))
        let kept = try #require(state.drawnPlans[0])
        #expect(kept.exportDPI == 150)
        #expect(kept.exportDPI == runQuality(chosenDPI: 300, dpiCap: 150))
        #expect(kept.filledPixels == DrawnPlan(pageIndex: 0, regions: regions, cropBox: page.bounds(for: .cropBox).size,
                                               rotation: page.rotation, switchOn: false, exportDPI: 150,
                                               fillColor: kept.fillColor).filledPixels)
    }

    @Test("A cap that changes while a page is on screen keeps that page's plan at the new quality")
    func aCapChangeRedrawsThePagesOnScreen() async throws {
        let pdf = try Self.document()
        let state = RedactionState()
        let region = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.5, y: 0.6, width: 0.2, height: 0.03), source: .manual)
        state.regions[0] = [region]
        let coordinator = try await Self.coordinator(pdf, state, suite: "OverlayDrawnPlanTests.aCapChangeRedraws")
        let view = PDFView(frame: CGRect(x: 0, y: 0, width: 300, height: 420))
        view.document = pdf
        let page = try #require(pdf.page(at: 0))
        let overlay = try #require(coordinator.pdfView(view, overlayViewFor: page))
        #expect(overlay is RedactionOverlayView)
        coordinator.noteDrawn(pageIndex: 0, regions: [region])
        #expect(state.drawnPlans[0]?.exportDPI == 300)
        coordinator.qualityCap = 150
        #expect(state.drawnPlans[0]?.exportDPI == 150, "the page on screen keeps its plan at the cap")
        coordinator.pdfView(view, willEndDisplayingOverlayView: overlay, for: page)
        coordinator.qualityCap = 300
        #expect(state.drawnPlans[0]?.exportDPI == 300, "a page off screen is kept at the new quality too")
        #expect(state.drawnPlans[0]?.pageVersion == state.pageVersion(0))
    }

    @Test("A page's version moves with its own stored regions only, Undo included")
    func pageVersionsMoveByPage() {
        let state = RedactionState()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let a = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.03), source: .manual)
        let b = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.4, y: 0.5, width: 0.2, height: 0.03), source: .manual)
        #expect(state.pageVersion(0) == 0 && state.pageVersion(4) == 0)
        state.addRegion(a, page: 0, undoManager: nil)
        #expect(state.pageVersion(0) == 1 && state.pageVersion(4) == 0)
        undo.beginUndoGrouping()
        state.addRegion(b, page: 4, undoManager: undo)
        undo.endUndoGrouping()
        #expect(state.pageVersion(0) == 1 && state.pageVersion(4) == 1, "a change on page 5 leaves page 1's version")
        undo.undo()
        #expect(state.regions[4] ?? [] == [])
        #expect(state.pageVersion(4) == 2, "an Undo is a change of the page")
        #expect(state.pageVersion(0) == 1)
        undo.redo()
        #expect(state.pageVersion(4) == 3)
    }

    @Test("A kept plan carries the page's version and whether it was drawn from the stored regions")
    func keptPlanIsStamped() async throws {
        let pdf = try Self.document()
        let state = RedactionState()
        let region = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.5, y: 0.6, width: 0.2, height: 0.03), source: .manual)
        state.addRegion(region, page: 0, undoManager: nil)
        let coordinator = try await Self.coordinator(pdf, state, suite: "OverlayDrawnPlanTests.keptPlanIsStamped")
        coordinator.noteDrawn(pageIndex: 0, regions: [region])
        #expect(state.drawnPlans[0]?.pageVersion == 1)
        #expect(state.drawnPlans[0]?.fromStoredRegions == true)
        // A drag draws a working copy.
        var moved = region
        moved.normalizedRect = region.normalizedRect.offsetBy(dx: 0.05, dy: 0)
        coordinator.noteDrawn(pageIndex: 0, regions: [moved])
        #expect(state.drawnPlans[0]?.pageVersion == 1)
        #expect(state.drawnPlans[0]?.fromStoredRegions == false)
        // A change off screen leaves the kept plan at the version it was made at.
        state.removeRegion(region.id, page: 0, undoManager: nil)
        #expect(state.pageVersion(0) == 2)
        #expect(state.drawnPlans[0]?.pageVersion == 1)
    }

    @Test("A cap change during a drag, then the lift: the kept plan is at the new quality")
    func aCapChangeMidDragThenLift() async throws {
        let pdf = try Self.document()
        let state = RedactionState()
        let region = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.5, y: 0.6, width: 0.2, height: 0.03), source: .manual)
        state.addRegion(region, page: 0, undoManager: nil)
        let coordinator = try await Self.coordinator(pdf, state, suite: "OverlayDrawnPlanTests.aCapChangeMidDragThenLift")
        let view = PDFView(frame: CGRect(x: 0, y: 0, width: 300, height: 420))
        view.document = pdf
        let page = try #require(pdf.page(at: 0))
        let overlay = try #require(coordinator.pdfView(view, overlayViewFor: page) as? RedactionOverlayView)
        overlay.frame = CGRect(x: 0, y: 0, width: 300, height: 420)
        func draw() {
            _ = overlay.boxLayerPass(toDevice: .identity)
        }
        // A finger takes the box by its middle, drags it and stays down: the
        // drag draws a working copy.
        coordinator.selectRegion(region.id)
        let box = overlay.pdfNormalizedToOverlay(region.normalizedRect)
        let touch = StubTouch(location: CGPoint(x: box.midX, y: box.midY), view: overlay)
        overlay.touchesBegan([touch], with: nil)
        touch.move(to: CGPoint(x: box.midX - 40, y: box.midY + 40))
        overlay.touchesMoved([touch], with: nil)
        let held = overlay.regions
        #expect(held.map(\.normalizedRect) != [region.normalizedRect], "the drag moved the box")
        draw()
        #expect(state.drawnPlans[0]?.fromStoredRegions == false && state.drawnPlans[0]?.exportDPI == 300)
        // The cap falls mid-drag; the page on screen redraws its working copy.
        coordinator.qualityCap = 150
        #expect(overlay.regions == held, "the box stays under the finger")
        draw()
        #expect(state.drawnPlans[0]?.fromStoredRegions == false && state.drawnPlans[0]?.exportDPI == 150)
        // The lift stores the move; the page draws the stored regions.
        overlay.touchesEnded([touch], with: nil)
        #expect(state.regions[0]?.map(\.normalizedRect) == held.map(\.normalizedRect), "stored where the finger left it")
        draw()
        let kept = try #require(state.drawnPlans[0])
        #expect(kept.exportDPI == 150, "no plan from before the cap change survives the lift")
        #expect(kept.fromStoredRegions == true)
        #expect(kept.pageVersion == state.pageVersion(0))
    }

    @Test("A cap drop makes an off-screen page's plan again at 150 but keeps the 300 it was shown at; a 150 run joins it")
    func aCapDropKeepsTheShownQuality() async throws {
        let pdf = try Self.document()
        let state = RedactionState()
        let region = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.5, y: 0.6, width: 0.2, height: 0.03), source: .manual)
        state.addRegion(region, page: 0, undoManager: nil)
        let coordinator = try await Self.coordinator(pdf, state, suite: "OverlayDrawnPlanTests.aCapDropKeepsTheShownQuality")
        // Drawn at 300, then off screen: no overlay is active.
        coordinator.noteDrawn(pageIndex: 0, regions: [region])
        #expect(state.drawnPlans[0]?.exportDPI == 300)
        #expect(state.shownDPIs[0] == 300, "drawing a page records the quality it was shown at")
        coordinator.qualityCap = 150
        #expect(state.drawnPlans[0]?.exportDPI == 150, "the cap re-keys the off-screen page's plan")
        #expect(state.shownDPIs[0] == 300, "but the page was last shown at 300, and no draw has moved that")
        // A run at 150 records the 300 the page showed, so its paint is joined with it.
        let record = RunInputs.confirmedRecord(
            pageCount: pdf.pageCount, geometry: RunInputs.pageGeometry(of: pdf), shownDPIs: state.shownDPIs,
            regions: state.regions, reads: [:],
            settings: .init(pipelineMode: .secureRasterization, autoVerify: false, paranoidMode: false,
                            fillColor: .black, exportDPI: 150))
        #expect(record.pages.first { $0.pageIndex == 0 }?.shownDPI == 300)
        // Drawn again under the cap, it is shown at 150.
        coordinator.noteDrawn(pageIndex: 0, regions: [region])
        #expect(state.shownDPIs[0] == 150)
    }

    @Test("A cap change keeps no plan of regions a page was not drawn with")
    func aCapChangeKeepsOnlyWhatWasDrawn() async throws {
        let pdf = try Self.document()
        let state = RedactionState()
        let region = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.5, y: 0.6, width: 0.2, height: 0.03), source: .manual)
        state.addRegion(region, page: 0, undoManager: nil)
        let coordinator = try await Self.coordinator(pdf, state, suite: "OverlayDrawnPlanTests.aCapChangeKeepsOnlyWhatWasDrawn")
        coordinator.noteDrawn(pageIndex: 0, regions: [region])
        let other = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.03), source: .manual)
        state.addRegion(other, page: 0, undoManager: nil)
        coordinator.qualityCap = 150
        let kept = try #require(state.drawnPlans[0])
        #expect(kept.exportDPI == 300, "a plan of an older version is left as it was")
        #expect(kept.pageVersion == 1)
        #expect(kept.boxes.count == 1)
    }

    @Test("A change of the switch while a page's read is asked for keeps the plan made as placed again under the new switch, still marked; when the read is held the plan is made with it under the switch now")
    func aSwitchChangeBeforeTheRead() async throws {
        let pdf = try Self.document()
        let documentState = DocumentState()
        documentState.sourceDocument = pdf
        let suite = "OverlayDrawnPlanTests.aSwitchChangeBeforeTheRead"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let settings = SettingsState(defaults: defaults)
        settings.exportDPI = 300
        let state = RedactionState()
        let region = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.5, y: 0.6, width: 0.2, height: 0.03), source: .manual)
        state.addRegion(region, page: 0, undoManager: nil)
        let coordinator = PDFViewCoordinator()
        coordinator.documentState = documentState
        coordinator.redactionState = state
        coordinator.settingsState = settings
        let view = PDFView(frame: CGRect(x: 0, y: 0, width: 300, height: 420))
        view.document = pdf
        let page = try #require(pdf.page(at: 0))
        let overlay = try #require(coordinator.pdfView(view, overlayViewFor: page) as? RedactionOverlayView)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 420))
        overlay.frame = window.bounds
        window.addSubview(overlay)
        window.isHidden = false
        overlay.configure(with: [region], selectedIDs: [])
        try #require(documentState.pageReads[0] == nil, "precondition: the page's read is not held")
        let cropBox = page.bounds(for: .cropBox).size
        func beforeRead(_ switchOn: Bool) -> DrawnPlan {
            DrawnPlan.beforeRead(pageIndex: 0, regions: [region], cropBox: cropBox, rotation: page.rotation,
                                 switchOn: switchOn, exportDPI: 300, fillColor: settings.fillColor)
                .stamped(pageVersion: 1, fromStoredRegions: true)
        }

        overlay.setNeedsDisplay()
        overlay.boxLayers.applyPendingPass()
        #expect(state.drawnPlans[0] == beforeRead(false))

        // No wait between: the read cannot be held before the switch changes.
        settings.boxesAcrossColumn = true
        coordinator.switchOn = true
        let switched = try #require(state.drawnPlans[0])
        #expect(switched.madeWithoutRead, "the read is still asked for: the plan is still the one made without it")
        #expect(switched == beforeRead(true), "the plan made as placed is kept again under the switch now")
        #expect(switched != beforeRead(false))

        for _ in 0..<400 where documentState.pageReads[0] == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        let read = try #require(documentState.pageReads[0], "the page's read was asked for, and it is held")
        overlay.boxLayers.applyPendingPass()
        let kept = try #require(state.drawnPlans[0])
        #expect(!kept.madeWithoutRead, "the plan is made again with the read")
        #expect(kept == DrawnPlan(pageIndex: 0, regions: [region], cropBox: cropBox, rotation: page.rotation,
                                  switchOn: true, exportDPI: 300, fillColor: settings.fillColor, read: read)
            .stamped(pageVersion: 1, fromStoredRegions: true))
        withExtendedLifetime((coordinator, window)) {}
    }

    @Test("A change of the switch keeps each page's plan again under the new switch, on screen or not")
    func aSwitchChangeKeepsThePlansAgain() async throws {
        let pdf = try Self.document()
        let state = RedactionState()
        let region = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.5, y: 0.6, width: 0.2, height: 0.03), source: .manual)
        state.regions[0] = [region]
        let coordinator = try await Self.coordinator(pdf, state, suite: "OverlayDrawnPlanTests.aSwitchChange")
        let settings = try #require(coordinator.settingsState)
        let read = try #require(coordinator.documentState?.pageReads[0])
        let page = try #require(pdf.page(at: 0))
        func expected(_ switchOn: Bool) -> DrawnPlan {
            DrawnPlan(pageIndex: 0, regions: [region], cropBox: page.bounds(for: .cropBox).size,
                      rotation: page.rotation, switchOn: switchOn, exportDPI: 300, fillColor: settings.fillColor,
                      read: read)
                .stamped(pageVersion: state.pageVersion(0), fromStoredRegions: true)
        }
        let view = PDFView(frame: CGRect(x: 0, y: 0, width: 300, height: 420))
        view.document = pdf
        let overlay = try #require(coordinator.pdfView(view, overlayViewFor: page))
        coordinator.noteDrawn(pageIndex: 0, regions: [region])
        #expect(state.drawnPlans[0] == expected(false))
        settings.boxesAcrossColumn = true
        coordinator.switchOn = true
        #expect(state.drawnPlans[0] == expected(true), "the page on screen keeps its plan under the switch now")
        coordinator.pdfView(view, willEndDisplayingOverlayView: overlay, for: page)
        settings.boxesAcrossColumn = false
        coordinator.switchOn = false
        #expect(state.drawnPlans[0] == expected(false), "a page off screen is kept under the switch now too")
    }

    @Test("A change of the fill keeps each page's plan again in the new fill, on screen or not")
    func aFillChangeKeepsThePlansAgain() async throws {
        let pdf = try Self.document()
        let state = RedactionState()
        let region = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.5, y: 0.6, width: 0.2, height: 0.03), source: .manual)
        state.regions[0] = [region]
        let coordinator = try await Self.coordinator(pdf, state, suite: "OverlayDrawnPlanTests.aFillChange")
        let settings = try #require(coordinator.settingsState)
        let read = try #require(coordinator.documentState?.pageReads[0])
        let page = try #require(pdf.page(at: 0))
        func expected(_ fill: FillColor) -> DrawnPlan {
            DrawnPlan(pageIndex: 0, regions: [region], cropBox: page.bounds(for: .cropBox).size,
                      rotation: page.rotation, switchOn: settings.boxesAcrossColumn, exportDPI: 300, fillColor: fill,
                      read: read)
                .stamped(pageVersion: state.pageVersion(0), fromStoredRegions: true)
        }
        settings.fillColor = .black
        coordinator.fillColor = .black
        let view = PDFView(frame: CGRect(x: 0, y: 0, width: 300, height: 420))
        view.document = pdf
        let overlay = try #require(coordinator.pdfView(view, overlayViewFor: page))
        coordinator.noteDrawn(pageIndex: 0, regions: [region])
        #expect(state.drawnPlans[0] == expected(.black))
        settings.fillColor = .white
        coordinator.fillColor = .white
        #expect(state.drawnPlans[0] == expected(.white), "the page on screen keeps its plan in the fill now")
        coordinator.pdfView(view, willEndDisplayingOverlayView: overlay, for: page)
        settings.fillColor = .black
        coordinator.fillColor = .black
        #expect(state.drawnPlans[0] == expected(.black), "a page off screen is kept in the fill now too")
    }

    @Test("Source pin: the editor's view hands the coordinator the fill on each update")
    func theViewHandsOnTheFill() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ResectaApp/Views/PDFDocumentView.swift"), encoding: .utf8)
        #expect(source.contains("coordinator.fillColor = settingsState.fillColor"))
    }

    @Test("Source pin: the editor's view hands the coordinator the switch on each update")
    func theViewHandsOnTheSwitch() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ResectaApp/Views/PDFDocumentView.swift"), encoding: .utf8)
        #expect(source.contains("coordinator.switchOn = settingsState.boxesAcrossColumn"))
    }

    @Test("Source pin: the editor's view hands the coordinator the run's cap")
    func theViewHandsOnTheCap() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ResectaApp/Views/PDFDocumentView.swift"), encoding: .utf8)
        #expect(source.contains("coordinator.qualityCap = pipelineCoordinator.dpiCap"))
    }

    @Test("Source pin: the editor's view hands the coordinator the settings, when it makes it and on each update")
    func theViewHandsOnTheSettings() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ResectaApp/Views/PDFDocumentView.swift"), encoding: .utf8)
        // Without the settings the coordinator keeps no plan (noteDrawn).
        #expect(source.components(separatedBy: "coordinator.settingsState = settingsState").count - 1 == 2)
    }

    @Test("A new document, or clearing all, drops the plans kept for the last one")
    func aNewDocumentDropsTheKeptPlans() {
        let region = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.04),
                                     source: .manual)
        let plan = DrawnPlan(pageIndex: 0, regions: [region], cropBox: CGSize(width: 612, height: 792), rotation: 0,
                             switchOn: false, exportDPI: 300, fillColor: .black)
        let state = RedactionState()
        state.drawnPlans[0] = plan
        state.clearForNewDocument()
        #expect(state.drawnPlans.isEmpty)
        state.drawnPlans[0] = plan
        state.clearAll()
        #expect(state.drawnPlans.isEmpty)
    }
}
