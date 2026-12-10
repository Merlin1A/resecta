import XCTest

// Apple's accessibility audit on the main screens that exist today:
// ten screens, each at the default text size and the largest, in light and
// dark, one test method a screen and variant (40). Each issue the audit
// raises counts against its case unless the one written
// exclusion below passes over it, by element and audit type. Each case
// holds the count it had when the suite was written as its ceiling, by
// audit type (`ceilings`): a case fails when any count rises past it, so
// the count may fall and never rise. Every issue the audit raises is
// written to the log on one `AUDIT` line, so the runner counts the
// exclusions used and reads what was found. The text size is set with the
// launch argument every UIKit app honours and the appearance through the
// app's own key, so the simulator's Settings are never touched.
//
// The one exclusion is the whole list; a case that needs a second goes
// to review as an issue, never as an edit here. The document's page is not
// excluded: the app draws its own controls over the page (the selection
// bar, the drawing caption, the banners, the Search sheet), and an
// exclusion by the page's frame passes over them as well, so whatever the
// audit raises on any of these screens counts.
// The audit does not read the selection bar's Delete, nor its Duplicate:
// either one faded until it barely shows over the page raises no issue,
// so a fault in their colour passes this suite.
//  - systemKeyboard: elements of the system keyboard, all audit types, on the two
//    Search screens: the keyboard is the system's window, not the app's.
//
// nonisolated for the same reason as the sibling suites: an XCUITest drives
// a separate process and touches no @MainActor app state.
nonisolated final class AccessibilityAuditUITests: XCTestCase {

    enum Screen: String, CaseIterable {
        case home, editorIdle, editorBoxSelected, beforeRedact, searchMedium, searchLarge
        case resultsPassing, resultsFailed, settings, updatePage
    }

    enum Size: String { case defaultSize, largestSize }
    enum Look: String { case light, dark }

    /// What an exclusion reads: the frames it passes over, taken once the
    /// screen is reached and before the audit starts.
    struct Context {
        let screen: Screen
        /// The system keyboard's frame when it shows.
        let keyboard: CGRect?
    }

    struct Exclusion {
        let id: String
        let screens: Set<Screen>
        let types: XCUIAccessibilityAuditType
        let matches: (_ type: XCUIAccessibilityAuditType, _ element: XCUIElement, _ context: Context) -> Bool
    }

    static var exclusions: [Exclusion] { [
        Exclusion(id: "systemKeyboard", screens: [.searchMedium, .searchLarge], types: .all) { _, element, context in
            guard let keyboard = context.keyboard else { return false }
            return keyboard.insetBy(dx: -1, dy: -1).contains(element.frame)
        },
    ] }

    /// What the audit found on each case when the suite was written, by
    /// audit type: the case's ceiling. A count may fall, never rise. A
    /// fix lowers its row; nothing raises one, save a system's own row
    /// below, each with what was measured. A case not listed has a
    /// ceiling of none.
    static let ceilings: [String: [String: Int]] = [
        "testHome_defaultSize_light": ["contrast": 4, "dynamicType": 5],
        "testHome_defaultSize_dark": ["contrast": 2, "dynamicType": 5],
        "testHome_largestSize_light": ["contrast": 1],
        "testHome_largestSize_dark": ["contrast": 1],
        "testEditorIdle_largestSize_dark": ["contrast": 2],
        "testEditorBoxSelected_defaultSize_light": ["contrast": 2, "dynamicType": 1],
        "testEditorBoxSelected_defaultSize_dark": ["dynamicType": 1],
        "testEditorBoxSelected_largestSize_light": ["dynamicType": 1],
        "testEditorBoxSelected_largestSize_dark": ["contrast": 2, "dynamicType": 1],
        "testSearchMedium_defaultSize_light": ["contrast": 1, "dynamicType": 3, "textClipped": 1],
        "testSearchMedium_defaultSize_dark": ["contrast": 2, "dynamicType": 3, "textClipped": 1],
        "testSearchMedium_largestSize_light": ["contrast": 1, "dynamicType": 1, "textClipped": 1],
        "testSearchMedium_largestSize_dark": ["contrast": 1, "dynamicType": 1, "textClipped": 1],
        "testSearchLarge_defaultSize_light": ["contrast": 1, "dynamicType": 3, "textClipped": 1],
        "testSearchLarge_defaultSize_dark": ["contrast": 2, "dynamicType": 3, "textClipped": 1],
        "testSearchLarge_largestSize_light": ["contrast": 1, "dynamicType": 1, "textClipped": 1],
        "testSearchLarge_largestSize_dark": ["contrast": 1, "dynamicType": 1, "textClipped": 1],
        "testResultsPassing_defaultSize_light": ["contrast": 1, "dynamicType": 3, "textClipped": 1],
        "testResultsPassing_defaultSize_dark": ["contrast": 1, "dynamicType": 3, "textClipped": 1],
        "testResultsPassing_largestSize_light": ["contrast": 1, "dynamicType": 2],
        "testResultsPassing_largestSize_dark": ["contrast": 1, "dynamicType": 2],
        "testResultsFailed_defaultSize_light": ["contrast": 1, "dynamicType": 2],
        "testResultsFailed_defaultSize_dark": ["contrast": 1, "dynamicType": 2],
        "testResultsFailed_largestSize_light": ["contrast": 1, "dynamicType": 2],
        "testResultsFailed_largestSize_dark": ["contrast": 1, "dynamicType": 2],
        "testSettings_defaultSize_light": ["contrast": 6, "dynamicType": 1, "textClipped": 1],
        "testSettings_defaultSize_dark": ["contrast": 5, "dynamicType": 1, "textClipped": 1],
        "testSettings_largestSize_light": ["contrast": 3, "dynamicType": 1],
        "testSettings_largestSize_dark": ["contrast": 3, "dynamicType": 1],
    ]

    /// From iOS 27.2 three cases have their own rows, each one contrast
    /// issue above its row in `ceilings`. iOS 27.2 draws the page bar on
    /// Liquid Glass and Settings as a see-through sheet at part height,
    /// and its audit counts one contrast issue more there. On the audit's
    /// own screenshot of each case the text it names measures (the text
    /// pixel farthest from the background, against the background):
    /// - "1 box", the page bar's count, light: 7.20 to 1;
    /// - "1 box", the page bar's count, dark: 9.71 to 1;
    /// - "Cover Other Words", the switch's label in Settings: 13.92 to 1.
    /// Each is over 4.5 to 1. Every other case keeps its row.
    static let ceilingsFromIOS27_2: [String: [String: Int]] = [
        "testBeforeRedact_defaultSize_light": ["contrast": 1],
        "testEditorBoxSelected_defaultSize_dark": ["contrast": 1, "dynamicType": 1],
        "testSettings_defaultSize_light": ["contrast": 7, "dynamicType": 1, "textClipped": 1],
    ]

    /// The case's ceiling on the system the test runs on.
    static func ceiling(for name: String) -> [String: Int] {
        let from27_2 = ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 0))
        if from27_2, let row = ceilingsFromIOS27_2[name] { return row }
        return ceilings[name] ?? [:]
    }

    /// The audit types by name, for the log.
    static var typeNames: [(XCUIAccessibilityAuditType, String)] { [
        (.contrast, "contrast"), (.elementDetection, "elementDetection"), (.hitRegion, "hitRegion"),
        (.sufficientElementDescription, "sufficientElementDescription"), (.dynamicType, "dynamicType"),
        (.textClipped, "textClipped"), (.trait, "trait"),
    ] }

    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDown() {
        app = nil
        super.tearDown()
    }

    // MARK: - The cases: 9 screens x 2 sizes x 2 looks

    @MainActor func testHome_defaultSize_light() throws { try audit(.home, .defaultSize, .light) }
    @MainActor func testHome_defaultSize_dark() throws { try audit(.home, .defaultSize, .dark) }
    @MainActor func testHome_largestSize_light() throws { try audit(.home, .largestSize, .light) }
    @MainActor func testHome_largestSize_dark() throws { try audit(.home, .largestSize, .dark) }

    @MainActor func testEditorIdle_defaultSize_light() throws { try audit(.editorIdle, .defaultSize, .light) }
    @MainActor func testEditorIdle_defaultSize_dark() throws { try audit(.editorIdle, .defaultSize, .dark) }
    @MainActor func testEditorIdle_largestSize_light() throws { try audit(.editorIdle, .largestSize, .light) }
    @MainActor func testEditorIdle_largestSize_dark() throws { try audit(.editorIdle, .largestSize, .dark) }

    @MainActor func testEditorBoxSelected_defaultSize_light() throws { try audit(.editorBoxSelected, .defaultSize, .light) }
    @MainActor func testEditorBoxSelected_defaultSize_dark() throws { try audit(.editorBoxSelected, .defaultSize, .dark) }
    @MainActor func testEditorBoxSelected_largestSize_light() throws { try audit(.editorBoxSelected, .largestSize, .light) }
    @MainActor func testEditorBoxSelected_largestSize_dark() throws { try audit(.editorBoxSelected, .largestSize, .dark) }

    @MainActor func testBeforeRedact_defaultSize_light() throws { try audit(.beforeRedact, .defaultSize, .light) }
    @MainActor func testBeforeRedact_defaultSize_dark() throws { try audit(.beforeRedact, .defaultSize, .dark) }
    @MainActor func testBeforeRedact_largestSize_light() throws { try audit(.beforeRedact, .largestSize, .light) }
    @MainActor func testBeforeRedact_largestSize_dark() throws { try audit(.beforeRedact, .largestSize, .dark) }

    @MainActor func testSearchMedium_defaultSize_light() throws { try audit(.searchMedium, .defaultSize, .light) }
    @MainActor func testSearchMedium_defaultSize_dark() throws { try audit(.searchMedium, .defaultSize, .dark) }
    @MainActor func testSearchMedium_largestSize_light() throws { try audit(.searchMedium, .largestSize, .light) }
    @MainActor func testSearchMedium_largestSize_dark() throws { try audit(.searchMedium, .largestSize, .dark) }

    @MainActor func testSearchLarge_defaultSize_light() throws { try audit(.searchLarge, .defaultSize, .light) }
    @MainActor func testSearchLarge_defaultSize_dark() throws { try audit(.searchLarge, .defaultSize, .dark) }
    @MainActor func testSearchLarge_largestSize_light() throws { try audit(.searchLarge, .largestSize, .light) }
    @MainActor func testSearchLarge_largestSize_dark() throws { try audit(.searchLarge, .largestSize, .dark) }

    @MainActor func testResultsPassing_defaultSize_light() throws { try audit(.resultsPassing, .defaultSize, .light) }
    @MainActor func testResultsPassing_defaultSize_dark() throws { try audit(.resultsPassing, .defaultSize, .dark) }
    @MainActor func testResultsPassing_largestSize_light() throws { try audit(.resultsPassing, .largestSize, .light) }
    @MainActor func testResultsPassing_largestSize_dark() throws { try audit(.resultsPassing, .largestSize, .dark) }

    @MainActor func testResultsFailed_defaultSize_light() throws { try audit(.resultsFailed, .defaultSize, .light) }
    @MainActor func testResultsFailed_defaultSize_dark() throws { try audit(.resultsFailed, .defaultSize, .dark) }
    @MainActor func testResultsFailed_largestSize_light() throws { try audit(.resultsFailed, .largestSize, .light) }
    @MainActor func testResultsFailed_largestSize_dark() throws { try audit(.resultsFailed, .largestSize, .dark) }

    @MainActor func testSettings_defaultSize_light() throws { try audit(.settings, .defaultSize, .light) }
    @MainActor func testSettings_defaultSize_dark() throws { try audit(.settings, .defaultSize, .dark) }
    @MainActor func testSettings_largestSize_light() throws { try audit(.settings, .largestSize, .light) }
    @MainActor func testSettings_largestSize_dark() throws { try audit(.settings, .largestSize, .dark) }

    // The update page has no row in `ceilings`: any issue the audit raises on it fails its case.
    @MainActor func testUpdatePage_defaultSize_light() throws { try audit(.updatePage, .defaultSize, .light) }
    @MainActor func testUpdatePage_defaultSize_dark() throws { try audit(.updatePage, .defaultSize, .dark) }
    @MainActor func testUpdatePage_largestSize_light() throws { try audit(.updatePage, .largestSize, .light) }
    @MainActor func testUpdatePage_largestSize_dark() throws { try audit(.updatePage, .largestSize, .dark) }

    // MARK: - The audit

    /// Collects what the audit's handler saw, for the log and the case's verdict.
    final class Tally {
        var excluded: [String: Int] = [:]
        var found: [String: Int] = [:]
        var failed = 0
    }

    /// On the main actor, as its test methods are: the audit is a main-actor
    /// call, so its handler is formed there and no value crosses actors.
    @MainActor private func audit(_ screen: Screen, _ size: Size, _ look: Look) throws {
        let name = "test\(screen.rawValue.prefix(1).uppercased())\(screen.rawValue.dropFirst())_\(size.rawValue)_\(look.rawValue)"
        app.launchArguments = Self.arguments(for: screen) + [
            "-UIPreferredContentSizeCategoryName",
            size == .largestSize ? "UICTContentSizeCategoryAccessibilityXXXL" : "UICTContentSizeCategoryL",
            "-appearancePreference.v1", look.rawValue,
        ]
        app.launch()
        reach(screen, size)
        sleep(1)
        let context = Context(screen: screen, keyboard: keyboardFrame())
        attachScreenshot(named: "audit-\(name)")
        let tally = Tally()
        try app.performAccessibilityAudit(for: .all) { issue in
            let type = issue.auditType
            let typeName = Self.typeNames.first { $0.0 == type }?.1 ?? "type\(type.rawValue)"
            guard let element = issue.element else {
                tally.failed += 1
                tally.found[typeName, default: 0] += 1
                print("AUDIT case=\(name) issue type=\(typeName) element=none says=\(issue.compactDescription)")
                return true
            }
            let what = "element=\(element.elementType.rawValue)/\(element.identifier)/\(element.label) frame=\(element.frame)"
            if let hit = Self.exclusions.first(where: {
                $0.screens.contains(screen) && $0.types.contains(type) && $0.matches(type, element, context)
            }) {
                tally.excluded[hit.id, default: 0] += 1
                print("AUDIT case=\(name) excluded=\(hit.id) type=\(typeName) \(what)")
                return true
            }
            tally.failed += 1
            tally.found[typeName, default: 0] += 1
            print("AUDIT case=\(name) issue type=\(typeName) \(what) says=\(issue.compactDescription)")
            return true
        }
        // Every issue is taken by the handler and counted, so the audit runs to its end
        // and the case logs its line before it fails: a failed check stops the case at once.
        let used = tally.excluded.keys.sorted().map { "\($0)=\(tally.excluded[$0]!)" }.joined(separator: ",")
        let ceiling = Self.ceiling(for: name)
        print("AUDIT case=\(name) done failed=\(tally.failed) excluded=\(used.isEmpty ? "-" : used) ceiling=\(ceiling.values.reduce(0, +))")
        // A count under its ceiling is logged too, so slack left by a fix is seen
        // and its row lowered before a new issue can take its place.
        for type in ceiling.keys.sorted() where tally.found[type, default: 0] < ceiling[type]! {
            print("AUDIT case=\(name) below type=\(type) found=\(tally.found[type, default: 0]) ceiling=\(ceiling[type]!)")
        }
        let risen = tally.found.keys.sorted().filter { tally.found[$0]! > ceiling[$0, default: 0] }
        let said = risen.map { "\($0) \(tally.found[$0]!), ceiling \(ceiling[$0, default: 0])" }.joined(separator: "; ")
        XCTAssertTrue(risen.isEmpty, "The audit found more issues on \(name) than its ceiling: \(said). Each is on an AUDIT line.")
    }

    // MARK: - Reaching each screen

    static func arguments(for screen: Screen) -> [String] {
        switch screen {
        case .home: ["--uitesting"]
        case .editorIdle, .editorBoxSelected, .beforeRedact: ["--uitesting", "--loadTestDocument"]
        case .searchMedium, .searchLarge:
            ["--uitesting", "--loadTestDocument", "--multipageDoc", "--openSearchSheet", "--searchQuery=Amount",
             screen == .searchMedium ? "--searchDetent=medium" : "--searchDetent=large"]
        case .resultsPassing: ["--uitesting", "--seedVerifiedReport=secureAllPass"]
        case .resultsFailed: ["--uitesting", "--seedVerifiedReport=secureFail"]
        case .settings: ["--uitesting", "--openSettings"]
        case .updatePage: ["--uitesting", "--undecidedUpdatePage"]
        }
    }

    private func reach(_ screen: Screen, _ size: Size) {
        switch screen {
        case .home:
            XCTAssertTrue(app.buttons["homeSettingsButton"].waitForExistence(timeout: 30), "Home never appeared.")
        case .editorIdle:
            waitForEditor()
        case .editorBoxSelected:
            waitForEditor()
            drawOneBox()
            leaveDrawMode()
            // The import's "Text layer detected" line can cover the page and
            // take the tap: select the box once it has gone.
            let toast = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label BEGINSWITH %@", "Text layer detected")).firstMatch
            XCTAssertTrue(toast.waitForNonExistence(timeout: 20), "The import's line never cleared off the page.")
            // A tap on the box selects it, as in `EditorToolbarUITests`.
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.375, dy: 0.50)).tap()
            XCTAssertTrue(element("selectionBar").waitForExistence(timeout: 5),
                          "The box was not selected: the selection bar never showed.")
        case .beforeRedact:
            waitForEditor()
            drawOneBox()
            leaveDrawMode()
            // A tap on empty page ends the selection (`CanvasSelectionUITests`).
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).tap()
            XCTAssertTrue(element("selectionBar").waitForNonExistence(timeout: 5),
                          "The box was still selected before Redact.")
            if size == .largestSize {
                // At the largest size Redact sits in the More menu: the audit is taken with it open.
                let more = app.editorOverflowButton
                XCTAssertTrue(more.waitForExistence(timeout: 10), "The More menu's button never appeared.")
                more.tap()
            } else {
                let redact = app.buttons["redactButton"]
                XCTAssertTrue(redact.waitForExistence(timeout: 10) && redact.isEnabled,
                              "Redact was not enabled with one box on the page.")
            }
        case .searchMedium, .searchLarge:
            XCTAssertTrue(app.buttons["searchDismissButton"].waitForExistence(timeout: 30),
                          "The Search sheet never presented.")
            // The results come in after the sheet. When the audit did not wait
            // for them, their row was counted in some runs and not in others.
            XCTAssertTrue(element("pagesWithHitsLine").waitForExistence(timeout: 30),
                          "The search's results never showed: the sheet was not audited with them.")
        case .resultsPassing, .resultsFailed:
            XCTAssertTrue(element("verificationResults").waitForExistence(timeout: 30),
                          "The seeded results screen never appeared.")
        case .settings:
            XCTAssertTrue(element("settingsView").waitForExistence(timeout: 30), "Settings never presented.")
        case .updatePage:
            XCTAssertTrue(app.buttons["updatePageContinue"].waitForExistence(timeout: 30), "The update page never appeared.")
        }
    }

    private var window: XCUIElement { app.windows.firstMatch }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func waitForEditor() {
        XCTAssertTrue(app.buttons["drawTool"].waitForExistence(timeout: 30), "The editor never appeared.")
    }

    /// One box drawn with the Rectangle tool by the drag `CanvasDrawUITests`
    /// uses, with one settle retry. The box is not selected once drawn: the
    /// bottom slot shows the drawing caption, which a selection would replace.
    private func drawOneBox() {
        let tool = app.buttons["drawTool"]
        for _ in 0..<3 where !tool.drawToolReads("Drawing mode active") {
            tool.tap()
            _ = waitUntil(6) { tool.drawToolReads("Drawing mode active") }
        }
        XCTAssertTrue(tool.drawToolReads("Drawing mode active"), "The Rectangle tool did not turn on.")
        let a = window.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.45))
        let b = window.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.55))
        a.press(forDuration: 0.05, thenDragTo: b)
        if !waitUntil(8, { self.regionCount() == 1 }) { a.press(forDuration: 0.05, thenDragTo: b) }
        XCTAssertTrue(waitUntil(8) { self.regionCount() >= 1 }, "No box was drawn.")
    }

    private func leaveDrawMode() {
        let tool = app.buttons["drawTool"]
        for _ in 0..<3 where tool.drawToolReads("Drawing mode active") {
            tool.tap()
            _ = waitUntil(6) { !tool.drawToolReads("Drawing mode active") }
        }
        XCTAssertFalse(tool.drawToolReads("Drawing mode active"), "The Rectangle tool did not turn off.")
    }

    /// The page bar's box count for the current page; 0 when it shows none.
    private func regionCount() -> Int {
        let label = app.staticTexts
            .matching(NSPredicate(format: "label MATCHES %@", "^[0-9]+ (?:box|boxes)$")).firstMatch
        guard label.exists, let head = label.label.split(separator: " ").first else { return 0 }
        return Int(head) ?? 0
    }

    private func waitUntil(_ timeout: TimeInterval, _ test: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if test() { return true }
            usleep(250_000)
        }
        return test()
    }

    // MARK: - The frames the exclusions read

    private func keyboardFrame() -> CGRect? {
        let keyboard = app.keyboards.firstMatch
        return keyboard.exists ? keyboard.frame : nil
    }
}
