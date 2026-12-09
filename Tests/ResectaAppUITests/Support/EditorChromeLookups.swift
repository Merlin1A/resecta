import XCTest

// Lookups for editor chrome that iOS 27 serves differently in the
// accessibility tree. Each accepts the iOS 26 form unchanged.

extension XCUIApplication {

    /// The editor toolbar's "…" button: the editor's own menu
    /// ("editorMoreMenu"), or the system's where a bar still uses it, which
    /// UIKit names "OverflowBarButtonItem" on iOS 26 and
    /// "TopOverflowBarButtonItem" on iOS 27.
    nonisolated var editorOverflowButton: XCUIElement {
        descendants(matching: .any)
            .matching(NSPredicate(format: "identifier IN %@",
                                  ["editorMoreMenu", "OverflowBarButtonItem", "TopOverflowBarButtonItem"]))
            .firstMatch
    }

    /// The open … menu's whole-page row: by its identifier where the
    /// editor's own menu serves one, else by its words, Mark Whole Page or
    /// Unmark Whole Page, as a button or a switch (the system's menu on
    /// iOS 26 serves no identifiers, and draws the toggle either way).
    nonisolated var wholePageMenuRow: XCUIElement {
        descendants(matching: .any)
            .matching(NSPredicate(
                format: "identifier == %@ OR ((elementType == %d OR elementType == %d) AND label IN %@)",
                "overflowMarkWholePage",
                XCUIElement.ElementType.button.rawValue, XCUIElement.ElementType.switch.rawValue,
                ["Mark Whole Page", "Unmark Whole Page"]))
            .firstMatch
    }

    /// Marks, or unmarks, the page in view the one way the editor offers:
    /// the … menu's whole-page row. Each step waits up to `timeout` and
    /// fails naming the step that did not happen.
    nonisolated func toggleWholePageFromTheMenu(timeout: TimeInterval = 10,
                                                file: StaticString = #filePath, line: UInt = #line) {
        let overflow = editorOverflowButton
        guard overflow.waitForExistence(timeout: timeout) else {
            XCTFail("Mark Whole Page: the … menu button never appeared.", file: file, line: line)
            return
        }
        overflow.tap()
        let row = wholePageMenuRow
        guard row.waitForExistence(timeout: timeout) else {
            let opened = buttons["Settings"].firstMatch.exists
            XCTFail(opened
                    ? "Mark Whole Page: the … menu opened but has no whole-page row."
                    : "Mark Whole Page: the … menu did not open after a tap on its button.",
                    file: file, line: line)
            return
        }
        row.tap()
    }
}

extension XCUIElement {

    /// Whether the Rectangle tool reads `expected`, its accessibility value
    /// ("Drawing mode active" or "Tap to enter drawing mode"). iOS 27
    /// serves no value for a toolbar button: there the label carries the
    /// on state ("Rectangle, Drawing mode active"), and the glyph's brand
    /// teal is the fallback.
    nonisolated func drawToolReads(_ expected: String) -> Bool {
        if let value = value as? String, !value.isEmpty { return value == expected }
        let active: Bool
        if label.hasSuffix("Drawing mode active") {
            active = true
        } else {
            let shot = XCUIScreen.main.screenshot()
            guard exists, let probe = CanvasPixelProbe(shot, windowSize: shot.image.size) else { return false }
            active = probe.tintBounds(.teal, in: frame) != nil
        }
        return active == (expected == "Drawing mode active")
    }
}
