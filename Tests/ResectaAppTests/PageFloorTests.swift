import Testing
import Foundation
import CoreGraphics
import UIKit
import RedactionEngine
@testable import ResectaApp

// The page floor: on a very large page a box can clear the screen floor and
// still be too thin for the run to paint (a 3.5 pt line on a 5,000 pt page is
// 0.0007 of its side; the run admits more than 0.001). Every edit holds each
// side of a box at 0.0015 of the page's side: the draw refuses under it with
// its own notice, the resize holds it after the cut to the page, and a found
// box is grown to it. Redact refuses while a box too thin to paint remains,
// naming its pages, and the run's entry stops on any page where a region
// drawn is not painted by its plan.

@Suite("Page floor")
@MainActor
struct PageFloorTests {

    private static let side: CGFloat = 5000
    private static let zoom: CGFloat = 4
    /// 0.0015 of the page's side, in page points.
    private static let floor = RedactionRegion.editFloor * side

    private struct Canvas {
        let overlay: RedactionOverlayView
        // The overlay holds its coordinator weakly: the canvas keeps it, or
        // every commit and notice would go nowhere.
        let coordinator: PDFViewCoordinator
        let state: RedactionState
        let toasts: ToastQueueManager
        let window: UIWindow

        func rect(_ id: UUID) -> CGRect? {
            state.regions[0]?.first { $0.id == id }.map { overlay.pdfNormalizedToOverlay($0.normalizedRect) }
        }
    }

    /// A box in overlay points (top-left origin) as a stored region.
    private static func region(_ rect: CGRect) -> RedactionRegion {
        RedactionRegion(
            id: UUID(),
            normalizedRect: CGRect(x: rect.minX / side, y: 1 - rect.maxY / side,
                                   width: rect.width / side, height: rect.height / side),
            source: .manual)
    }

    private func mount(_ regions: [RedactionRegion] = [], selected: Set<UUID> = []) -> Canvas {
        let state = RedactionState()
        for r in regions { state.addRegion(r, page: 0, undoManager: nil) }
        state.selectedRegionIDs = selected
        let coordinator = PDFViewCoordinator()
        coordinator.redactionState = state
        let toasts = ToastQueueManager()
        coordinator.toastManager = toasts
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
        let overlay = RedactionOverlayView(frame: window.bounds)
        overlay.pageIndex = 0
        // The square page this canvas stands for, unturned: an overlay with
        // no page geometry maps nothing.
        overlay.geometry = RunRecord.PageGeometry(
            cropBox: CGRect(x: 0, y: 0, width: Self.side, height: Self.side), rotation: 0)
        overlay.snapZoomScaleOverride = Self.zoom
        overlay.coordinator = coordinator
        overlay.configure(with: state.regions[0] ?? [], selectedIDs: selected)
        window.addSubview(overlay)
        window.isHidden = false
        return Canvas(overlay: overlay, coordinator: coordinator, state: state, toasts: toasts, window: window)
    }

    private func drag(_ overlay: RedactionOverlayView, from start: CGPoint, through points: [CGPoint]) {
        let touch = StubTouch(location: start, view: overlay)
        overlay.touchesBegan([touch], with: nil)
        for p in points {
            touch.move(to: p)
            overlay.touchesMoved([touch], with: nil)
        }
        overlay.touchesEnded([touch], with: nil)
    }

    private func draw(_ canvas: Canvas, from start: CGPoint, to end: CGPoint) {
        canvas.overlay.isDrawingMode = true
        canvas.overlay.activeShapeTool = .rectangle
        let steps = (1...4).map { CGFloat($0) / 4 }.map {
            CGPoint(x: start.x + (end.x - start.x) * $0, y: start.y + (end.y - start.y) * $0) }
        drag(canvas.overlay, from: start, through: steps)
    }

    // MARK: - Draw

    @Test("At zoom 4 on a 5,000 pt page, a 50 by 16 screen-point band is refused with the page notice, not stored")
    func drawUnderThePageFloorIsRefused() {
        let canvas = mount()
        // 12.5 by 4 page points: over the screen floor at zoom 4 (5 by 2), under the page's 7.5.
        draw(canvas, from: CGPoint(x: 1000, y: 1000), to: CGPoint(x: 1012.5, y: 1004))
        #expect((canvas.state.regions[0] ?? []).isEmpty, "no box stored")
        #expect(canvas.toasts.activeToasts.map(\.message) == [RedactionOverlayView.pageFloorRejectionAnnouncement])
    }

    @Test("A band over the page floor is stored")
    func drawOverThePageFloorIsStored() throws {
        let canvas = mount()
        draw(canvas, from: CGPoint(x: 1000, y: 1000), to: CGPoint(x: 1200, y: 1040))
        let stored = try #require(canvas.state.regions[0]?.first)
        #expect(RedactionRegion.meetsEditFloor(normalizedRect: stored.normalizedRect))
        #expect(canvas.toasts.activeToasts.isEmpty)
    }

    @Test("A band that meets the page only along its edge is refused with the page notice")
    func drawAlongThePageEdgeIsRefused() {
        let canvas = mount()
        // From the left edge outward: after the cut to the page it has no width.
        draw(canvas, from: CGPoint(x: 0, y: 1000), to: CGPoint(x: -40, y: 1060))
        #expect((canvas.state.regions[0] ?? []).isEmpty, "no box stored")
        #expect(canvas.toasts.activeToasts.map(\.message) == [RedactionOverlayView.pageFloorRejectionAnnouncement])
    }

    @Test("The page notice names the remedy that works on this page, and the screen notice is unchanged")
    func theTwoNotices() {
        #expect(RedactionOverlayView.pageFloorRejectionAnnouncement
            == "Box too small for this page, so it was not added. Draw a larger box.")
        #expect(!RedactionOverlayView.pageFloorRejectionAnnouncement.contains("Zoom"))
        #expect(RedactionOverlayView.subThresholdRejectionAnnouncement
            == "Box too small. Zoom in to draw a smaller box.")
    }

    // MARK: - Resize

    private func resize(_ box: CGRect, handle: RedactionOverlayView.ResizeHandle, to points: [CGPoint]) throws -> CGRect {
        let r = Self.region(box)
        let canvas = mount([r], selected: [r.id])
        drag(canvas.overlay, from: RedactionOverlayView.handlePoint(handle, in: box), through: points)
        return try #require(canvas.rect(r.id))
    }

    @Test("At zoom 4, a box resized to 3 pt high is held at the page floor")
    func resizeHoldsThePageFloor() throws {
        let after = try resize(CGRect(x: 1000, y: 1000, width: 200, height: 200), handle: .bottomCenter,
                               to: [CGPoint(x: 1100, y: 1100), CGPoint(x: 1100, y: 1003)])
        #expect(after.height >= Self.floor - 1e-6, "\(after)")
        #expect(abs(after.minY - 1000) < 1e-6, "the anchored top edge stays")
    }

    @Test("A box held at the page's bottom edge stays at the page floor and on the page")
    func resizeHeldAtThePageEdge() throws {
        // Top at 4,996, bottom on the page's edge; the bottom handle dragged up to 1 pt high. The touch
        // starts half a point inside the edge: a touch in a view lies below its bounds' maxY, and one on it
        // misses the handle and moves the box.
        let box = CGRect(x: 1000, y: 4996, width: 200, height: 4)
        let r = Self.region(box)
        let canvas = mount([r], selected: [r.id])
        drag(canvas.overlay, from: CGPoint(x: 1100, y: 4999.5), through: [CGPoint(x: 1100, y: 4998), CGPoint(x: 1100, y: 4997)])
        let after = try #require(canvas.rect(r.id))
        #expect(after.height >= Self.floor - 1e-6, "\(after)")
        #expect(after.maxY <= Self.side + 1e-6, "on the page: \(after)")
    }

    @Test("A box flush with the page's bottom, its top handle dragged past that edge, keeps the page floor")
    func resizeFlippedPastThePageEdge() throws {
        // The flip about the anchored bottom edge puts the whole rectangle
        // off the page before the cut; whichever rectangle the cut gives,
        // the stored box keeps the floor.
        let after = try resize(CGRect(x: 1000, y: 4800, width: 200, height: 200), handle: .topCenter,
                               to: [CGPoint(x: 1100, y: 4990), CGPoint(x: 1100, y: 5300)])
        #expect(after.height >= Self.floor - 1e-6, "\(after)")
        #expect(after.maxY <= Self.side + 1e-6 && after.minY >= 0, "on the page: \(after)")
    }

    @Test("On a turned page the hold is the same share of each displayed side")
    func pageFloorOnATurnedPage() {
        // A Letter page turned a quarter shows 792 by 612.
        let page = CGRect(x: 0, y: 0, width: 792, height: 612)
        let held = RedactionOverlayView.pageFlooredRect(
            CGRect(x: 100, y: 100, width: 0.2, height: 0.1), handle: .bottomRight, page: page)
        #expect(abs(held.width - RedactionRegion.editFloor * 792) < 1e-9)
        #expect(abs(held.height - RedactionRegion.editFloor * 612) < 1e-9)
        let edge = RedactionOverlayView.pageFlooredRect(
            CGRect(x: 791.9, y: 611.95, width: 0.1, height: 0.05), handle: .bottomRight, page: page)
        #expect(edge.maxX <= 792 + 1e-9 && edge.maxY <= 612 + 1e-9, "slid onto the page: \(edge)")
        #expect(edge.width >= RedactionRegion.editFloor * 792 - 1e-9)
    }

    // MARK: - Apply and the nudge

    private static func result(_ rect: CGRect, page: Int = 0, text: String = "Zinnia") -> SearchResult {
        SearchResult(pageIndex: page, normalizedRect: rect, matchedText: text, contextSnippet: "…\(text)…",
                     source: .textLayer, term: text, isSelected: true)
    }
    /// A word 3.5 pt high on a 5,000 pt page.
    private static let tinyWord = CGRect(x: 0.48, y: 0.48, width: 0.00206, height: 0.0007)
    private static let normalWord = CGRect(x: 0.16, y: 0.16, width: 0.17, height: 0.04)

    @Test("Apply grows a found box under the page floor to it, centred on the word, beside a normal one")
    func applyGrowsAFoundBox() throws {
        let prepared = prepareApply(
            selected: [Self.result(Self.tinyWord), Self.result(Self.normalWord, text: "Marigold")],
            existingRectsByPage: [:], appliedAt: Date(), searchRecord: nil)
        let made = try #require(prepared.createdRegions[0])
        #expect(made.count == 2)
        let tiny = made[0].normalizedRect
        #expect(abs(tiny.height - RedactionRegion.editFloor) < 1e-15, "\(tiny)")
        #expect(abs(tiny.midY - Self.tinyWord.midY) < 1e-12, "centred on the word")
        #expect(tiny.minY <= Self.tinyWord.minY && tiny.maxY >= Self.tinyWord.maxY, "holds the word's box")
        #expect(tiny.minX == Self.tinyWord.minX && tiny.width == Self.tinyWord.width, "its width is over the floor: kept")
        #expect(made[1].normalizedRect == Self.normalWord, "a box over the floor is kept as found")
        #expect(made.allSatisfy { RedactionRegion.isAdmitted(normalizedRect: $0.normalizedRect) })
    }

    @Test("The nudge's accept grows a found box under the page floor as Apply does")
    func nudgeGrowsAFoundBox() throws {
        let state = RedactionState()
        let region = try #require(state.acceptManualDrawNudge(Self.result(Self.tinyWord), undoManager: nil))
        #expect(region.normalizedRect == RedactionRegion.grownToEditFloor(Self.tinyWord))
        #expect(abs(region.normalizedRect.height - RedactionRegion.editFloor) < 1e-15)
    }

    // MARK: - Redact refuses, naming the boxes

    private static func editingStates(_ regions: [Int: [CGRect]]) -> (DocumentState, RedactionState) {
        let documentState = DocumentState()
        documentState.phase = .editing
        let redactionState = RedactionState()
        for (page, rects) in regions {
            redactionState.regions[page] = rects.map { RedactionRegion(id: UUID(), normalizedRect: $0, source: .manual) }
        }
        return (documentState, redactionState)
    }

    private static let thin = CGRect(x: 0.5, y: 0.5, width: 0.002, height: 0.0007)

    @Test("A box too thin to paint beside a normal one refuses Redact, naming its page")
    func thinBesideNormalRefuses() {
        let (doc, red) = Self.editingStates([0: [Self.normalWord], 2: [Self.thin]])
        let refusal = doc.redactRefusal(with: red)
        #expect(refusal == .regionsCannotBePainted(count: 1, pages: [2], reason: .tooThinToPaint))
        #expect(refusal?.hint == "A box on page 3 is too small to redact. Make it larger or delete it.")
        #expect(refusal?.message == .regionsCannotBePainted(count: 1, pages: [2], reason: .tooThinToPaint))
    }

    @Test("A lone box too thin to paint gets the same refusal, not the one for no boxes")
    func loneThinRefuses() {
        let (doc, red) = Self.editingStates([0: [Self.thin]])
        #expect(doc.redactRefusal(with: red) == .regionsCannotBePainted(count: 1, pages: [0], reason: .tooThinToPaint))
        let (none, noneState) = Self.editingStates([:])
        #expect(none.redactRefusal(with: noneState) == .noRegions)
    }

    @Test("Several boxes on one page name it; boxes on several pages are counted by page")
    func severalBoxesNamed() {
        let one = DocumentState.RedactRefusal.regionsCannotBePainted(count: 2, pages: [3], reason: .tooThinToPaint)
        #expect(one.hint == "Boxes on page 4 are too small to redact. Make each larger or delete it.")
        let (doc, red) = Self.editingStates([5: [Self.thin], 2: [Self.thin, Self.thin], 0: [Self.normalWord], 11: [Self.thin]])
        let refusal = doc.redactRefusal(with: red)
        #expect(refusal == .regionsCannotBePainted(count: 4, pages: [2, 5, 11], reason: .tooThinToPaint))
        #expect(refusal?.hint == "Boxes on 3 pages are too small to redact. Make each larger or delete it.")
    }

    @Test("Boxes off their page are named as off the page, after any too thin to paint")
    func offThePageNamed() {
        let off = CGRect(x: 1.2, y: 0.2, width: 0.3, height: 0.2)
        let (doc, red) = Self.editingStates([0: [Self.normalWord, off], 3: [off]])
        let refusal = doc.redactRefusal(with: red)
        #expect(refusal == .regionsCannotBePainted(count: 2, pages: [0, 3], reason: .offThePage))
        #expect(refusal?.hint == "Boxes off 2 pages. Start on page 1: Select All on Page, delete, re-add.")
        #expect(DocumentState.RedactRefusal.regionsCannotBePainted(count: 1, pages: [0], reason: .offThePage).hint
            == "A box lies off page 1. Select All on Page there, delete, re-add boxes.")
        #expect(DocumentState.RedactRefusal.regionsCannotBePainted(count: 2, pages: [0], reason: .offThePage).hint
            == "Boxes lie off page 1. Select All on Page there, delete, re-add boxes.")
        let (both, bothState) = Self.editingStates([0: [off], 2: [Self.thin]])
        #expect(both.redactRefusal(with: bothState) == .regionsCannotBePainted(count: 1, pages: [2], reason: .tooThinToPaint))
    }

    @Test("Boxes off several pages name the lowest page holding one, whatever order the pages are stored in")
    func offThePageNamesTheLowestPage() {
        let off = CGRect(x: 1.2, y: 0.2, width: 0.3, height: 0.2)
        let (doc, red) = Self.editingStates([11: [off], 0: [Self.normalWord], 4: [off, off], 7: [off]])
        let refusal = doc.redactRefusal(with: red)
        #expect(refusal == .regionsCannotBePainted(count: 4, pages: [4, 7, 11], reason: .offThePage))
        #expect(refusal?.hint == "Boxes off 3 pages. Start on page 5: Select All on Page, delete, re-add.")
        #expect(DocumentState.RedactRefusal.regionsCannotBePainted(count: 2, pages: [11, 4], reason: .offThePage).hint
            == "Boxes off 2 pages. Start on page 5: Select All on Page, delete, re-add.")
    }

    @Test("Selected matches still come first")
    func selectedMatchesFirst() {
        let (doc, red) = Self.editingStates([0: [Self.thin]])
        let search = SearchState(defaults: makeScratchDefaults().0)
        search.results = [Self.result(Self.normalWord)]
        red.activeSearch = search
        #expect(doc.redactRefusal(with: red) == .selectedMatches)
    }

    @Test("The run funnel refuses with the notice and starts nothing")
    func funnelRefuses() async {
        let coord = makeLoadedCoordinator()
        coord.settingsState.autoVerify = false
        coord.redactionState.regions[0] = [
            RedactionRegion(id: UUID(), normalizedRect: Self.normalWord, source: .manual),
            RedactionRegion(id: UUID(), normalizedRect: Self.thin, source: .manual)]
        let toasts = ToastQueueManager()
        coord.toastManager = toasts
        coord.runFullPipeline(documentOverride: .secureRasterization)
        let started = coord.documentState.activePipelineTask != nil
        if let task = coord.documentState.activePipelineTask {
            coord.documentState.cancelActivePipeline(redactionState: coord.redactionState)
            _ = await task.value
        }
        #expect(!started)
        #expect(coord.documentState.phaseKind == .editing)
        #expect(toasts.activeToasts.map(\.message)
            == ["A box on page 1 is too small to redact. Make it larger or delete it."])
    }

    // MARK: - The run's entry

    @Test("A region too thin to paint that reaches the run's entry is named there, by the record the run reads")
    func runEntryNamesThePage() async throws {
        let coord = makeLoadedCoordinator()
        coord.redactionState.regions[0] = [
            RedactionRegion(id: UUID(), normalizedRect: Self.normalWord, source: .manual),
            RedactionRegion(id: UUID(), normalizedRect: Self.thin, source: .manual)]
        let entry = try await PipelineRunner.captureRunEntry(
            coordinator: coord, effectiveMode: .secureRasterization,
            runSettings: .snapshot(from: coord.settingsState)
        ) { await coord.collectSensitiveTermSet(planInk: false) }
        #expect(entry.confirmed.pagesWithBoxesNotPainted == [0])
        #expect(coord.documentState.phaseKind == .editing, "the entry itself throws nothing while editing")
    }

    @Test("The run throws the stop once it is redacting, before the document is processed")
    func runEntryStopIsThrownWhileRedacting() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ResectaApp/State/PipelineRunner.swift"), encoding: .utf8)
        let redacting = try #require(source.range(of: "            sink(.phase(.redacting("))
        let stop = try #require(source.range(of: "throw PipelineError.redactionError(.boxesNotPainted(pageIndex: page))"))
        let process = try #require(source.range(of: "let runContext = try await coordinator.processDocument("))
        #expect(redacting.upperBound < stop.lowerBound && stop.upperBound < process.lowerBound)
        #expect(source.components(separatedBy: ".boxesNotPainted(pageIndex:").count - 1 == 1, "thrown in one place")
    }

    /// Every event a run sends its sink, in order.
    final class RunEvents {
        var events: [PipelineRunEvent] = []
    }

    @Test("Through the runner, a box too thin to paint beside a normal one stops the run on its page: no file, no finished run",
          .timeLimit(.minutes(2)))
    func runEntryStopThroughTheRunner() async throws {
        let coord = makeLoadedCoordinator()
        // Placed straight into the state, past the Redact refusal, as only
        // a fault could place them.
        coord.redactionState.regions[0] = [
            RedactionRegion(id: UUID(), normalizedRect: Self.normalWord, source: .manual),
            RedactionRegion(id: UUID(), normalizedRect: Self.thin, source: .manual),
        ]
        let recorded = RunEvents()
        let runner = PipelineRunner(coordinator: coord, sink: { recorded.events.append($0) })
        let settings = PipelineCoordinator.RunSettings.snapshot(from: coord.settingsState)
        do {
            _ = try await runner.run(kind: .full(effectiveMode: .secureRasterization, runSettings: settings))
            Issue.record("the run went on past its entry")
        } catch let failure as PipelineRunFailure { // LegalPhrases:safe (Swift keyword)
            guard case .redactionError(.boxesNotPainted(let page))? = failure.underlying as? PipelineError else {
                Issue.record("the run stopped for another reason: \(failure.underlying)")
                return
            }
            #expect(page == 0)
            #expect(!failure.redactionSucceeded)
        }
        let registered = recorded.events.compactMap { event -> URL? in
            if case .outputRegistered(let url) = event { url } else { nil }
        }
        #expect(registered.count == 1, "the run registered its output before the entry check")
        for url in registered {
            #expect(!FileManager.default.fileExists(atPath: url.path), "no file at \(url.lastPathComponent)")
        }
        #expect(!recorded.events.contains { if case .redactionFinished = $0 { true } else { false } })
    }

    @Test("Regions the run paints pass the run's entry")
    func runEntryPasses() async throws {
        let coord = makeLoadedCoordinator()
        coord.redactionState.regions[0] = [RedactionRegion(id: UUID(), normalizedRect: Self.normalWord, source: .manual)]
        let entry = try await PipelineRunner.captureRunEntry(
            coordinator: coord, effectiveMode: .secureRasterization,
            runSettings: .snapshot(from: coord.settingsState)
        ) { await coord.collectSensitiveTermSet(planInk: false) }
        #expect(entry.confirmed.pagesWithBoxesNotPainted.isEmpty)
        #expect(entry.pages.first?.regions.count == 1)
    }

    @Test("The failure screen names the stop and the page")
    func failureWords() {
        let error = PipelineError.redactionError(.boxesNotPainted(pageIndex: 4))
        #expect(error.localizedTitle == "Redaction Stopped")
        #expect(error.localizedRecovery
            == "A box on page 5 could not be planned for painting. Redaction stopped before any file was written.")
        #expect(error.errorDescription
            == "A box on page 5 could not be planned for painting. The run stopped before any file was written.")
    }
}
