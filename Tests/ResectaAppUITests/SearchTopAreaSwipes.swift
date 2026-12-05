import XCTest

/// The span of an element's content, read from one snapshot of it: the
/// top of its highest descendant to the bottom of its lowest. A descendant
/// scrolled out of view keeps its frame. One snapshot, so content that
/// changes while it is read cannot drop an element from under the read.
@MainActor func topAreaContentSpan(_ area: XCUIElement) -> CGFloat? {
    guard let snap = try? area.snapshot() else { return nil }
    var top = CGFloat.infinity, bottom = -CGFloat.infinity
    func walk(_ s: XCUIElementSnapshot) {
        for child in s.children {
            let f = child.frame
            if !f.isEmpty { top = min(top, f.minY); bottom = max(bottom, f.maxY) }
            walk(child)
        }
    }
    walk(snap)
    return bottom > top ? bottom - top : nil
}

/// How far one swipe moves the top area's content: half its visible
/// height, never less than 30 pt (a shorter drag is taken as a touch).
/// Half, so a control cannot pass the area's whole height in one swipe.
@MainActor func topAreaSwipeStep(_ area: XCUIElement) -> CGFloat {
    max(area.frame.height * 0.5, 30)
}

/// The most swipes the top area is given to bring a control into view:
/// its content height over one swipe's step, plus 2.
@MainActor func topAreaSwipeBound(_ area: XCUIElement) -> Int {
    let step = topAreaSwipeStep(area)
    guard area.frame.height > 0, let span = topAreaContentSpan(area) else { return 2 }
    return Int((span / step).rounded(.up)) + 2
}

/// One swipe in the top area, from its leading margin, by one step: a
/// slow drag that holds at its end, so the content moves by the drag and
/// does not fling on (a fling carried a control past the area's whole
/// height in one swipe). Up moves the content up.
@MainActor func swipeTopArea(_ area: XCUIElement, up: Bool) {
    let step = topAreaSwipeStep(area)
    // In the area's leading margin, outside every control: a press that
    // lands on the search field focuses it, the keyboard rises, and the
    // sheet scrolls its focused content into view on its own.
    let start = area.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 6, dy: 0))
    start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: up ? -step : step)),
                withVelocity: .slow, thenHoldForDuration: 0.3)
}
