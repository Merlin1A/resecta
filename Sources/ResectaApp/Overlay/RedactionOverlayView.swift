import UIKit
import SwiftUI
import PDFKit
import RedactionEngine

// Custom UIView overlay for redaction drawing.
// NOT PKCanvasView (blur bug FB13286723).

/// Custom overlay placed on each visible PDF page by PDFPageOverlayViewProvider.
/// Handles drawing new regions, selecting existing ones, and resizing via handles.
/// Coordinates are stored in normalized PDF space (0–1, bottom-left origin).
class RedactionOverlayView: UIView {

    var pageIndex: Int = 0
    /// The page's geometry (its crop box, with its origin, and its
    /// `/Rotate`), set when PDFKit asks for this overlay; the app never
    /// turns a page, so it holds for the overlay's life. The default has
    /// no crop and refuses: an overlay no page made maps nothing and
    /// begins no gesture (`noGeometry`).
    var geometry = RunRecord.PageGeometry(cropBox: .zero, rotation: 0)
#if DEBUG
    /// Called when a map or a touch meets an overlay with no geometry. A
    /// test may set it to count the refusal instead of trapping.
    static var noGeometry: () -> Void = { assertionFailure("overlay with no page geometry") }
#else
    static func noGeometry() {}
#endif
    /// The page's own size in points (its display box, before the turn),
    /// set when PDFKit asks for this overlay. PDFKit sizes the overlay to
    /// the page rounded to the screen's pixels (A4's 595.276 x 841.89 pt
    /// becomes 595.333 x 842), and on a turned page the rounding falls at
    /// another corner, so the maps never read the bounds: they read the
    /// page's rectangle on the canvas (`pageRectOnCanvas`). Nil for an
    /// overlay no page made: the bounds stand in.
    var pageSize: CGSize?
    /// The page's rectangle in this canvas's points, as PDFKit places it;
    /// kept once read, and read again when the canvas is laid out.
    var cachedPageRectOnCanvas: CGRect?
    weak var coordinator: PDFViewCoordinator?
    /// The rect, in this canvas's points, that the gesture in progress gave
    /// each box it placed: PDFKit reads it at the commit for the box's page
    /// rectangle (`RedactionRegion.drawnPageRect`). Emptied when the gesture
    /// ends.
    var gestureOverlayRects: [UUID: CGRect] = [:]
    /// Each box's page rectangle from before the gesture in progress, so
    /// a cancel puts it back with the box's place.
    var preGestureDrawnPageRects: [UUID: CGRect?] = [:]
    /// Whether the box-place probe has run since PDFKit handed this canvas
    /// its page (`RedactionOverlayView+BoxPlace.swift`).
    var boxPlaceProbed = false

    /// When true, dragging on empty space creates new regions.
    /// When false, only selection and resize are active.
    var isDrawingMode: Bool = false

    /// Shape produced when drawing is active. `.rectangle` (default)
    /// keeps the existing rubber-band drag → rectangle commit path.
    enum ShapeTool: Equatable {
        case rectangle
    }
    var activeShapeTool: ShapeTool = .rectangle

    /// When true, a tap on a region toggles its membership in the
    /// selection rather than replacing the selection. iPhone parity for
    /// the iPad Shift+tap path — both routes converge on
    /// `coordinator?.toggleRegionSelection(_:)`.
    var isMultiSelectActive: Bool = false {  // the handles show only while off
        didSet { if isMultiSelectActive != oldValue { setNeedsDisplay() } }
    }

    var regions: [RedactionRegion] = []
    var selectedIDs: Set<UUID> = []
    /// Search highlights for the current page (drawn underneath regions).
    var searchHighlights: [SearchResult] = []
    /// Transient live-preview rects (normalized PDF coords) for the
    /// current page. Drawn even more lightly than `searchHighlights` so the
    /// transition into committed results is visible.
    var livePreviewRects: [CGRect] = []
    /// The id of the search result the result walk
    /// currently focuses (`SearchState.currentResult`). Drawn as ONE
    /// 2-pt brand-tint ring just outside that highlight's rect; the
    /// highlight fills are untouched, no animation.
    var focusedHighlightID: UUID?
    /// The focused result's pieces on this page that have a box, mapped to
    /// it, and all its pieces here: a selected box stands in for its piece.
    var focusedPieceBoxes: [UUID: UUID] = [:]
    var focusedPieceIDs: Set<UUID> = []
    /// Convenience: the single selected ID when exactly one is selected.
    var selectedID: UUID? { selectedIDs.count == 1 ? selectedIDs.first : nil }
    var cachedAccessibilityElements: [UIAccessibilityElement]?

    /// The "canvas touch in flight" flag that
    /// window-level cancelling pans are required to fail against — see
    /// `CanvasTouchClaimGestureRecognizer` and `reconcileWindowPanDeference()`.
    private let canvasTouchClaim = CanvasTouchClaimGestureRecognizer(target: nil, action: nil)

    /// Window pans already carrying the failure requirement (weak: a
    /// sheet's pan goes away with its presentation).
    private let deferredWindowPans = NSHashTable<UIGestureRecognizer>.weakObjects()

    // MARK: - Drawing State

    var dragOrigin: CGPoint?
    /// Read-only outside the overlay so `RectangleDrawGestureTests` can
    /// observe the rubber band mid-gesture.
    var currentDragRect: CGRect?
    var activeResizeHandle: ResizeHandle?

    // MARK: - Lasso Marquee State

    /// Active rect-marquee (overlay-space points) during a lasso drag.
    /// Parallel to `currentDragRect` so the two paths stay orthogonal —
    /// `currentDragRect` drives the new-region rubber-band path; this
    /// drives the multi-select marquee path. Only ever non-nil while
    /// `isMultiSelectActive == true` AND the touch-down hit empty space.
    var marqueeRect: CGRect?
    /// Origin of an in-progress marquee drag. Distinct from `dragOrigin`
    /// so neither path can clobber the other mid-gesture.
    var marqueeOrigin: CGPoint?

    /// True during active touch-drag operations. When true,
    /// configure(with:selectedID:) is a no-op to prevent mid-drag
    /// state reset from updateUIView.
    var isActivelyDragging: Bool = false

    // MARK: - Move State

    /// True when the user is dragging an existing region to a new position.
    var isDraggingExistingRegion: Bool = false
    /// Offset from touch point to the region's overlay-space origin, preserving
    /// the grab point so the region doesn't jump to center on the finger.
    var dragOffset: CGSize = .zero
    /// Normalized rect captured before a move begins, for cancel restoration.
    var preDragNormalizedRect: CGRect?
    /// Normalized rect captured when a resize begins: the cancel's restore, and the drag's
    /// anchor unless the region takes a first-edit start (`firstEditStarts`).
    var preResizeNormalizedRect: CGRect?
    /// Primary touch reference recorded at touchesBegan. Secondary
    /// touches (e.g., a finger landing during a Pencil drag) are ignored
    /// while a gesture is in flight to prevent corruption of
    /// marquee state. Cleared in resetDragState.
    var primaryTouch: UITouch?
    /// True while a finger is down on this page: the run door reads it
    /// (`PDFViewCoordinator.holdsATouch`).
    var holdsATouch: Bool { primaryTouch != nil }
    /// True when dragging multiple selected regions as a group.
    var isGroupMoving: Bool = false
    /// Pre-drag normalized rects for all regions in the group move, for cancel restoration.
    var preDragGroupRects: [UUID: CGRect] = [:]
    /// Where the touch went down for a move, a group move or a resize: the
    /// start slop and the grab offset read it.
    var dragStartPoint: CGPoint?
    /// True once the finger has travelled past the start slop (`+Move`).
    var hasPassedStartSlop = false
    /// The member the group move's touch landed on.
    var groupMoveTouchedID: UUID?
    /// The region an Add to Selection touch landed on, toggled on lift.
    var pendingToggleID: UUID?
    /// Where each box the gesture edits for the first time starts
    /// (`FirstEdit`), by id, taken once when the drag passes the start slop:
    /// the start the page's plan gives, or the box's own rectangle when it
    /// gives none. The gesture anchors on it; the `pre*` rects above stay
    /// the cancel's restore. A box listed here was anchored to its text when
    /// the drag began, and its copy is not until the drag ends.
    var firstEditStarts: [UUID: CGRect] = [:]
    /// Each box's edited-by-hand mark from before the start slop, by id,
    /// for every box the gesture moves or resizes: the slop marks each copy
    /// edited, as the stored edit at the lift marks each region it edits, and
    /// a cancel or a drag that writes nothing puts each mark back from here.
    var preSlopEditedByHand: [UUID: Bool] = [:]
    /// The boxes the gesture moves or resizes whose edit leaves them
    /// unmarked, taken at the start slop: a picture box whose first edit
    /// took no start (`FirstEdit.marks`). Neither its copy nor, at the lift,
    /// its stored box is marked.
    var unmarkedEdits: Set<UUID> = []
    /// Reads a box's first-edit start. The coordinator sets it to read the
    /// page's plan; with none set, no box has a start.
    var startReader: FirstEdit.StartReader = { _ in nil }

    // MARK: - Snap State

    /// The snap guides: the targets, the active guides the draw pass
    /// strokes, the haptic and the announcement (`SnapGuideEngine`).
    let snapEngine = SnapGuideEngine()

    // MARK: - Finger Scale

    /// Test override for the zoom scale used by
    /// `fingerScale` — i.e. every finger tolerance in the overlay. The
    /// production path walks the view hierarchy looking for a `PDFView`;
    /// tests synthesise the overlay without a parent and pin the zoom
    /// directly here. Default `nil` so production falls through to
    /// `currentZoomScale()`.
    var snapZoomScaleOverride: CGFloat?

    /// Screen points → overlay units. Finger tolerances
    /// (drag-start gate, commit floor, resize floor, region hit inset,
    /// handle boxes, snap proximity) are specified in
    /// SCREEN points; the overlay's space is the page's unscaled bounds
    /// (PDFKit zooms the container), so a tolerance in overlay units is
    /// the screen tolerance × 1/zoom. Document geometry (the page-margin
    /// inset) is deliberately NOT scaled.
    var fingerScale: CGFloat {
        1 / max(snapZoomScaleOverride ?? currentZoomScale(), 0.01)
    }

    // MARK: - Redraw on a zoom

    /// The top canvas's passes, counted for the hosted tests of the redraw
    /// on a zoom (the boxes' passes are `boxLayers.boxPassCount`).
    var drawPassCount = 0
    /// The zoom's redraw requests, counted for the same tests: marking is
    /// idempotent, so only this count tells one request from two.
    private(set) var zoomChangedCount = 0

    /// The page's scale changed: the marks sized in screen points need a
    /// pass at the new `fingerScale`. Marks the view and never draws it,
    /// so the changes of one display cycle give one pass.
    func zoomChanged() {
        zoomChangedCount += 1
        setNeedsDisplay()
    }

    // MARK: - Handle Animation State

    /// Current scale of resize handles (0 = hidden, 1 = full size).
    /// Animated via CADisplayLink for smooth 60fps interpolation.
    var handleScale: CGFloat = 0.0
    var handleDisplayLink: CADisplayLink?
    var handleAnimStartTime: CFTimeInterval = 0
    var handleAnimDuration: CFTimeInterval = 0.2
    var handleAnimFromScale: CGFloat = 0.0
    var handleAnimTargetScale: CGFloat = 1.0
    /// Track previous selection to detect transitions.
    var previousSelectedID: UUID?

    /// Minimum drag distance (in points) before creating a region.
    /// Prevents accidental taps from creating tiny regions.
    static let minimumDragThreshold: CGFloat = 8.0
    // The notice when a drawn band falls below the size floor
    // (`RegionSizeFloor`): on screen and spoken. It names the remedy, not
    // the floor, since the floor is in screen points.
    static let subThresholdRejectionAnnouncement =
        "Box too small. Zoom in to draw a smaller box."
    // The notice when a drawn band clears the screen floor but not the page
    // floor (`RedactionRegion.editFloor`, a share of the page): zooming in
    // does not help, so it names the other remedy.
    static let pageFloorRejectionAnnouncement =
        "Box too small for this page, so it was not added. Draw a larger box."

    // The move-drag's pure helper, `clampedDragOrigin(…)`, lives in the
    // sibling extension file `RedactionOverlayView+CanvasPolish.swift`.

    // Predicate for the region tap that toggles on lift through
    // `coordinator?.toggleRegionSelection`. Returns true when either
    // the iPad Shift modifier is held OR the iPhone "Select More" toolbar
    // toggle is on; otherwise the tap follows the replace-selection path.
    // Pure predicate so the OR shape is pinned without a UITouch host.
    static func shouldToggleSelection(
        isMultiSelectActive: Bool,
        shiftHeld: Bool
    ) -> Bool {
        isMultiSelectActive || shiftHeld
    }

    // Label for the add-to-selection toolbar toggle (historically
    // "Select More"). Verb-object form names what a tap does
    // while the toggle is on. When at least one region is selected, the
    // count surfaces in the label so the user can see the selection size
    // without opening a separate count badge.
    static let selectMoreToggleTitle = "Add to Selection"

    // Pure helper resolving a normalized rect-marquee against a
    // set of regions. Returns the subset whose `normalizedRect` intersects
    // the marquee. `CGRect.intersects` is non-strict — an edge touch
    // counts as a hit, matching the user's "the region was under the
    // box" mental model. Order is preserved from the input array so a
    // caller cap (e.g. `RedactionState.lassoSelectionCap`) truncates
    // deterministically on the *first* N regions by their stored order.
    // Pure so `LassoMultiSelectTests` can pin the intersection contract
    // without a UITouch host or a PDF document.
    static func regionsIntersecting(
        marqueeNormalized: CGRect,
        regions: [RedactionRegion]
    ) -> [RedactionRegion] {
        guard !marqueeNormalized.isNull, !marqueeNormalized.isEmpty else {
            return []
        }
        return regions.filter { $0.normalizedRect.intersects(marqueeNormalized) }
    }

    // Resize handle that models the finger's corner while a new rectangle
    // is being drawn: the drag origin is the anchored
    // corner, so only the two edges under the finger move — and snap —
    // through `SnapGuideEngine.applyResizeSnapping`. Ties (dx == 0 / dy == 0) fall to the
    // bottom/right side, matching the rect the drag produces. Pure so
    // `RectangleDrawGestureTests` can pin the quadrant table without a
    // UITouch host.
    static func drawSnapHandle(origin: CGPoint, point: CGPoint) -> ResizeHandle {
        let dx = point.x - origin.x
        let dy = point.y - origin.y
        switch (dx >= 0, dy >= 0) {
        case (true, true): return .bottomRight
        case (true, false): return .topRight
        case (false, true): return .bottomLeft
        case (false, false): return .topLeft
        }
    }

    /// Prepared haptic generator for sub-threshold rejection feedback.
    lazy var rejectionFeedback: UIImpactFeedbackGenerator = {
        let gen = UIImpactFeedbackGenerator(style: .soft)
        gen.prepare()
        return gen
    }()

    /// Haptic for move commit ("stamp placed" metaphor).
    lazy var moveCommitFeedback: UIImpactFeedbackGenerator = {
        let gen = UIImpactFeedbackGenerator(style: .medium)
        gen.prepare()
        return gen
    }()

    // MARK: - Init

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear

        // The boxes' layers, beneath every subview's.
        boxLayers.view = self
        boxLayers.source = self
        boxLayers.root.frame = bounds
        layer.insertSublayer(boxLayers.root, at: 0)
        registerForTraitChanges([UITraitDisplayScale.self]) { (view: RedactionOverlayView, _: UITraitCollection) in
            view.boxLayers.mark(.all)
        }

        // The top canvas, first of the subviews, so a view added later (the
        // rejected rubber band) is above it.
        let canvas = OverlayTopCanvas(host: self)
        addSubview(canvas)
        topCanvas = canvas

        // Hover gesture for iPad pointer — updates hoveredRegionID
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)

        // The canvas claim — installed once; the failure
        // requirements against window pans are wired per window in
        // `reconcileWindowPanDeference()`.
        addGestureRecognizer(canvasTouchClaim)

        // Context menu for region info + delete
        let contextMenu = UIContextMenuInteraction(delegate: self)
        addInteraction(contextMenu)

        // A held gesture ends when the app goes to the background, as a
        // cancel, so a lost lift never leaves the run door shut.
        NotificationCenter.default.addObserver(
            self, selector: #selector(cancelHeldGestureForBackground),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Redraw

    /// Every redraw of the overlay reaches the top canvas and asks the
    /// boxes' layers for a pass over every box, so a caller marks one view.
    /// Nil only while `init` runs.
    private(set) var topCanvas: OverlayTopCanvas?
    /// The committed boxes' layers.
    let boxLayers = BoxLayerHost()

    override func setNeedsDisplay() {
        super.setNeedsDisplay()
        topCanvas?.setNeedsDisplay()
        boxLayers.mark(.all)
    }

    override func setNeedsDisplay(_ rect: CGRect) {
        super.setNeedsDisplay(rect)
        topCanvas?.setNeedsDisplay(rect)
        boxLayers.mark(.all)
    }

    // A move of the view on the screen moves the device's pixel lines.
    override var frame: CGRect { didSet { if frame != oldValue { boxLayers.mark(.all) } } }
    override var center: CGPoint { didSet { if center != oldValue { boxLayers.mark(.all) } } }

    // MARK: - Hit Testing (tool-based routing)

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // Pass through to PDFView for pan/zoom unless the overlay owns the
        // point (`claimsTouch(at:)`); a touch it claims never scrolls.
        let claimed = claimsTouch(at: point)
        coordinator?.setCanvasHoldsTouch(claimed)
        guard claimed else { return nil }
        // Hit-testing runs at touch-down, before
        // the gesture environment dispatches the touch, so this is the
        // timing-proof seam to wire the failure requirement against a
        // window pan that arrived with a sheet since the last canvas
        // touch. Idempotent; a walk of the window's ~10 recognizers.
        reconcileWindowPanDeference()
        return super.hitTest(point, with: event)
    }

    /// Tool-based routing: the points this overlay owns.
    private func claimsTouch(at point: CGPoint) -> Bool {
        // Always intercept if drawing mode is on
        if isDrawingMode { return true }
        // When multi-select is active, intercept empty-space touches
        // so the marquee can capture them. Without this, empty-space touches
        // would pass through to PDFView for pan and the lasso would never
        // begin. The marquee path is gated again inside `touchesBegan` on
        // `isMultiSelectActive && empty touch-down`, so this hit-test gate
        // only widens the routing — it does not commit a marquee on its own.
        if isMultiSelectActive { return true }
        // Without drawing mode, intercept touches on a handle or a region.
        return hitTarget(at: point, handles: true) != nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        boxLayers.mark(.all)
        reconcileWindowPanDeference()
        observeDifferentiateWithoutColor()
    }

    // MARK: - Window-pan deference

    /// Every window-level pan that would cancel this view's touches must
    /// fail before it may recognize while a canvas touch is in flight —
    /// iOS 26's sheet "exterior pan" is the one that exists today. Beneath
    /// the compact float it recognized on the first moves of a drag and
    /// cancelled the touches PDFKit's scroll view was still holding, so
    /// no draw / move / resize ever reached `touchesBegan` (taps did).
    /// The requirement is set once per recognizer; the table is weak, so a
    /// pan that leaves with its sheet drops out and a later presentation's
    /// pan is picked up on the next canvas touch (`hitTest`).
    func reconcileWindowPanDeference() {
        guard let window else { return }
        for recognizer in window.gestureRecognizers ?? [] {
            guard Self.windowPanShouldDeferToCanvas(recognizer),
                  !deferredWindowPans.contains(recognizer)
            else { continue }
            recognizer.require(toFail: canvasTouchClaim)
            deferredWindowPans.add(recognizer)
        }
    }

    /// Pure predicate: a `UIPanGestureRecognizer` attached to a `UIWindow`
    /// with `cancelsTouchesInView`. Name-agnostic on purpose — the iOS 26
    /// flex-interaction pans carry `cancelsTouchesInView == false` and are
    /// left alone, as is every recognizer on an ordinary view (PDFKit's
    /// scroll pan, the sheet's own grabber pan on its drop-shadow view).
    static func windowPanShouldDeferToCanvas(_ recognizer: UIGestureRecognizer) -> Bool {
        recognizer is UIPanGestureRecognizer
            && recognizer.cancelsTouchesInView
            && recognizer.view is UIWindow
    }

    /// Window pans currently carrying the requirement (test hook).
    var deferredWindowPanCount: Int { deferredWindowPans.count }
}
