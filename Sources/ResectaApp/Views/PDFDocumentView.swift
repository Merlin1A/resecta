import SwiftUI
import PDFKit
import RedactionEngine

// PDFView wrapped in UIViewRepresentable.
// Coordinator serves as PDFPageOverlayViewProvider.
// Opaque background — no glass interference with PDF color accuracy.

struct PDFDocumentView: UIViewRepresentable {
    @Environment(DocumentState.self) private var documentState
    @Environment(RedactionState.self) private var redactionState
    @Environment(SettingsState.self) private var settingsState
    /// Read for its quality cap, which a drawn page's kept plan reads.
    @Environment(PipelineCoordinator.self) private var pipelineCoordinator
    @Environment(ToastQueueManager.self) private var toastManager

    /// Whether any drawing tool is active. Controls new-region creation.
    var isDrawingMode: Bool

    /// Which shape the active drawing tool produces (the rectangle).
    /// Ignored when `isDrawingMode == false`.
    var activeShapeTool: RedactionOverlayView.ShapeTool = .rectangle

    /// iPhone "Select More" toolbar toggle. While on, a tap on a
    /// region adds to selection instead of replacing it. iPad Shift+tap
    /// continues to work whether the toggle is on or off.
    var isMultiSelectActive: Bool

    /// The selection bar's frame at the bottom of the canvas, in this
    /// view's points; nil while the bar does not hold the slot.
    var selectionBarFrame: CGRect? = nil
    /// Hears the bar's place (true: the top), decided after the update.
    var onSelectionBarPlace: (@MainActor (Bool) -> Void)? = nil

    // `shouldRectScroll` and `readabilityTargetScale` — the framing math
    // — live in `CanvasFraming.swift` beside the centring point.

    func makeCoordinator() -> PDFViewCoordinator {
        let coordinator = PDFViewCoordinator()
        coordinator.documentState = documentState
        coordinator.redactionState = redactionState
        coordinator.settingsState = settingsState
        coordinator.toastManager = toastManager
        return coordinator
    }

    func makeUIView(context: Context) -> FitFlooredPDFView {
        let pdfView = FitFlooredPDFView()
        // Opaque background prevents glass bleed-through
        pdfView.backgroundColor = .systemGroupedBackground
        // The zoom floor rides the subclass — a pinch out stops at
        // this page's fit size (see `FitFlooredPDFView`).
        pdfView.autoScales = true
        pdfView.displayMode = .singlePage
        // Enable touch routing to overlay views
        pdfView.isInMarkupMode = true

        // Set overlay provider BEFORE assigning document
        pdfView.pageOverlayViewProvider = context.coordinator
        // Link policy BEFORE assigning document: the coordinator is the
        // delegate whose link hook does nothing, so a tap on a link
        // annotation in the document opens nothing. The assignment goes
        // through the coordinator, which turns the document's data
        // detectors off (see `PDFViewCoordinator.assign(_:to:)`).
        context.coordinator.applyLinkPolicy(to: pdfView)

        context.coordinator.assign(documentState.sourceDocument, to: pdfView)

        // Navigate to current page
        if let doc = pdfView.document,
           let page = doc.page(at: documentState.currentPageIndex) {
            pdfView.go(to: page)
        }

        context.coordinator.setupObservers(for: pdfView)
        // A tap on the page outside the overlays' own touches: the
        // coordinator decides whether it clears the selection.
        pdfView.onSingleTap = { [weak coordinator = context.coordinator, weak pdfView] point in
            guard let pdfView else { return }
            coordinator?.handleCanvasTap(at: point, in: pdfView)
        }
        // After each layout the band's page frames may have moved; the
        // coordinator publishes them only while a notice wants them.
        pdfView.onLayout = { [weak coordinator = context.coordinator] in
            coordinator?.requestPageFramePublish()
        }
        return pdfView
    }

    /// A shown-frame normalized rect (a region's) in `page`'s own space, for
    /// scrolling to it, through the page's geometry: the page's bounds are
    /// the stored page, so the rect is turned back first.
    static func pageRect(forShown normalized: CGRect, on page: PDFPage, box: PDFDisplayBox) -> CGRect {
        RunRecord.PageGeometry(page: page, box: box).pageRect(share: normalized)
    }

    /// Consumes one scroll target: frames it (`.readability`) or scrolls to
    /// it, clearing the armed framing first, so a plain step never leaves an
    /// earlier framing to be re-applied. Returns the token it handled;
    /// `updateUIView` keeps it in the coordinator's
    /// `lastHandledCanvasScrollToken`. A target already handled is left.
    static func consumeCanvasScrollTarget(
        _ target: DocumentState.CanvasScrollTarget, in pdfView: FitFlooredPDFView, lastHandledToken: UUID?
    ) -> UUID? {
        guard lastHandledToken != target.token else { return lastHandledToken }
        // `.readability` normalizes the scale to the readability target
        // FIRST (in or out, never below the zoom floor), then positions the
        // rect per the request's anchor: `.visible` rect-scrolls through the
        // same `shouldRectScroll` gate below; `.center` (the walk) centres
        // it in the visible canvas, instant, no animation.
        // `.working` takes the same branch with its own scale (the box
        // framed for a finger to resize it), and the intent rides with the
        // armed target, so the re-assert keeps it.
        if target.zoom == .readability || target.zoom == .working,
           let page = pdfView.document?.page(at: target.pageIndex) {
            pdfView.frameForReadability(
                share: target.normalizedRect,
                geometry: RunRecord.PageGeometry(page: page, box: pdfView.displayBox),
                on: page, anchor: target.anchor, zoom: target.zoom)
            return target.token
        }
        pdfView.clearReadabilityFraming()
        // `.fit` (the box walk's Done): the page at its fit scale. The armed
        // framing is already cleared above, so the card's leaving does not
        // re-apply the last box's framing.
        if target.zoom == .fit {
            if let page = pdfView.document?.page(at: target.pageIndex) {
                pdfView.frameToFit(on: page)
            }
            return target.token
        }
        if let page = pdfView.document?.page(at: target.pageIndex),
           Self.shouldRectScroll(scaleFactor: pdfView.scaleFactor, fitScaleFactor: pdfView.scaleFactorForSizeToFit) {
            let geometry = RunRecord.PageGeometry(page: page, box: pdfView.displayBox)
            pdfView.go(to: geometry.pageRect(share: target.normalizedRect), on: page)
        }
        return target.token
    }

    func updateUIView(_ pdfView: FitFlooredPDFView, context: Context) {
        let coordinator = context.coordinator

        // The document closed (Home, Close, Start Over): it leaves this view
        // on the next main-actor turn, never inside this update (see
        // `releaseAfterUpdate(from:)`). Nothing below has a document to sync.
        if documentState.sourceDocument == nil, pdfView.document != nil {
            coordinator.releaseAfterUpdate(from: pdfView)
            return
        }

        // Update document if changed (new import). Through the
        // coordinator so the new document's data detectors are off.
        if pdfView.document !== documentState.sourceDocument {
            coordinator.assign(documentState.sourceDocument, to: pdfView)
        }

        // Sync page navigation — avoid re-navigation if already on correct page
        if let doc = pdfView.document,
           let targetPage = doc.page(at: documentState.currentPageIndex),
           pdfView.currentPage != targetPage {
            pdfView.goKeepingZoom(to: targetPage)
        }

        // Rect-level scroll-to-match. Consume the pending target
        // exactly once (token guard on the coordinator — no state
        // write during the update pass), and only when the view is
        // zoomed past fit: at fit scale the whole page is visible,
        // page-granular navigation suffices, and an unconditional
        // `go(to:on:)` would zoom unexpectedly. The rect converts at the
        // consumer through the page's geometry (`RunRecord.PageGeometry`),
        // whose page map is the engine's canonical
        // `normalizedToPDFPageCoordinates` on the rect turned back to the
        // stored page: the page's bounds are the stored page.
        var framedThisPass = false
        if let target = documentState.pendingCanvasScrollTarget {
            let handled = Self.consumeCanvasScrollTarget(
                target, in: pdfView, lastHandledToken: coordinator.lastHandledCanvasScrollToken)
            if handled != coordinator.lastHandledCanvasScrollToken {
                coordinator.lastHandledCanvasScrollToken = handled
                framedThisPass = true
                // Published on the next turn, not during this update pass,
                // once the framing above has returned and the page-change
                // notices it caused have been delivered. The request is let
                // go then, unless a newer one has replaced it: a canvas built
                // again (Keep editing, the next document) starts with no
                // record of what this one handled, so it would use it again.
                let documentState = documentState
                Task { @MainActor in
                    documentState.lastConsumedCanvasScrollToken = handled
                    if documentState.pendingCanvasScrollTarget?.token == handled {
                        documentState.pendingCanvasScrollTarget = nil
                    }
                }
            }
        }

        // VoiceOver label for the document editor
        pdfView.accessibilityLabel = "Document editor, page \(documentState.currentPageIndex + 1) of \(documentState.pageCount)"

        // Propagate state to coordinator
        coordinator.redactionState = redactionState
        coordinator.settingsState = settingsState
        coordinator.qualityCap = pipelineCoordinator.dpiCap
        coordinator.chosenQuality = settingsState.exportDPI
        coordinator.switchOn = settingsState.boxesAcrossColumn
        coordinator.fillColor = settingsState.fillColor
        // A run refused for a plan the preview had not drawn: draw it again.
        if coordinator.lastHandledPlanRedrawRequest != documentState.planRedrawRequest {
            coordinator.lastHandledPlanRedrawRequest = documentState.planRedrawRequest
            coordinator.drawThePlanAgain()
        }
        coordinator.toastManager = toastManager
        let isEditing = documentState.phaseKind == .editing
        coordinator.updateDrawingMode(isEditing, isDrawing: isEditing && isDrawingMode)
        // Propagate the active shape tool. Reset to .rectangle when
        // drawing is off so the overlay does not retain a stale tool
        // after the toolbar tool deactivates.
        coordinator.updateActiveShapeTool(
            isEditing && isDrawingMode ? activeShapeTool : .rectangle
        )
        // Propagate "Select More" toggle state to overlays.
        coordinator.updateMultiSelectMode(isEditing && isMultiSelectActive)

        // Refresh overlays only when regions or selection actually changed
        coordinator.refreshAllOverlaysIfNeeded()

        // The band's page frames: read here so the turn to wanted publishes
        // once without waiting for the page to move. Nothing while no
        // notice wants them.
        if documentState.canvasPageFramesWanted {
            coordinator.requestPageFramePublish()
        }
        // The selection bar's place, from the boxes as now drawn.
        coordinator.selectionBarFrame = isEditing ? selectionBarFrame : nil
        coordinator.onSelectionBarPlace = onSelectionBarPlace
        coordinator.keepSelectionClearOfBar(in: pdfView, framedThisPass: framedThisPass)
    }
}

// MARK: - Zoom floor

/// The app's `PDFView`: pinching out stops at the page's fit size.
///
/// PDFKit's own floor (`minScaleFactor`) sits far below fit, so a pinch
/// can shrink the page into the canvas background. `autoScales` only
/// picks the fit scale on load and on resize; the pinch range is governed
/// by `minScaleFactor` / `maxScaleFactor` (PDFView.h). This subclass pins
/// the floor to `scaleFactorForSizeToFit` — best fit in `.singlePage`,
/// fit width in the continuous modes — after every layout and page
/// change, so it follows the canvas bounds (the page bar and the parked
/// search sheet change them) and the current page's size. The ceiling,
/// `maxScaleFactor`, is set with it to `CanvasZoom.ceilingMultiple` × fit,
/// so it moves when the floor moves. Pinching past the
/// floor keeps the scroll view's rubber band; nothing here runs mid
/// gesture because the fit does not move while the bounds hold still.
final class FitFlooredPDFView: PDFView {

    /// Relative tolerance for "the floor already matches fit" — narrower
    /// than `PDFDocumentView.shouldRectScroll`'s 1% because a real fit
    /// change must never be mistaken for float noise.
    static let floorTolerance: CGFloat = 0.001

    /// Set once the floor has been applied to a laid-out view. A later
    /// page change re-fits only a view that sat at the old floor (a
    /// zoomed-in view keeps its zoom, floor permitting); a resize still
    /// re-fits through `autoScales`, as it did before the floor.
    private var floorApplied = false

    // nonisolated(unsafe): written once in init (main), read once in
    // deinit (nonisolated) — the `PDFViewCoordinator` observer pattern.
    private nonisolated(unsafe) var pageChangeObserver: Any?

    override init(frame: CGRect) {
        super.init(frame: frame)
        observePageChanges()
        addTapGestures()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        observePageChanges()
        addTapGestures()
    }

    deinit {
        if let o = pageChangeObserver { NotificationCenter.default.removeObserver(o) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        applyFitFloor()
        reassertReadabilityFramingIfNeeded()
        onLayout?()
    }

    #if DEBUG
    /// Under `--canvasReadOut` only, the read-out a screen test measures the
    /// page's place on screen by (`FitFlooredPDFView+ReadOut.swift`);
    /// otherwise the view's own value.
    override var accessibilityValue: String? {
        get { Self.readOutIsOn ? readOut() : super.accessibilityValue }
        set { super.accessibilityValue = newValue }
    }
    #endif


    // MARK: - Edit menu

    /// The page text is never copied, cut, selected or handed to a system
    /// text service from the canvas: the view answers no to the edit
    /// actions and builds its menu without the edit, look-up, learn and
    /// share groups. Markup mode already keeps PDFKit's own selection off;
    /// this closes the keyboard shortcuts and the menu as well.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if Self.suppressedEditActions.contains(action) { return false }
        return super.canPerformAction(action, withSender: sender)
    }

    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        for identifier in Self.suppressedMenus { builder.remove(menu: identifier) }
    }

    static let suppressedEditActions: Set<Selector> = [
        #selector(UIResponderStandardEditActions.copy(_:)),
        #selector(UIResponderStandardEditActions.cut(_:)),
        #selector(UIResponderStandardEditActions.paste(_:)),
        #selector(UIResponderStandardEditActions.select(_:)),
        #selector(UIResponderStandardEditActions.selectAll(_:)),
    ]

    static let suppressedMenus: [UIMenu.Identifier] = [.standardEdit, .lookup, .learn, .share]

    // MARK: - Readability framing

    /// The re-assert store. PDFKit with `autoScales` re-fits even a
    /// zoomed-in view when the canvas bounds change
    /// (`CanvasZoomFloorTests.floorTracksACanvasResize` pins it), and a
    /// walk step moves the bounds AFTER the consumption in
    /// `updateUIView`: the park shrinks the canvas by the compact inset
    /// (animated, so over several layout passes), and the page bar
    /// steps aside in the same step. A framing applied once against the
    /// bounds at consumption is thrown away or lands off-centre.
    /// Contract: every consumed scroll request replaces this store or
    /// clears it: `.readability` and `.working` replace it, the intent with
    /// it; every other request, `.fit` and `.none` among them, clears it
    /// through `clearReadabilityFraming()`;
    /// `layoutSubviews`, after `applyFitFloor()`, re-applies the framing
    /// on every pass whose bounds differ from the last applied ones,
    /// until the bounds settle — bounded by `reassertPassCap` passes and
    /// `reassertWindow` seconds per request token, after which the store
    /// expires (a later bounds change, e.g. the sheet expanding, must
    /// not re-frame a stale target). A tap with stable bounds applies
    /// once at consumption and the store expires unused.
    private struct ReadabilityFramingTarget {
        let page: PDFPage
        let share: CGRect
        let geometry: RunRecord.PageGeometry
        let anchor: DocumentState.CanvasScrollAnchor
        let zoom: DocumentState.CanvasZoomIntent
        let armedAt: TimeInterval
        var lastAppliedBounds: CGRect
        var passes: Int
    }

    /// The most layout passes one request token may re-apply over.
    static let reassertPassCap = 40
    /// The longest a request token stays armed after consumption.
    static let reassertWindow: TimeInterval = 0.8

    private var pendingReadabilityFraming: ReadabilityFramingTarget?

    /// Consume a framed scroll target (`.readability`, or `.working` for
    /// the box walk): normalize + position now, and arm the post-layout
    /// re-assert with the same intent.
    func frameForReadability(
        share: CGRect, geometry: RunRecord.PageGeometry, on page: PDFPage,
        anchor: DocumentState.CanvasScrollAnchor,
        zoom: DocumentState.CanvasZoomIntent = .readability
    ) {
        applyReadabilityFraming(share: share, geometry: geometry, on: page, anchor: anchor, zoom: zoom)
        pendingReadabilityFraming = ReadabilityFramingTarget(
            page: page, share: share, geometry: geometry, anchor: anchor, zoom: zoom,
            armedAt: CACurrentMediaTime(), lastAppliedBounds: bounds, passes: 0
        )
    }

    /// Consume a `.fit` scroll target (the armed framing is already
    /// cleared by the scroll block): show the page, write the fit scale
    /// now, and keep PDFKit's resize re-fit on. The fit is read after the
    /// page change: in single-page mode each page fits on its own.
    func frameToFit(on page: PDFPage) {
        if currentPage != page { go(to: page) }
        let fit = scaleFactorForSizeToFit
        guard fit > 0 else { return }
        scaleFactor = fit
        autoScales = true
    }

    /// For the hosted tests: whether a framing is armed for re-assertion.
    var framingIsArmed: Bool { pendingReadabilityFraming != nil }

    /// Drops the armed framing: a scroll target that is not framed for
    /// readability replaces it, so a later layout pass does not re-apply it.
    func clearReadabilityFraming() {
        pendingReadabilityFraming = nil
    }

    private func reassertReadabilityFramingIfNeeded() {
        guard var pending = pendingReadabilityFraming else { return }
        guard CACurrentMediaTime() - pending.armedAt <= Self.reassertWindow,
              pending.passes < Self.reassertPassCap
        else {
            pendingReadabilityFraming = nil
            return
        }
        guard pending.lastAppliedBounds != bounds else { return }
        pending.lastAppliedBounds = bounds
        pending.passes += 1
        pendingReadabilityFraming = pending
        applyReadabilityFraming(
            share: pending.share, geometry: pending.geometry, on: pending.page, anchor: pending.anchor,
            zoom: pending.zoom)
    }

    /// Write the computed scale up or down when it differs meaningfully
    /// from the current one — the zoom floor rules out below-fit; a
    /// page-wide item from a pinched state returns to fit by design.
    /// Then position: `.visible` rect-scrolls through the existing
    /// `shouldRectScroll` gate (at fit it self-refuses and the page
    /// write alone suffices — exactly the prior behaviour); `.center`
    /// centres the rect in the visible canvas at whatever scale the
    /// rule settled on (at fit the page is smaller than the viewport
    /// and PDFKit centres the page itself).
    private func applyReadabilityFraming(
        share: CGRect, geometry: RunRecord.PageGeometry, on page: PDFPage,
        anchor: DocumentState.CanvasScrollAnchor,
        zoom: DocumentState.CanvasZoomIntent
    ) {
        let rectInPage = geometry.pageRect(share: share)
        let fit = scaleFactorForSizeToFit
        // The zoom reads the box as the reader sees it: on a turned page
        // the page rectangle's sides are swapped against the page as shown.
        // `.working` frames it for a finger to resize, every other intent
        // that reaches here for reading.
        let scale = zoom == .working
            ? PDFDocumentView.workingTargetScale
            : PDFDocumentView.readabilityTargetScale
        if let target = scale(geometry.displayedRect(share: share), bounds.size, fit, maxScaleFactor),
           abs(target - scaleFactor) > ReadabilityZoom.scaleEpsilon * fit {
            scaleFactor = target
        }
        switch anchor {
        case .visible:
            guard PDFDocumentView.shouldRectScroll(
                scaleFactor: scaleFactor, fitScaleFactor: scaleFactorForSizeToFit
            ) else { return }
            // The 8-pt page-unit pad keeps the selection ring off the viewport edge.
            let padded = rectInPage
                .insetBy(dx: -8, dy: -8)
                .intersection(geometry.cropBox)
            guard !padded.isNull else { return }
            go(to: padded, on: page)
        case .center:
            centre(share: share, geometry: geometry, on: page)
        }
    }

    /// Centre the box in the visible canvas at the current scale:
    /// ONE `PDFDestination` covers the page change and the position
    /// (the point is the visible area's top-left, worked out in the page
    /// as shown and clamped to it by `centeringDestinationPoint`, then
    /// carried into the page's own space by the geometry). Instant; the
    /// re-assert store above rides the parked inset's animation.
    private func centre(share: CGRect, geometry: RunRecord.PageGeometry, on page: PDFPage) {
        guard scaleFactor > 0, bounds.width > 0, bounds.height > 0 else { return }
        if #available(iOS 27, *), let scrollView {
            centreByScrolling(geometry.pageRect(share: share), on: page, in: scrollView)
            return
        }
        let point = PDFDocumentView.centeringDestinationPoint(
            rectInPage: geometry.displayedRect(share: share),
            visibleSizeInPage: CGSize(
                width: bounds.width / scaleFactor,
                height: bounds.height / scaleFactor),
            pageBounds: CGRect(origin: .zero, size: geometry.displayedSize)
        )
        go(to: PDFDestination(page: page, at: geometry.pagePoint(displayed: point)))
    }

    /// iOS 27's `go(to:)` refits the page, undoing the scale just written,
    /// so there the page change keeps the scale and the rect is centred by
    /// moving PDFKit's scroll view, clamped to its content.
    /// Without that scroll view (a PDFKit change), the destination path
    /// above stands.
    private func centreByScrolling(_ rectInPage: CGRect, on page: PDFPage, in scrollView: UIScrollView) {
        if currentPage != page { goKeepingZoom(to: page) }
        layoutIfNeeded()
        let rect = convert(rectInPage, from: page)
        var offset = scrollView.contentOffset
        offset.x += rect.midX - bounds.midX
        offset.y += rect.midY - bounds.midY
        scrollView.setContentOffset(Self.clampedOffset(offset, in: scrollView), animated: false)
    }

    /// PDFKit's scroll view: a direct child on iOS 26 and 27.
    private var scrollView: UIScrollView? {
        subviews.first { $0 is UIScrollView } as? UIScrollView
    }

    /// `offset` kept inside the scroll view's content and insets.
    static func clampedOffset(_ offset: CGPoint, in scrollView: UIScrollView) -> CGPoint {
        let inset = scrollView.adjustedContentInset
        let maxX = max(-inset.left, scrollView.contentSize.width - scrollView.bounds.width + inset.right)
        let maxY = max(-inset.top, scrollView.contentSize.height - scrollView.bounds.height + inset.bottom)
        return CGPoint(x: min(max(offset.x, -inset.left), maxX),
                       y: min(max(offset.y, -inset.top), maxY))
    }

    /// Go to `page` at the current zoom. iOS 27's `go(to:)` refits a
    /// zoomed-in page, so there a zoomed move puts the scale and the scroll
    /// position back after it, as earlier iOS keeps them. At fit, and on
    /// earlier iOS, it is `go(to:)` alone.
    func goKeepingZoom(to page: PDFPage) {
        let fit = scaleFactorForSizeToFit
        let scale = scaleFactor
        let offset = scrollView?.contentOffset
        go(to: page)
        guard #available(iOS 27, *), fit > 0, scale > fit * (1 + Self.floorTolerance),
              abs(scaleFactor - scale) > ReadabilityZoom.scaleEpsilon * fit
        else { return }
        scaleFactor = scale
        layoutIfNeeded()
        if let scrollView, let offset {
            scrollView.setContentOffset(Self.clampedOffset(offset, in: scrollView), animated: false)
        }
    }

    static let returnToFitGestureName = "returnToFit"
    static let clearSelectionTapName = "clearSelectionTap"

    /// The canvas's single tap, in this view's coordinates. The editor's
    /// coordinator decides whether it clears the region selection.
    var onSingleTap: (@MainActor (CGPoint) -> Void)?

    /// Called at the end of each layout pass, after the fit floor.
    var onLayout: (@MainActor () -> Void)?

    /// Return a zoomed-in page to the fit scale, animated — the double
    /// tap's action. At fit it does nothing.
    @objc func returnToFit() {
        let fit = scaleFactorForSizeToFit
        guard fit > 0, scaleFactor > fit * (1 + Self.floorTolerance) else { return }
        UIView.animate(withDuration: 0.25) { self.scaleFactor = fit }
    }

    /// The double tap's delegate. A recognizer holds its delegate weakly,
    /// so the view keeps it.
    private let returnToFitDelegate = ReturnToFitTapDelegate()

    /// The double tap returns to fit, only on empty page (its own delegate
    /// decides); the single tap waits for it to fail. Neither cancels
    /// nor delays the touches beneath it, so a tap on a region still
    /// reaches the overlay.
    private func addTapGestures() {
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(returnToFit))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.cancelsTouchesInView = false
        doubleTap.delaysTouchesEnded = false
        doubleTap.name = Self.returnToFitGestureName
        doubleTap.delegate = returnToFitDelegate
        addGestureRecognizer(doubleTap)

        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap(_:)))
        singleTap.cancelsTouchesInView = false
        singleTap.delaysTouchesEnded = false
        singleTap.name = Self.clearSelectionTapName
        singleTap.require(toFail: doubleTap)
        addGestureRecognizer(singleTap)
    }

    @objc private func handleSingleTap(_ recognizer: UITapGestureRecognizer) {
        onSingleTap?(recognizer.location(in: self))
    }

    /// Pin `minScaleFactor` to the current fit scale. A no-op while the
    /// fit is unchanged, which is every layout pass a pinch triggers.
    /// Either limit off the fit starts the pass: when the canvas narrows,
    /// PDFKit's own re-fit lowers `minScaleFactor` to the new fit before
    /// this runs (measured on iOS 26.4), so the floor alone would read as
    /// done and leave the ceiling at the wider fit's.
    func applyFitFloor() {
        guard document != nil, bounds.width > 0, bounds.height > 0 else { return }
        let fit = scaleFactorForSizeToFit
        guard fit > 0 else { return }
        let previousFloor = minScaleFactor
        let ceiling = CanvasZoom.ceilingMultiple * fit
        guard abs(previousFloor - fit) > fit * Self.floorTolerance
            || abs(maxScaleFactor - ceiling) > ceiling * Self.floorTolerance else { return }
        let satAtFloor = floorApplied
            && scaleFactor <= previousFloor * (1 + Self.floorTolerance)
        minScaleFactor = fit
        // The ceiling moves with the floor, before the lines below put
        // `autoScales` right for both setters.
        maxScaleFactor = ceiling
        // The setters above turn `autoScales` off (PDFView.h); keep
        // PDFKit's own resize re-fit alongside the floor. iOS 27 refits a
        // zoomed-in page the moment `autoScales` turns on, even when only
        // the canvas height moved (the search sheet), which earlier iOS
        // does not; so there such a page keeps its zoom and `autoScales`
        // stays off. A width change still re-fits, as on earlier iOS.
        let widthChanged = abs(bounds.width - floorWidth) > 0.5
        if !Self.keepsZoomOnFloorMove(floorApplied: floorApplied, satAtFloor: satAtFloor,
                                      widthChanged: widthChanged, scale: scaleFactor, fit: fit) {
            autoScales = true
        }
        if !floorApplied || satAtFloor || scaleFactor < fit {
            scaleFactor = fit
        }
        // A view zoomed past a ceiling the fit just lowered comes down to it.
        if scaleFactor > maxScaleFactor {
            scaleFactor = maxScaleFactor
        }
        floorApplied = true
        floorWidth = bounds.width
    }

    /// The canvas width at the last floor move.
    private var floorWidth: CGFloat = 0

    /// Whether a floor move leaves a zoomed-in page alone: on iOS 27 only,
    /// when only the height moved and the page sits above the new fit, not
    /// at the old floor.
    static func keepsZoomOnFloorMove(floorApplied: Bool, satAtFloor: Bool, widthChanged: Bool,
                                     scale: CGFloat, fit: CGFloat) -> Bool {
        guard #available(iOS 27, *) else { return false }
        return floorApplied && !satAtFloor && !widthChanged && scale > fit * (1 + floorTolerance)
    }

    /// `.singlePage` fits each page on its own, so a differently sized
    /// page moves the floor. Same isolation bridge as
    /// `PDFViewCoordinator.setupObservers`.
    private func observePageChanges() {
        pageChangeObserver = NotificationCenter.default.addObserver(
            forName: .PDFViewPageChanged,
            object: self,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applyFitFloor()
            }
        }
    }
}

extension FitFlooredPDFView {
    /// VoiceOver reaches the canvas's regions. Each page's overlay builds
    /// one element per region, but the page view PDFKit hosts the overlay
    /// in serves none of them; this view serves its own content (PDFKit's
    /// answer, else its subviews) followed by the overlays it hosts.
    override var accessibilityElements: [Any]? {
        get { (super.accessibilityElements ?? subviews) + Self.regionOverlays(in: self) }
        set { super.accessibilityElements = newValue }
    }

    private static func regionOverlays(in view: UIView) -> [RedactionOverlayView] {
        view.subviews.flatMap { ($0 as? RedactionOverlayView).map { [$0] } ?? regionOverlays(in: $0) }
    }
}

/// The return-to-fit double tap's delegate: a touch the canvas overlay
/// claims (a region, a handle, every draw and Add to Selection touch) is
/// never a double tap; a touch on the page is. It is its own object so the
/// PDF view implements no gesture delegate method: PDFKit's recognizers
/// keep PDFKit's own delegate handling, whichever methods PDFView
/// implements on the running iOS.
final class ReturnToFitTapDelegate: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !(touch.view is RedactionOverlayView)
    }
}
