import Testing
import Foundation
import CoreGraphics
import UIKit
import PDFKit
@testable import ResectaApp
@testable import RedactionEngine

// A box under the finger is drawn with the fill the run would make for it
// there. On every touch of a move, a group move or a resize, the page's kept
// plan is made from the boxes on screen, and each moving box's veil is that
// plan's fill for it (the projection), at its own size: the box being moved
// alone is marked by its shadow only, never grown. The shadow falls down the
// screen on every page, turned or not. At the lift the plan is the stored
// regions' again, and a cancel leaves the plan, and the boxes on screen,
// those of the stored regions. No run starts while a box is held.
//
// The editor is the real one, minus SwiftUI: the run coordinator, and the
// canvas coordinator on the same document, region and settings state, its
// overlay installed by PDFKit in a fit-floored PDF view in a window. The
// touches go through the overlay's own handlers (`StubTouch`), and a pass
// of the boxes' layers is run after each one, as the container's layout
// does. "The veil" is read from the step list the layers are made from.

@Suite("A box under the finger is drawn with the fill the run makes for it")
@MainActor
struct DragPlanTests {

    /// Boxes as shares of the shown page (bottom-left origin).
    static let upper = CGRect(x: 0.2, y: 0.62, width: 0.3, height: 0.04)
    static let middle = CGRect(x: 0.2, y: 0.45, width: 0.3, height: 0.04)
    static let lower = CGRect(x: 0.2, y: 0.28, width: 0.3, height: 0.04)

    /// The turned pages: 0, 90, 180, 270, and 90 over an offset crop box.
    static let turns = [0, 90, 180, 270, 90]
    static let offsetCrop = CGRect(x: 36, y: 54, width: 540, height: 684)

    static func turnedDocument() throws -> PDFDocument {
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            for _ in turns { ctx.beginPage(withBounds: page, pageInfo: [:]) }
        }
        let document = try #require(PDFDocument(data: data))
        for (i, turn) in turns.enumerated() { document.page(at: i)?.rotation = turn }
        document.page(at: 4)?.setBounds(offsetCrop, for: .cropBox)
        // The app opens every document from a file, whose box PDFKit and
        // CoreGraphics both read. A box set in memory reaches PDFKit alone on
        // iOS 26, so the pages are written with their turns and box, and opened.
        let opened = try #require(document.dataRepresentation().flatMap { PDFDocument(data: $0) })
        try #require(opened.pageCount == turns.count)
        for (i, turn) in turns.enumerated() {
            try #require(opened.page(at: i)?.rotation == turn, "page \(i) keeps its turn")
        }
        try #require(opened.page(at: 4)?.bounds(for: .cropBox) == offsetCrop, "page 4 keeps its offset crop box")
        return opened
    }

    static func hand(_ share: CGRect) -> RedactionRegion {
        RedactionRegion(id: UUID(), normalizedRect: share, source: .manual)
    }

    static func found(_ share: CGRect) -> RedactionRegion {
        RedactionRegion(id: UUID(), normalizedRect: share, source: .searchMatch(term: "Hartwell"), textAnchored: true)
    }

    @MainActor
    final class Editor {
        let pipeline: PipelineCoordinator
        let canvas: PDFViewCoordinator
        let window: UIWindow
        let view: FitFlooredPDFView
        let overlay: RedactionOverlayView
        let pageIndex: Int

        var state: RedactionState { pipeline.redactionState }

        init(document: PDFDocument = makeTestPDFDocument(), page pageIndex: Int = 0,
             regions: [RedactionRegion]) async throws {
            let pipeline = makeLoadedCoordinator(document: document)
            pipeline.settingsState.paranoidMode = false
            pipeline.settingsState.autoVerify = false
            await pipeline.documentState.fillPageReads(for: Set(0..<document.pageCount))
            try #require(pipeline.documentState.pageReads[pageIndex] != nil, "the page's read is held")
            pipeline.redactionState.regions[pageIndex] = regions
            let canvas = PDFViewCoordinator()
            canvas.documentState = pipeline.documentState
            canvas.redactionState = pipeline.redactionState
            canvas.settingsState = pipeline.settingsState
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
            let view = FitFlooredPDFView(frame: window.bounds)
            view.displayMode = .singlePage
            view.pageOverlayViewProvider = canvas
            view.document = document
            window.addSubview(view)
            window.isHidden = false
            view.go(to: try #require(document.page(at: pageIndex)))
            view.layoutIfNeeded()
            try await Task.sleep(nanoseconds: 300_000_000)
            let overlay = try #require(Self.overlays(in: view).first { $0.pageIndex == pageIndex },
                                       "PDFKit installed the canvas's overlay")
            try #require(overlay.isPlacedOnItsPage, "the page is placed")
            self.pipeline = pipeline
            self.canvas = canvas
            self.window = window
            self.view = view
            self.overlay = overlay
            self.pageIndex = pageIndex
            flush()
        }

        private static func overlays(in view: UIView) -> [RedactionOverlayView] {
            view.subviews.flatMap { ($0 as? RedactionOverlayView).map { [$0] } ?? overlays(in: $0) }
        }

        /// Runs the boxes' pass asked for, as the container's layout does.
        func flush() { overlay.boxLayers.root.layoutIfNeeded() }

        func select(_ ids: Set<UUID>) {
            state.selectedRegionIDs = ids
            overlay.configure(with: state.regions[pageIndex] ?? [], selectedIDs: ids)
            flush()
        }

        var kept: DrawnPlan? { state.drawnPlans[pageIndex] }
        var stored: [RedactionRegion] { state.regions[pageIndex] ?? [] }
        func working(_ id: UUID) -> RedactionRegion? { overlay.regions.first { $0.id == id } }
        func onCanvas(_ share: CGRect) -> CGRect { overlay.pdfNormalizedToOverlay(share) }

        /// The page as shown, in points.
        var shownSize: CGSize {
            let crop = overlay.geometry.cropBox.size
            return CanvasTurn.quarterTurns(overlay.geometry.rotation) % 180 == 0
                ? crop : CGSize(width: crop.height, height: crop.width)
        }

        /// The step list the boxes' layers are made from, at the kept plan.
        var steps: [InkStep] { overlay.committedSteps(in: overlay.bounds, plan: kept) }

        /// A box's veil rectangles in `steps`.
        func veil(_ id: UUID, in steps: [InkStep]) -> [CGRect] {
            steps.filter { $0.layer == .veil }.flatMap { zip($0.rects, $0.keys) }
                .filter { $0.1 == "veil:\(id)" || $0.1.hasPrefix("veil:\(id):") }.map(\.0)
        }

        /// The step that holds a box's veil.
        func veilStep(_ id: UUID, in steps: [InkStep]) -> InkStep? {
            steps.first { $0.layer == .veil && $0.keys.contains("veil:\(id)") }
        }

        /// The projection: the plan's fill for the box, before ink growth, as
        /// a share of the shown page, through the canvas's map, cut to the page.
        func projection(_ id: UUID, in plan: DrawnPlan) -> [CGRect] {
            guard let box = plan.boxes.first(where: { $0.regionIDs.contains(id) }) else { return [] }
            let clip = overlay.pageRectOnCanvas.intersection(overlay.bounds)
            return box.fill.map { p in
                onCanvas(ScreenLink.share(
                    pixel: ScreenLink.PixelBox(minX: Int(p.minX.rounded()), minY: Int(p.minY.rounded()),
                                               maxX: Int(p.maxX.rounded()), maxY: Int(p.maxY.rounded())),
                    quality: plan.exportDPI, displayedSize: shownSize)).intersection(clip)
            }.filter { !$0.isNull && !$0.isEmpty }
        }

        /// The plan made from the stored regions now, as the canvas makes it.
        func storedPlan(exportDPI: Int) throws -> DrawnPlan {
            let page = try #require(pipeline.documentState.sourceDocument?.page(at: pageIndex))
            return DrawnPlan(pageIndex: pageIndex, regions: stored, cropBox: page.bounds(for: .cropBox).size,
                             rotation: page.rotation, switchOn: pipeline.settingsState.boxesAcrossColumn,
                             exportDPI: exportDPI, fillColor: pipeline.settingsState.fillColor,
                             read: pipeline.documentState.pageReads[pageIndex])
        }

        /// A finger goes down at `start`; returns the touch, still held.
        func press(_ start: CGPoint) -> StubTouch {
            let touch = StubTouch(location: start, view: overlay)
            overlay.touchesBegan([touch], with: nil)
            return touch
        }

        func move(_ touch: StubTouch, to point: CGPoint) {
            touch.move(to: point)
            overlay.touchesMoved([touch], with: nil)
            flush()
        }

        func lift(_ touch: StubTouch) {
            overlay.touchesEnded([touch], with: nil)
            flush()
        }
    }

    // MARK: - What each touch is held to

    static func near(_ a: CGRect, _ b: CGRect, _ tolerance: CGFloat = 1e-9) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.maxX - b.maxX) <= tolerance && abs(a.maxY - b.maxY) <= tolerance
    }

    static func near(_ a: [CGRect], _ b: [CGRect]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { near($0, $1) }
    }

    /// Case 1's claim for one box at one touch: the kept plan was made from
    /// the boxes on screen, its box for this one paints the working
    /// rectangle (to the plan's sixty-fourth of a point), and the veil drawn
    /// is that box's projection, holding its outline.
    func expectDrawnAsPlanned(_ e: Editor, _ id: UUID, _ at: String) throws {
        let plan = try #require(e.kept, "\(at): a plan is kept")
        let working = try #require(e.working(id), "\(at): the box is on screen")
        #expect(plan.fromStoredRegions == (e.overlay.regions == e.stored), "\(at): the plan is the boxes on screen")
        let box = try #require(plan.boxes.first { $0.regionIDs.contains(id) }, "\(at): the plan has the box")
        let w = working.normalizedRect, s = e.shownSize
        let off = max(abs(box.paint.minX - w.minX) * s.width, abs(box.paint.maxX - w.maxX) * s.width,
                      abs(box.paint.minY - w.minY) * s.height, abs(box.paint.maxY - w.maxY) * s.height)
        #expect(off <= 1.0 / 64 + 1e-9, "\(at): the plan paints the working rectangle (off by \(off) pt)")
        let veil = e.veil(id, in: e.steps)
        let projection = e.projection(id, in: plan)
        #expect(!projection.isEmpty, "\(at): the box projects")
        #expect(Self.near(veil, projection), "\(at): the veil \(veil) is the projection \(projection)")
        let tight = e.onCanvas(w).intersection(e.overlay.pageRectOnCanvas)
        #expect(RedactionOverlayView.fillHolds(outline: tight, fill: veil), "\(at): the veil holds the outline")
    }

    // MARK: - 1: a resize

    @Test("1: a box resized by its right edge is drawn, at each touch, with the plan's fill for its working rectangle")
    func resizeIsDrawnAsPlanned() async throws {
        let box = Self.hand(Self.upper)
        let e = try await Editor(regions: [box])
        e.select([box.id])
        let rect = e.onCanvas(Self.upper)
        let corner = RedactionOverlayView.handlePoint(.bottomRight, in: rect)
        try #require(e.overlay.hitTestResizeHandle(at: corner) != nil, "the touch lands on a handle")
        let touch = e.press(corner)
        for (n, dx) in [14.0, 28, 42].enumerated() {
            e.move(touch, to: CGPoint(x: corner.x + dx, y: corner.y))
            try #require(e.working(box.id)?.normalizedRect != Self.upper, "touch \(n + 1): the box has changed size")
            try expectDrawnAsPlanned(e, box.id, "resize touch \(n + 1)")
        }
        e.overlay.touchesCancelled([touch], with: nil)
    }

    // MARK: - 1b: the lift

    @Test("1b: a box moved alone is drawn at its own size with the plan's fill, its line on its own outline, under the lift's shadow")
    func movedAloneIsTrueSize() async throws {
        let box = Self.hand(Self.upper)
        let e = try await Editor(regions: [box])
        e.select([box.id])
        let rect = e.onCanvas(Self.upper)
        let start = CGPoint(x: rect.midX, y: rect.midY)
        let touch = e.press(start)
        let f = e.overlay.fingerScale
        for (n, dx) in [13.0, 25, 37].enumerated() {
            e.move(touch, to: CGPoint(x: start.x + dx, y: start.y))
            let at = "move touch \(n + 1)"
            try #require(e.overlay.isDraggingExistingRegion, "\(at): the box is lifted")
            try expectDrawnAsPlanned(e, box.id, at)
            let steps = e.steps
            let step = try #require(e.veilStep(box.id, in: steps), "\(at): the veil step")
            #expect(step.lifted, "\(at): the veil is the lifted box's")
            let working = try #require(e.working(box.id))
            let line = steps.filter { $0.layer == .line }.flatMap { zip($0.rects, $0.keys) }
                .first { $0.1 == "line:\(box.id)" }?.0
            #expect(line.map { Self.near($0, e.onCanvas(working.normalizedRect)) } == true,
                    "\(at): the line is on the box's own outline")
            let clip = e.overlay.pageRectOnCanvas.intersection(e.overlay.bounds)
            let spec = BoxLayers.specs(steps: steps, toDevice: .identity, clip: clip).specs
                .first { $0.key == "veil:\(box.id)" }
            let shadow = try #require(spec?.shadow, "\(at): the veil carries the lift's shadow")
            #expect(shadow.color == ResectaTokens.Canvas.Tone(red: 0, green: 0, blue: 0, alpha: 0.2), "\(at): colour")
            #expect(abs(shadow.blur - 12 * f) <= 1e-9, "\(at): blur 12 on-screen points")
            #expect(abs(shadow.offset.width) <= 1e-9 && abs(shadow.offset.height - 4 * f) <= 1e-9,
                    "\(at): 4 on-screen points down, unturned: \(shadow.offset)")
        }
        e.overlay.touchesCancelled([touch], with: nil)
    }

    // MARK: - 1c: turned pages

    @Test("1c: on each turned page a moved box is drawn with its projection where its outline is, and its shadow falls down the screen",
          arguments: 0..<5)
    func movedOnATurnedPage(page: Int) async throws {
        let box = Self.hand(Self.upper)
        let e = try await Editor(document: try Self.turnedDocument(), page: page, regions: [box])
        let t = e.overlay.transform
        let quarter = [(1.0, 0.0, 0.0, 1.0), (0, 1, -1, 0), (-1, 0, 0, -1), (0, -1, 1, 0)]
        try #require(quarter.contains { abs(t.a - $0.0) < 1e-9 && abs(t.b - $0.1) < 1e-9
            && abs(t.c - $0.2) < 1e-9 && abs(t.d - $0.3) < 1e-9 },
                     "page \(page): the overlay's transform is a quarter turn: \(t)")
        e.select([box.id])
        let rect = e.onCanvas(Self.upper)
        let start = CGPoint(x: rect.midX, y: rect.midY)
        let touch = e.press(start)
        for (n, dy) in [13.0, 25, 37].enumerated() {
            e.move(touch, to: CGPoint(x: start.x, y: start.y + dy))
            let at = "page \(page) (\(Self.turns[page])) touch \(n + 1)"
            try #require(e.overlay.isDraggingExistingRegion, "\(at): the box is lifted")
            try expectDrawnAsPlanned(e, box.id, at)
            let layer = try #require(e.overlay.boxLayers.layers["veil:\(box.id)"], "\(at): the veil's layer")
            let o = layer.shadowOffset
            let onScreen = CGSize(width: t.a * o.width + t.c * o.height, height: t.b * o.width + t.d * o.height)
            let f = e.overlay.fingerScale
            #expect(abs(onScreen.width) <= 1e-9 && abs(onScreen.height - 4 * f) <= 1e-9,
                    "\(at): the shadow falls 4 on-screen points down the screen: \(onScreen)")
        }
        e.overlay.touchesCancelled([touch], with: nil)
    }

    // MARK: - 1d: the offset

    @Test("1d: the lift's shadow offset turns with the page, through the canvas's map",
          arguments: [CGFloat(1), 0.5])
    func liftShadowOffsetTurnsWithThePage(fingerScale s: CGFloat) {
        let letter = CGRect(x: 0, y: 0, width: 612, height: 792)
        let rows: [(Int, CGSize)] = [
            (-90, CGSize(width: -4 * s, height: 0)), (0, CGSize(width: 0, height: 4 * s)),
            (90, CGSize(width: 4 * s, height: 0)), (180, CGSize(width: 0, height: -4 * s)),
            (270, CGSize(width: -4 * s, height: 0)), (450, CGSize(width: 4 * s, height: 0)),
            (45, CGSize(width: 0, height: 4 * s)),
        ]
        for (rotation, want) in rows {
            let got = BoxLayers.liftShadowOffset(fingerScale: s, geometry: .init(cropBox: letter, rotation: rotation))
            #expect(abs(got.width - want.width) <= 1e-9 && abs(got.height - want.height) <= 1e-9,
                    "rotation \(rotation): \(got), want \(want)")
        }
        let cropped = BoxLayers.liftShadowOffset(fingerScale: s, geometry: .init(cropBox: Self.offsetCrop, rotation: 90))
        #expect(abs(cropped.width - 4 * s) <= 1e-9 && abs(cropped.height) <= 1e-9, "cropped at 90: \(cropped)")
    }

    @Test("1d: the offset's one home for the turn is the canvas's map; it writes no turn of its own")
    func liftShadowOffsetHasNoTurnOfItsOwn() throws {
        let root = URL(fileURLWithPath: "\(#filePath)")
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("Sources/ResectaApp/Overlay/BoxLayers.swift"),
                              encoding: .utf8)
        let start = try #require(text.range(of: "static func liftShadowOffset("), "the function is in BoxLayers.swift")
        let rest = text[start.upperBound...]
        let end = try #require(rest.range(of: "\n    }\n"), "the function's body ends")
        let body = rest[..<end.lowerBound].split(separator: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
        #expect(body.contains("RedactionOverlayView.overlayRect(ofShown:"), "the body calls the canvas's map")
        #expect(!body.contains("switch"), "no switch on the rotation")
        for turn in ["90", "180", "270"] { #expect(!body.contains(turn), "no \(turn) in the body") }
    }

    // MARK: - 2, 3, 4: a found box, a group, a found box resized

    @Test("2: a found box moved past the slop is planned as drawn, at its working rectangle")
    func foundBoxMovedIsPlannedAsDrawn() async throws {
        let box = Self.found(Self.upper)
        let e = try await Editor(regions: [box])
        e.select([box.id])
        let rect = e.onCanvas(Self.upper)
        let start = CGPoint(x: rect.midX, y: rect.midY)
        let touch = e.press(start)
        for (n, dx) in [13.0, 25, 37].enumerated() {
            e.move(touch, to: CGPoint(x: start.x + dx, y: start.y + dx / 2))
            try expectDrawnAsPlanned(e, box.id, "found move touch \(n + 1)")
        }
        e.overlay.touchesCancelled([touch], with: nil)
    }

    @Test("3: in a group move of three boxes, each is drawn at each touch with the plan's fill for its working rectangle")
    func groupMoveIsDrawnAsPlanned() async throws {
        let boxes = [Self.hand(Self.upper), Self.hand(Self.middle), Self.hand(Self.lower)]
        let e = try await Editor(regions: boxes)
        e.select(Set(boxes.map(\.id)))
        let rect = e.onCanvas(Self.middle)
        let start = CGPoint(x: rect.midX, y: rect.midY)
        let touch = e.press(start)
        for (n, d) in [13.0, 25, 37].enumerated() {
            e.move(touch, to: CGPoint(x: start.x + d, y: start.y - d / 2))
            try #require(e.working(boxes[0].id)?.normalizedRect != Self.upper, "touch \(n + 1): the group has moved")
            for (i, b) in boxes.enumerated() { try expectDrawnAsPlanned(e, b.id, "group touch \(n + 1), box \(i + 1)") }
        }
        e.overlay.touchesCancelled([touch], with: nil)
    }

    @Test("4: a found box resized is drawn at each touch with the plan's fill for its working rectangle")
    func foundBoxResizedIsDrawnAsPlanned() async throws {
        let box = Self.found(Self.upper)
        let e = try await Editor(regions: [box])
        e.select([box.id])
        let corner = RedactionOverlayView.handlePoint(.bottomRight, in: e.onCanvas(Self.upper))
        try #require(e.overlay.hitTestResizeHandle(at: corner) != nil, "the touch lands on a handle")
        let touch = e.press(corner)
        for (n, d) in [14.0, 28, 42].enumerated() {
            e.move(touch, to: CGPoint(x: corner.x + d, y: corner.y + d / 3))
            try expectDrawnAsPlanned(e, box.id, "found resize touch \(n + 1)")
        }
        e.overlay.touchesCancelled([touch], with: nil)
    }

    // MARK: - 5: the lift

    @Test("5: at the lift the kept plan is the stored regions', a neighbour is drawn with its projection, and the moved box keeps its size")
    func liftKeepsTheStoredPlan() async throws {
        let moved = Self.hand(Self.upper), neighbour = Self.hand(Self.middle)
        let e = try await Editor(regions: [moved, neighbour])
        e.select([moved.id])
        let rect = e.onCanvas(Self.upper)
        let start = CGPoint(x: rect.midX, y: rect.midY)
        let touch = e.press(start)
        for dy in [13.0, 25, 37] { e.move(touch, to: CGPoint(x: start.x, y: start.y + dy)) }
        let lastVeil = e.veil(moved.id, in: e.steps)
        let midDrag = try #require(e.kept, "precondition: a plan is kept mid-drag")
        try #require(midDrag.fromStoredRegions == false, "precondition: mid-drag the plan is the boxes on screen")
        e.lift(touch)
        #expect(e.stored.first { $0.id == moved.id }?.normalizedRect != Self.upper, "the lift stored the move")
        #expect(e.overlay.regions == e.stored, "after the lift the canvas shows the stored regions")
        let kept = try #require(e.kept, "a plan is kept")
        #expect(kept.fromStoredRegions == true, "the kept plan is the stored regions'")
        let fresh = try e.storedPlan(exportDPI: kept.exportDPI)
        #expect(kept.boxes == fresh.boxes, "the kept plan is the plan of the stored regions")
        #expect(Self.near(e.veil(neighbour.id, in: e.steps), e.projection(neighbour.id, in: kept)),
                "the neighbour is drawn with its projection in that plan")
        #expect(Self.near(e.veil(moved.id, in: e.steps), lastVeil), "the moved box is the size it was at its last touch")
        #expect(e.veilStep(moved.id, in: e.steps)?.lifted == false, "and it is lifted no more")
    }

    // MARK: - 6, 6b: a cancel

    nonisolated enum Cancel: String, CaseIterable, Sendable, CustomTestStringConvertible {
        case system, background
        var testDescription: String { rawValue }
    }

    @Test("6: a cancel after the slop leaves the plan of the stored regions, and the boxes on screen those regions",
          arguments: Cancel.allCases)
    func cancelLeavesTheStoredPlan(_ how: Cancel) async throws {
        let box = Self.found(Self.upper), other = Self.hand(Self.lower)
        let e = try await Editor(regions: [box, other])
        let before = try #require(e.kept, "a plan is kept before the drag")
        e.select([box.id])
        let rect = e.onCanvas(Self.upper)
        let start = CGPoint(x: rect.midX, y: rect.midY)
        let touch = e.press(start)
        for d in [13.0, 25, 37] { e.move(touch, to: CGPoint(x: start.x + d, y: start.y + d)) }
        let midDrag = try #require(e.kept, "precondition: a plan is kept mid-drag")
        try #require(midDrag.fromStoredRegions == false, "precondition: mid-drag the plan is the boxes on screen")
        switch how {
        case .system: e.overlay.touchesCancelled([touch], with: nil)
        case .background: e.overlay.cancelHeldGestureForBackground()
        }
        e.flush()
        #expect(e.overlay.regions == e.stored, "\(how): the canvas's working copy is the stored regions")
        #expect(e.working(box.id)?.textAnchored == true, "\(how): the found box is anchored again")
        let kept = try #require(e.kept, "\(how): a plan is kept")
        #expect(kept.fromStoredRegions == true, "\(how): the kept plan is the stored regions'")
        #expect(kept.boxes == before.boxes, "\(how): the kept plan is the one from before the drag")
        let fresh = try e.storedPlan(exportDPI: kept.exportDPI)
        #expect(kept.boxes == fresh.boxes, "\(how): the kept plan is the plan of the stored regions")
    }

    // MARK: - 8: the run's door

    @Test("8: with a move past the slop held, the run funnel starts no run")
    func noRunWhileABoxIsHeld() async throws {
        let box = Self.hand(Self.upper)
        let e = try await Editor(regions: [box])
        e.select([box.id])
        let rect = e.onCanvas(Self.upper)
        let start = CGPoint(x: rect.midX, y: rect.midY)
        let touch = e.press(start)
        for d in [13.0, 25, 37] { e.move(touch, to: CGPoint(x: start.x + d, y: start.y)) }
        try #require(e.overlay.hasPassedStartSlop, "precondition: the move is past its slop")
        e.pipeline.runFullPipeline(documentOverride: .secureRasterization)
        let task = e.pipeline.documentState.activePipelineTask
        #expect(task == nil, "no run starts while the box is held")
        #expect(e.pipeline.documentState.phaseKind == .editing)
        #expect(e.stored.first?.normalizedRect == Self.upper, "nothing is stored mid-move")
        if let task {
            e.pipeline.documentState.cancelActivePipeline(redactionState: e.state)
            _ = await task.value
        }
        e.overlay.touchesCancelled([touch], with: nil)
    }
}
