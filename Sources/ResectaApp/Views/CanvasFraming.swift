import SwiftUI
import PDFKit

// The canvas framing math for the result walk — pure, host-free, pinned
// by `ReadabilityZoomPolicyTests`, `CanvasScrollTargetTests` and
// `CanvasCenteringMathTests`. The readability scale rule and its zoom
// gate moved here verbatim from `PDFDocumentView.swift`; the centring
// point is the walk's addition: WHERE the framed match lands (the
// centre of the visible canvas) while the SCALE rule stays as it was.

extension PDFDocumentView {

    /// Rect-level scroll fires only when the view is zoomed meaningfully
    /// past fit — at (or under) fit scale the whole page is on screen
    /// and the page write alone suffices. The 1% epsilon absorbs
    /// autoScales float noise.
    nonisolated static func shouldRectScroll(
        scaleFactor: CGFloat, fitScaleFactor: CGFloat
    ) -> Bool {
        scaleFactor > fitScaleFactor * 1.01
    }

    /// The readability formula. The navigation scale that renders
    /// `rectInPage`, the box as the reader sees it (displayed points: on a
    /// turned page its sides are the page as shown, not the page's own
    /// space), at `ReadabilityZoom.textHeightTarget`
    /// on screen, width-guarded so the whole rect stays visible, clamped
    /// to [fit … min(navZoomCap × fit, maxScale)]. A page-wide rect's
    /// width fit lands at-or-below fit ⇒ clamps to fit = no zoom (no
    /// special-casing); a taller united multi-line rect zooms LESS.
    /// `nil` = leave the scale alone (degenerate rect or geometry).
    /// The cap is a navigation target only, never written to
    /// `maxScaleFactor`: the pinch ceiling is `CanvasZoom.ceilingMultiple`
    /// × fit, set with the floor, and the cap binds first under it.
    nonisolated static func readabilityTargetScale(
        rectInPage: CGRect,
        viewportSize: CGSize,
        fitScale: CGFloat,
        maxScale: CGFloat
    ) -> CGFloat? {
        guard rectInPage.width > 0.001, rectInPage.height > 0.001,
              fitScale > 0, viewportSize.width > 0, viewportSize.height > 0
        else { return nil }
        let heightRule = ReadabilityZoom.textHeightTarget / rectInPage.height
        let widthFit = (viewportSize.width - 2 * ReadabilityZoom.horizontalMargin)
            / rectInPage.width
        let ceiling = min(ReadabilityZoom.navZoomCap * fitScale, maxScale)
        let target = min(heightRule, widthFit)
        return min(max(target, fitScale), max(ceiling, fitScale))
    }

    /// The working formula, beside the readable one: the navigation scale
    /// that frames `rectInPage`, the box as the reader sees it (displayed
    /// points, as for the readable one), for a finger to resize it. The box
    /// is `WorkingZoom.boxHeightTarget` tall on screen, so each handle has
    /// its full touch box and the middle of the box is its body; the whole
    /// box stays in view with `WorkingZoom.margin` on each side, across and
    /// down. Clamped to [fit … maxScale]: the ceiling is the pinch's own,
    /// with no navigation cap. `nil` = leave the scale alone, under the
    /// readable function's own guards.
    nonisolated static func workingTargetScale(
        rectInPage: CGRect,
        viewportSize: CGSize,
        fitScale: CGFloat,
        maxScale: CGFloat
    ) -> CGFloat? {
        guard rectInPage.width > 0.001, rectInPage.height > 0.001,
              fitScale > 0, viewportSize.width > 0, viewportSize.height > 0
        else { return nil }
        let heightRule = WorkingZoom.boxHeightTarget / rectInPage.height
        let widthFit = (viewportSize.width - 2 * WorkingZoom.margin) / rectInPage.width
        let heightFit = (viewportSize.height - 2 * WorkingZoom.margin) / rectInPage.height
        let target = min(heightRule, widthFit, heightFit)
        return min(max(target, fitScale), max(fitScale, maxScale))
    }

    /// The point that centres `rectInPage` in the visible canvas — the
    /// top-left corner of the visible area (PDFKit's destination
    /// semantics: the `/XYZ` point lands at the view's top-left; y-up).
    /// On the path before iOS 27 it is worked out in the page as shown
    /// (the displayed rectangle on a zero-origin page of the displayed
    /// size), and the page's geometry carries the point into the page's
    /// own space. `visibleSizeInPage` is the view's
    /// bounds divided by the scale the framing just wrote. Clamped to
    /// the page on each axis so the view never shows off-page space;
    /// on an axis where the page is smaller than the viewport the
    /// page's own edge is returned and PDFKit centres the page itself.
    nonisolated static func centeringDestinationPoint(
        rectInPage: CGRect,
        visibleSizeInPage: CGSize,
        pageBounds: CGRect
    ) -> CGPoint {
        let x: CGFloat
        if visibleSizeInPage.width >= pageBounds.width {
            x = pageBounds.minX
        } else {
            let wanted = rectInPage.midX - visibleSizeInPage.width / 2
            x = min(max(wanted, pageBounds.minX), pageBounds.maxX - visibleSizeInPage.width)
        }
        let y: CGFloat
        if visibleSizeInPage.height >= pageBounds.height {
            y = pageBounds.maxY
        } else {
            let wanted = rectInPage.midY + visibleSizeInPage.height / 2
            y = min(max(wanted, pageBounds.minY + visibleSizeInPage.height), pageBounds.maxY)
        }
        return CGPoint(x: x, y: y)
    }
}

// MARK: - Readability zoom constants

/// The tuning surface — the one home for the readability formula's
/// numbers (`PDFDocumentView.readabilityTargetScale`). The shape is
/// fixed; the exact values are tuned on-sim and during a device pass.
/// `navZoomCap` is a navigation target only: it never touches
/// `maxScaleFactor`, whose value is `CanvasZoom.ceilingMultiple` × fit.
nonisolated enum ReadabilityZoom {
    /// On-screen height (points) the matched text is framed to.
    static let textHeightTarget: CGFloat = 20
    /// Horizontal breathing room (points, each side) in the width guard.
    static let horizontalMargin: CGFloat = 16
    /// Ceiling as a multiple of the fit scale.
    static let navZoomCap: CGFloat = 3.5
    /// Relative dead band (× fit) below which the scale is left alone.
    static let scaleEpsilon: CGFloat = 0.01
}

// MARK: - Working zoom constants

/// The working formula's numbers (`PDFDocumentView.workingTargetScale`):
/// the zoom at which a box is framed for a finger to resize it.
nonisolated enum WorkingZoom {
    /// On-screen height (points) the box is framed to. A selected box's
    /// handle boxes are at least 22 pt, so each reaches 11 pt into the box,
    /// and its body starts at most a quarter of the side in: at 44 pt the
    /// two meet, with the middle half of the box all body.
    static let boxHeightTarget: CGFloat = 44
    /// Room (points, each side, across and down) kept round the box: one
    /// handle box and a little, so an edge handle stays inside the view.
    static let margin: CGFloat = 24
}

// MARK: - Pinch ceiling

/// The canvas's pinch ceiling, as a multiple of the fit scale. Set beside
/// the floor (`FitFlooredPDFView.applyFitFloor`), so it moves when the fit
/// moves; the editor and the preview of the redacted file share it. At
/// 8 × fit a one-line box (about 12.7 pt) is about 65 pt tall on screen.
nonisolated enum CanvasZoom {
    static let ceilingMultiple: CGFloat = 8
}
