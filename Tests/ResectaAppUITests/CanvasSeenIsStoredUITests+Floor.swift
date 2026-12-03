import XCTest

// Case 12's means: Redact tapped with a box under admission's floor, the two
// ends that tap may reach (the refusal's notice with no run, or a run that
// completes), and, after a run, the file read over the thin box and the
// editor's mark for it read again. Every rectangle is in points of the page
// as displayed, from its bottom-left corner.
nonisolated extension CanvasSeenIsStoredUITests {

    /// The refusal's words for one box on the first page, too thin to paint:
    /// `regionsCannotBePainted(count: 1, pages: [0], reason: .tooThinToPaint)`.
    static let floorNotice = "A box on page 1 is too small to redact. Make it larger or delete it."

    /// How long the editor is watched after the notice, for a run that starts anyway.
    static let noRunWatch: TimeInterval = 10

    func underTheFloorCase(_ thin: CGRect, beside usual: CGRect, page: Page, quality: Int) throws {
        let editorReadOut = try readOutNow(.editor)
        let redact = app.buttons["redactButton"].firstMatch
        XCTAssertTrue(redact.waitForExistence(timeout: 10), "Redact is not in the bar")
        redact.tap()
        let notice = app.descendants(matching: .any)["toastMessage"].staticTexts[Self.floorNotice]
        let results = app.descendants(matching: .any)["verificationResults"]
        let deadline = Date().addingTimeInterval(120)
        while !notice.exists && !results.exists && Date() < deadline { usleep(250_000) }
        let noticed = notice.exists
        // No run starts: the editor stays, and no results come while it is watched.
        let ran = results.exists || (noticed && results.waitForExistence(timeout: Self.noRunWatch))
        if noticed && !ran { XCTAssertTrue(app.buttons["drawTool"].exists, "the editor left after the notice") }
        var fill: CGRect?, mark: CGRect?, within: CGFloat = 0
        if ran {
            let preview = try openPreviewAndMeasure([usual, thin], scans: [Self.handScans, Self.handScans], page: page,
                                                    quality: quality, editor: editorReadOut)
            fill = preview[1].absent ? nil : preview[1].fills[1]?.rect
            if fill != nil {
                try keepEditing()
                let editor = try measureEditor(thin, scans: Self.handScans, page: page)
                let parts = [editor.lineOuter[1], editor.fills[1]].compactMap { $0?.rect }
                mark = parts.isEmpty ? nil : parts.dropFirst().reduce(parts[0]) { $0.union($1) }
                within = Self.tolerance(editor, preview[1])
            }
        }
        let fillText = fill.map { String(describing: $0) } ?? "not read"
        let markText = mark.map { String(describing: $0) } ?? "not read"
        print("WITNESS case 12: notice \(noticed), run \(ran), the file's fill over the thin box \(fillText), "
              + "the editor's mark \(markText)")
        if let failed = WitnessMeasure.underTheFloor(notice: noticed, ran: ran, fill: fill, mark: mark, within: within) {
            throw failure("case 12 fails with \(failed)")
        }
    }
}
