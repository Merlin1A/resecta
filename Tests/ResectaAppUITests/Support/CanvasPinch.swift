import XCTest

/// The pinch the canvas's screen tests zoom with: PDFKit's scroll view (the
/// tallest in the window) pinched 2x, then three seconds for the zoom to
/// settle. One pinch takes the fit zoom to about 1.8 x.
///
/// nonisolated: an XCUITest drives a separate process and touches no
/// @MainActor state.
nonisolated enum CanvasPinch {
    /// PDFKit's scroll view: the tallest scroll view in the window.
    static func canvas(in app: XCUIApplication) -> XCUIElement {
        app.scrollViews.allElementsBoundByIndex.max { $0.frame.height < $1.frame.height } ?? app.scrollViews.firstMatch
    }

    /// One pinch, and the wait for the zoom to settle.
    static func once(in app: XCUIApplication) {
        canvas(in: app).pinch(withScale: 2.0, velocity: 1.0)
        sleep(3)
    }

    /// Pinches up to twice, until the canvas background just above the fit
    /// page `page` shows the page instead: the zoom's proof. `isBackground`
    /// reads a window point from a fresh screenshot.
    static func toZoom(in app: XCUIApplication, above page: CGRect,
                       isBackground: (CGPoint) throws -> Bool) rethrows -> Bool {
        let probePoint = CGPoint(x: page.midX, y: page.minY - 8)
        for _ in 1...2 {
            once(in: app)
            if try !isBackground(probePoint) { return true }
        }
        return false
    }
}
