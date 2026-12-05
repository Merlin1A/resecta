import XCTest

// Backing out of the editor's close dialog ("Close this document?")
// without closing, as the editor's screen tests do. Where the dialog has
// a Cancel row, that row. Where it has none (on a phone, iOS 26 serves it
// as a popover or a card at the foot of the screen), a tap outside it:
// the point is read from the dialog's own frame each time, never fixed,
// because iOS places the dialog by what the editor shows around it.

extension XCUIApplication {

    /// The close dialog's title, as the screen shows it.
    nonisolated static let closeDialogTitle = "Close this document?"

    /// The close dialog's frame: the title, its card and the popover round
    /// the card, joined, so the point chosen outside it misses all three.
    nonisolated func closeDialogFrame(title: XCUIElement) -> CGRect {
        var frame = title.frame
        let card = sheets[Self.closeDialogTitle].firstMatch
        if card.exists { frame = frame.union(card.frame) }
        let popover = popovers
            .containing(NSPredicate(format: "label == %@", Self.closeDialogTitle))
            .firstMatch
        if popover.exists { frame = frame.union(popover.frame) }
        return frame
    }

    /// A point in `window` outside `dialog`: across the window's middle,
    /// halfway through the taller of the two bands above and below the
    /// dialog. `nil` when neither band is at least `minimumBand` tall.
    nonisolated static func backOutPoint(outside dialog: CGRect, in window: CGRect,
                                         minimumBand: CGFloat = 44) -> CGPoint? {
        let above = dialog.minY - window.minY
        let below = window.maxY - dialog.maxY
        guard max(above, below) >= minimumBand else { return nil }
        let y = above >= below ? window.minY + above / 2 : dialog.maxY + below / 2
        return CGPoint(x: window.midX, y: y)
    }

    /// Back out of the close dialog without closing; the dialog must then
    /// be gone.
    nonisolated func backOutOfCloseDialog(title: XCUIElement,
                                          file: StaticString = #filePath, line: UInt = #line) {
        let cancel = buttons["Cancel"].firstMatch
        if cancel.waitForExistence(timeout: 2) {
            cancel.tap()
        } else {
            let window = windows.firstMatch
            let dialog = closeDialogFrame(title: title)
            guard let point = Self.backOutPoint(outside: dialog, in: window.frame) else {
                XCTFail("The close dialog leaves no room outside it to tap (dialog \(dialog), window \(window.frame)).",
                        file: file, line: line)
                return
            }
            window.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: point.x - window.frame.minX, dy: point.y - window.frame.minY))
                .tap()
        }
        XCTAssertTrue(title.waitForNonExistence(timeout: 5), "Backing out must dismiss the close dialog.",
                      file: file, line: line)
    }
}
