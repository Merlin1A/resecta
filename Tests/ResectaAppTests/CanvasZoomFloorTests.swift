import Testing
import UIKit
import PDFKit
import RedactionEngine
@testable import ResectaApp

// The document view's zoom floor. `FitFlooredPDFView`
// pins `minScaleFactor` to `scaleFactorForSizeToFit` after every layout
// and page change, so a pinch out stops at the page's fit size; the pinch
// ceiling, `maxScaleFactor`, moves with it at `CanvasZoom.ceilingMultiple`
// × fit. Views are hosted in a window so PDFKit
// lays the page out the way the editor does; the numbers below are the
// iPhone 17 editor canvas (402 pt wide) with the Letter sample, where
// fit is width-bound (≈ 0.64).

@Suite("Canvas zoom floor", .serialized)
@MainActor
struct CanvasZoomFloorTests {

    private static let canvas = CGSize(width: 402, height: 684)
    private static let letter = CGSize(width: 612, height: 792)
    private static let landscapeLetter = CGSize(width: 792, height: 612)

    private func near(_ a: CGFloat, _ b: CGFloat, rel: CGFloat = 0.01) -> Bool {
        abs(a - b) <= max(abs(b) * rel, 1e-6)
    }

    private func makeDocument(pageSizes: [CGSize]) -> PDFDocument {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSizes[0]))
        let data = renderer.pdfData { ctx in
            for size in pageSizes {
                ctx.beginPage(withBounds: CGRect(origin: .zero, size: size), pageInfo: [:])
                UIColor.black.setFill()
                ctx.fill(CGRect(x: 36, y: 36, width: 100, height: 12))
            }
        }
        return PDFDocument(data: data)!
    }

    /// A floored view configured like the app's hosts, in a window of
    /// `size`, laid out once. The window is returned so it outlives the
    /// assertions.
    private func makeView(
        pageSizes: [CGSize] = [CanvasZoomFloorTests.letter],
        displayMode: PDFDisplayMode = .singlePage,
        size: CGSize = CanvasZoomFloorTests.canvas
    ) -> (view: FitFlooredPDFView, window: UIWindow) {
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        let view = FitFlooredPDFView(frame: window.bounds)
        view.autoScales = true
        view.displayMode = displayMode
        view.document = makeDocument(pageSizes: pageSizes)
        window.addSubview(view)
        window.isHidden = false
        view.layoutIfNeeded()
        return (view, window)
    }

    private func settle(_ view: UIView) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        view.layoutIfNeeded()
    }

    @Test("after the first layout the floor, the fit and the scale agree")
    func floorMatchesFitAfterFirstLayout() {
        let (view, _) = makeView()
        let fit = view.scaleFactorForSizeToFit
        #expect(fit > 0.3 && fit < 1.0, "Letter on a 402-pt canvas fits below 1× (read \(fit))")
        #expect(near(view.minScaleFactor, fit), "floor \(view.minScaleFactor) vs fit \(fit)")
        #expect(near(view.scaleFactor, fit), "scale \(view.scaleFactor) vs fit \(fit)")
        #expect(view.autoScales, "PDFKit's resize re-fit stays on beside the floor")
    }

    @Test("a scale below fit clamps to fit — the pinch-out floor")
    func scaleBelowFitClampsToFit() {
        let (view, _) = makeView()
        let fit = view.scaleFactorForSizeToFit
        view.scaleFactor = fit * 0.3
        #expect(near(view.scaleFactor, fit), "scale \(view.scaleFactor) after a 0.3× request vs fit \(fit)")
        // The gesture path: PDFKit's scroll view sits at its own minimum
        // when the page is at fit.
        if let scroll = view.subviews.first(where: { $0 is UIScrollView }) as? UIScrollView {
            #expect(scroll.minimumZoomScale > 0)
            #expect(near(scroll.zoomScale, scroll.minimumZoomScale),
                    "scroll zoom \(scroll.zoomScale) vs its minimum \(scroll.minimumZoomScale) at fit")
        }
    }

    @Test("zoom-in holds at 2× fit and the ceiling is 8× fit")
    func zoomInHoldsUnderTheCeiling() {
        let (view, _) = makeView()
        let fit = view.scaleFactorForSizeToFit
        view.scaleFactor = fit * 2
        #expect(near(view.scaleFactor, fit * 2), "2× fit must hold (read \(view.scaleFactor))")
        #expect(near(view.maxScaleFactor, CanvasZoom.ceilingMultiple * fit, rel: FitFlooredPDFView.floorTolerance),
                "ceiling \(view.maxScaleFactor) vs \(CanvasZoom.ceilingMultiple) × fit \(fit)")
    }

    // MARK: - The ceiling

    @Test("the ceiling follows the fit when the bounds change")
    func ceilingFollowsTheFit() {
        let (view, window) = makeView()
        window.frame.size.width = 300
        view.frame = window.bounds
        settle(view)
        let narrowFit = view.scaleFactorForSizeToFit
        #expect(near(view.maxScaleFactor, CanvasZoom.ceilingMultiple * narrowFit, rel: FitFlooredPDFView.floorTolerance),
                "ceiling \(view.maxScaleFactor) vs \(CanvasZoom.ceilingMultiple) × narrow fit \(narrowFit)")
        window.frame.size.width = Self.canvas.width
        view.frame = window.bounds
        settle(view)
        let fit = view.scaleFactorForSizeToFit
        #expect(fit > narrowFit * 1.1, "the full width fits larger (read \(fit) vs \(narrowFit))")
        #expect(near(view.maxScaleFactor, CanvasZoom.ceilingMultiple * fit, rel: FitFlooredPDFView.floorTolerance),
                "ceiling \(view.maxScaleFactor) vs \(CanvasZoom.ceilingMultiple) × fit \(fit)")
    }

    @Test("a view past a lowered ceiling comes down to it")
    func aViewPastALoweredCeilingComesDown() {
        let (view, window) = makeView()
        view.scaleFactor = view.maxScaleFactor
        let deep = view.scaleFactor
        #expect(deep > view.scaleFactorForSizeToFit * 7, "zoomed to the ceiling (read \(deep))")
        // Only the height moves, far enough that the page fits by its
        // height: the fit and the ceiling come down while the width holds,
        // the floor move in which iOS 27 keeps a zoomed-in page's zoom.
        window.frame.size.height = 300
        view.frame = window.bounds
        settle(view)
        let lowFit = view.scaleFactorForSizeToFit
        let ceiling = CanvasZoom.ceilingMultiple * lowFit
        #expect(ceiling < deep, "the ceiling came down under the old scale (\(ceiling) vs \(deep))")
        #expect(near(view.maxScaleFactor, ceiling, rel: FitFlooredPDFView.floorTolerance),
                "ceiling \(view.maxScaleFactor) vs \(CanvasZoom.ceilingMultiple) × fit \(lowFit)")
        #expect(view.scaleFactor <= ceiling * (1 + FitFlooredPDFView.floorTolerance),
                "scale \(view.scaleFactor) at or under the new ceiling \(ceiling)")
    }

    @Test("autoScales is as it was after the ceiling is set, at fit and zoomed in")
    func autoScalesIsKeptBesideTheCeiling() {
        // At fit: a floor move re-fits, so autoScales is on.
        let (atFit, fitWindow) = makeView()
        fitWindow.frame.size.width = 300
        atFit.frame = fitWindow.bounds
        settle(atFit)
        #expect(atFit.autoScales, "a view at fit keeps PDFKit's resize re-fit")

        // Zoomed in, only the height moved: autoScales is what
        // `keepsZoomOnFloorMove` decides, as it was before the ceiling.
        let (zoomed, zoomWindow) = makeView()
        let fit = zoomed.scaleFactorForSizeToFit
        zoomed.scaleFactor = fit * 2
        zoomWindow.frame.size.height = 300
        zoomed.frame = zoomWindow.bounds
        settle(zoomed)
        let keeps = FitFlooredPDFView.keepsZoomOnFloorMove(
            floorApplied: true, satAtFloor: false, widthChanged: false, scale: fit * 2,
            fit: zoomed.scaleFactorForSizeToFit)
        #expect(zoomed.autoScales == !keeps,
                "autoScales \(zoomed.autoScales); the floor move keeps the zoom: \(keeps)")
    }

    // MARK: - The working zoom, hosted

    /// Case 1's box, a one-line name (80.785 × 12.705 pt), as a share of the
    /// Letter page, off the page's centre.
    private static let nameBox = CGRect(x: 200 / 612, y: 400 / 792, width: 80.785 / 612, height: 12.705 / 792)

    private func scale(_ zoom: DocumentState.CanvasZoomIntent, for share: CGRect,
                       geometry: RunRecord.PageGeometry, in view: FitFlooredPDFView) -> CGFloat? {
        let rule = zoom == .working ? PDFDocumentView.workingTargetScale : PDFDocumentView.readabilityTargetScale
        return rule(geometry.displayedRect(share: share), view.bounds.size,
                    view.scaleFactorForSizeToFit, view.maxScaleFactor)
    }

    /// Case 9: frame the name box with `zoom`, change the canvas's height
    /// by 100 pt inside the re-assert's window, lay out once.
    private func reassertKeeps(_ zoom: DocumentState.CanvasZoomIntent) throws {
        let (view, window) = makeView()
        let page = try #require(view.document?.page(at: 0))
        let geometry = RunRecord.PageGeometry(page: page, box: view.displayBox)
        view.frameForReadability(share: Self.nameBox, geometry: geometry, on: page, anchor: .center, zoom: zoom)
        window.frame.size.height -= 100
        view.frame = window.bounds
        view.layoutIfNeeded()
        let expected = try #require(scale(zoom, for: Self.nameBox, geometry: geometry, in: view))
        let other = try #require(scale(zoom == .working ? .readability : .working,
                                       for: Self.nameBox, geometry: geometry, in: view))
        #expect(abs(expected - other) > 0.1, "the two zooms differ for this box (\(expected) vs \(other))")
        #expect(near(view.scaleFactor, expected, rel: 0.005),
                "\(zoom) after the pass: scale \(view.scaleFactor) vs \(expected) at the new bounds (the other zoom \(other))")
        withExtendedLifetime(window) {}
    }

    @Test("case 9: a .working framing re-applied after the canvas changes size keeps the working zoom")
    func reassertKeepsTheWorkingZoom() throws {
        try reassertKeeps(.working)
    }

    @Test("case 9: a .readability framing re-applied after the canvas changes size keeps the readable zoom")
    func reassertKeepsTheReadableZoom() throws {
        try reassertKeeps(.readability)
    }

    @Test("a .working scroll target is framed at the working zoom by the canvas's consumer")
    func theConsumerFramesAWorkingTarget() throws {
        let (view, window) = makeView()
        let page = try #require(view.document?.page(at: 0))
        let geometry = RunRecord.PageGeometry(page: page, box: view.displayBox)
        let target = DocumentState.CanvasScrollTarget(
            pageIndex: 0, normalizedRect: Self.nameBox, zoom: .working, anchor: .center, token: UUID())
        let handled = PDFDocumentView.consumeCanvasScrollTarget(target, in: view, lastHandledToken: nil)
        #expect(handled == target.token)
        let expected = try #require(scale(.working, for: Self.nameBox, geometry: geometry, in: view))
        #expect(expected > view.scaleFactorForSizeToFit * 5, "case 1 frames past 5× fit (\(expected))")
        #expect(near(view.scaleFactor, expected, rel: 0.005), "scale \(view.scaleFactor) vs working \(expected)")
        withExtendedLifetime(window) {}
    }


    // MARK: - The walk's Done: the page at fit

    /// Frame case 1's box on page 2 with `zoom`; inside the re-assert's
    /// window consume a `.fit` target for page 1 through the canvas's own
    /// consumer; then grow the canvas by 100 pt and lay out once.
    private func fitHoldsAfterFraming(
        _ zoom: DocumentState.CanvasZoomIntent, pageSizes: [CGSize], size: CGSize, _ row: String
    ) throws {
        let (view, window) = makeView(pageSizes: pageSizes, size: size)
        let document = try #require(view.document)
        let first = try #require(document.page(at: 0)), second = try #require(document.page(at: 1))
        let geometry = RunRecord.PageGeometry(page: second, box: view.displayBox)
        view.frameForReadability(share: Self.nameBox, geometry: geometry, on: second, anchor: .center, zoom: zoom)
        #expect(view.framingIsArmed, "\(row): the framing is armed")
        let target = DocumentState.CanvasScrollTarget(
            pageIndex: 0, normalizedRect: CGRect(x: 0, y: 0, width: 1, height: 1), zoom: .fit, anchor: .center,
            token: UUID())
        #expect(PDFDocumentView.consumeCanvasScrollTarget(target, in: view, lastHandledToken: nil) == target.token)
        window.frame.size.height += 100
        view.frame = window.bounds
        view.layoutIfNeeded()
        #expect(view.currentPage == first, "\(row): page 1 shown")
        #expect(near(view.scaleFactor, view.scaleFactorForSizeToFit, rel: 0.01),
                "\(row): scale \(view.scaleFactor) vs fit \(view.scaleFactorForSizeToFit)")
        #expect(!view.framingIsArmed, "\(row): nothing armed")
        #expect(view.autoScales, "\(row): the resize re-fit stays on")
        let drawn = view.convert(first.bounds(for: view.displayBox), from: first)
        #expect(view.bounds.insetBy(dx: -1, dy: -1).contains(drawn), "\(row): page 1 at \(drawn) in \(view.bounds)")
        withExtendedLifetime(window) {}
    }

    @Test("A .fit target consumed inside the re-assert's window holds page 1 at fit through the next resize")
    func aFitTargetHoldsThroughAResize() throws {
        for zoom in [DocumentState.CanvasZoomIntent.readability, .working] {
            try fitHoldsAfterFraming(zoom, pageSizes: [Self.letter, Self.letter], size: Self.canvas,
                                     "\(zoom), fit by width")
            try fitHoldsAfterFraming(zoom, pageSizes: [Self.letter, Self.letter],
                                     size: CGSize(width: Self.canvas.height, height: Self.canvas.width),
                                     "\(zoom), fit by height")
            try fitHoldsAfterFraming(zoom, pageSizes: [Self.letter, CGSize(width: 396, height: 612)], size: Self.canvas,
                                     "\(zoom), page 2 smaller")
        }
    }

    @Test("frameToFit writes the fit scale and keeps the resize re-fit on")
    func frameToFitWritesTheScale() throws {
        let (view, window) = makeView()
        let page = try #require(view.currentPage)
        let fit = view.scaleFactorForSizeToFit
        view.scaleFactor = fit * 3
        view.layoutIfNeeded()
        view.frameToFit(on: page)
        #expect(near(view.scaleFactor, fit, rel: 0.01), "scale \(view.scaleFactor) vs fit \(fit)")
        #expect(view.autoScales)
        withExtendedLifetime(window) {}
    }

    @Test("The consumer tests .fit after clearing the armed framing and before the plain path, and only fits")
    func theFitBranchIsPinned() throws {
        let file = "Sources/ResectaApp/Views/PDFDocumentView.swift"
        let body = try BoxWalkCardLayoutTests.span(file, from: "static func consumeCanvasScrollTarget(", to: "func updateUIView(")
        let clear = try #require(body.firstIndex { $0.contains("pdfView.clearReadabilityFraming()") })
        let fit = try #require(body.firstIndex { $0.contains("if target.zoom == .fit {") })
        let plain = try #require(body.firstIndex { $0.contains("Self.shouldRectScroll(") })
        #expect(clear < fit && fit < plain, "the clear, then .fit, then the plain path")
        let branchEnd = try #require(body[fit...].firstIndex { $0.contains("return target.token") })
        let branch = Array(body[fit...branchEnd])
        #expect(MessageHostTests.count(branch, ["pdfView.frameToFit(on:"]) == 1)
        #expect(MessageHostTests.count(branch, ["go(to:", "shouldRectScroll(", "scaleFactor"]) == 0)
        let method = try BoxWalkCardLayoutTests.span(file, from: "func frameToFit(on page: PDFPage)", to: "var framingIsArmed")
        #expect(MessageHostTests.count(method, ["pendingReadabilityFraming"]) == 0)
        // Called nowhere else in the app's sources.
        let root = MessageHostTests.repoRoot().appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(atPath: root.path)?.allObjects as? [String])
        var calls = 0
        for relative in files where relative.hasSuffix(".swift") {
            let lines = try MessageHostTests.codeLines("Sources/" + relative)
            calls += MessageHostTests.count(lines, ["frameToFit("]) - MessageHostTests.count(lines, ["func frameToFit("])
        }
        #expect(calls == 1, "one call, the consumer's")
    }

    @Test("the floor follows a canvas resize both ways")
    func floorTracksACanvasResize() {
        let (view, window) = makeView()
        let fit = view.scaleFactorForSizeToFit
        // Narrower canvas: fit drops; a view sitting at the floor re-fits.
        window.frame.size.width = 300
        view.frame = window.bounds
        settle(view)
        let narrowFit = view.scaleFactorForSizeToFit
        #expect(narrowFit < fit * 0.9, "a 300-pt canvas must fit smaller (read \(narrowFit) vs \(fit))")
        #expect(near(view.minScaleFactor, narrowFit), "floor \(view.minScaleFactor) vs narrow fit \(narrowFit)")
        #expect(near(view.scaleFactor, narrowFit), "scale \(view.scaleFactor) must re-fit to \(narrowFit)")
        // Back to the full width: the floor rises with the fit and the
        // page re-fits again.
        window.frame.size.width = Self.canvas.width
        view.frame = window.bounds
        settle(view)
        #expect(near(view.minScaleFactor, view.scaleFactorForSizeToFit))
        #expect(near(view.scaleFactor, view.scaleFactorForSizeToFit))
        // A zoomed-in view re-fits on a resize — PDFKit's `autoScales`
        // behaviour, unchanged by the floor (measured on iOS 26.4: the
        // scale lands on the new fit, below the old floor, so the floor
        // must have followed the fit down first).
        view.scaleFactor = view.scaleFactorForSizeToFit * 2
        window.frame.size.width = 300
        view.frame = window.bounds
        settle(view)
        #expect(near(view.scaleFactor, narrowFit), "a resize re-fits the page (read \(view.scaleFactor) vs \(narrowFit))")
        #expect(near(view.minScaleFactor, narrowFit), "floor \(view.minScaleFactor) vs narrow fit \(narrowFit)")
    }

    @Test("the floor follows the current page's size in single-page mode")
    func floorTracksThePageSize() {
        let (view, _) = makeView(pageSizes: [Self.letter, Self.landscapeLetter])
        let portraitFit = view.scaleFactorForSizeToFit
        guard let landscape = view.document?.page(at: 1) else {
            Issue.record("the two-page fixture lost its second page")
            return
        }
        view.go(to: landscape)
        settle(view)
        let landscapeFit = view.scaleFactorForSizeToFit
        #expect(landscapeFit < portraitFit * 0.9, "a landscape page fits smaller on a portrait canvas (read \(landscapeFit) vs \(portraitFit))")
        #expect(near(view.minScaleFactor, landscapeFit), "floor \(view.minScaleFactor) vs landscape fit \(landscapeFit)")
        #expect(near(view.scaleFactor, landscapeFit), "scale \(view.scaleFactor) vs landscape fit \(landscapeFit)")
        view.scaleFactor = landscapeFit * 0.5
        #expect(near(view.scaleFactor, landscapeFit))
    }

    @Test("continuous mode (the redacted preview) floors at fit width")
    func continuousModeFloorsAtFitWidth() {
        let (view, _) = makeView(displayMode: .singlePageContinuous)
        let fit = view.scaleFactorForSizeToFit
        #expect(fit > 0.3 && fit < 1.0)
        #expect(near(view.minScaleFactor, fit), "floor \(view.minScaleFactor) vs fit width \(fit)")
        view.scaleFactor = fit * 0.5
        #expect(near(view.scaleFactor, fit), "scale \(view.scaleFactor) after a 0.5× request vs fit width \(fit)")
    }

    @Test("a double tap returns a zoomed-in page to fit")
    func doubleTapReturnsToFit() {
        let (view, _) = makeView()
        let fit = view.scaleFactorForSizeToFit
        view.scaleFactor = fit * 2
        #expect(near(view.scaleFactor, fit * 2))
        let doubleTaps = (view.gestureRecognizers ?? []).compactMap { $0 as? UITapGestureRecognizer }
            .filter { $0.numberOfTapsRequired == 2 && $0.name == FitFlooredPDFView.returnToFitGestureName }
        #expect(doubleTaps.count == 1, "the view carries one double-tap-to-fit recognizer")
        #expect(doubleTaps.first?.cancelsTouchesInView == false, "region taps underneath still land")
        view.returnToFit()
        #expect(near(view.scaleFactor, fit), "scale \(view.scaleFactor) after a double tap vs fit \(fit)")
    }

    // MARK: - One finger draws, two fingers scroll

    private static func scrollViews(in view: UIView) -> [UIScrollView] {
        view.subviews.flatMap { sub -> [UIScrollView] in
            ((sub as? UIScrollView).map { [$0] } ?? []) + scrollViews(in: sub)
        }
    }

    @Test("With the Rectangle tool on, PDFKit's scroll pan needs two fingers, wherever PDFKit nests its scroll view")
    func drawModeScrollNeedsTwoFingers() throws {
        let (view, _) = makeView()
        let coordinator = PDFViewCoordinator()
        coordinator.pdfView = view
        let pans = Self.scrollViews(in: view).map(\.panGestureRecognizer)
        try #require(!pans.isEmpty, "PDFKit's view carries a scroll view")
        coordinator.updateDrawingMode(true, isDrawing: true)
        #expect(pans.contains { $0.minimumNumberOfTouches == 2 }, "one finger draws")
        coordinator.updateDrawingMode(true, isDrawing: false)
        #expect(pans.allSatisfy { $0.minimumNumberOfTouches == 1 }, "the tool off, one finger scrolls again")
        withExtendedLifetime(coordinator) {}
    }

    @Test("A one-finger touch the overlay claims never scrolls; a touch on empty page scrolls with one finger; the pinch is untouched")
    func claimedTouchNeedsTwoFingersToScroll() throws {
        let (view, _) = makeView()
        let state = RedactionState()
        let region = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.2, y: 0.5, width: 0.3, height: 0.1), source: .manual)
        state.addRegion(region, page: 0, undoManager: nil)
        let coordinator = PDFViewCoordinator()
        coordinator.redactionState = state
        coordinator.pdfView = view
        let page = try #require(view.document?.page(at: 0))
        let overlay = try #require(coordinator.pdfView(view, overlayViewFor: page) as? RedactionOverlayView)
        overlay.frame = CGRect(origin: .zero, size: Self.letter)
        coordinator.updateDrawingMode(true, isDrawing: false)
        let scrolls = Self.scrollViews(in: view)
        try #require(!scrolls.isEmpty)
        let box = overlay.pdfNormalizedToOverlay(region.normalizedRect)

        #expect(overlay.hitTest(CGPoint(x: box.midX, y: box.midY), with: nil) === overlay, "the overlay claims a touch on a region")
        #expect(scrolls.contains { $0.panGestureRecognizer.minimumNumberOfTouches == 2 }, "from that touch-down one finger does not scroll")
        #expect(scrolls.allSatisfy { $0.pinchGestureRecognizer?.isEnabled ?? true }, "the pinch is untouched")

        #expect(overlay.hitTest(CGPoint(x: 20, y: 20), with: nil) == nil, "empty page is PDFKit's")
        #expect(scrolls.allSatisfy { $0.panGestureRecognizer.minimumNumberOfTouches == 1 }, "a touch on empty page scrolls with one finger")
        withExtendedLifetime((coordinator, overlay)) {}
    }

    @Test("The double tap is for empty page: it refuses a touch the canvas overlay claims and takes one on the page")
    func doubleTapRefusesTheOverlaysTouches() throws {
        let (view, _) = makeView()
        let doubleTap = try #require((view.gestureRecognizers ?? []).first { $0.name == FitFlooredPDFView.returnToFitGestureName })
        let overlay = RedactionOverlayView(frame: CGRect(origin: .zero, size: Self.letter))
        overlay.geometry = .testUnturned
        func receives(_ touchView: UIView) -> Bool {
            doubleTap.delegate?.gestureRecognizer?(doubleTap, shouldReceive: StubTouch(location: .zero, view: touchView)) ?? true
        }
        #expect(receives(overlay) == false, "a region, a handle, a draw or an Add to Selection touch is never a double tap")
        #expect(receives(view), "a touch on the page is")
        view.scaleFactor = view.scaleFactorForSizeToFit * 2
        view.returnToFit()
        settle(view)
        #expect(near(view.scaleFactor, view.scaleFactorForSizeToFit), "the double tap ends at fit")
    }
}
