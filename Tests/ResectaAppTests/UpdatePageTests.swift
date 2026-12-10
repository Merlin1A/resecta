import CryptoKit
import Testing
import Foundation
@testable import ResectaApp

// The update page: who sees it, when, and in what order. The decision is
// taken once, by the one reader of the page's state, from what an earlier
// version left stored (`FirstLaunchFlow.updatePage(in:)`); the order of the
// screens is pure (`FirstLaunchFlow.screen`). A launch here is that reader
// on a scratch defaults suite, as the app runs it on the standard one at
// start; Agree, the update page's Continue and the first-run page's Continue
// write what the app's own buttons write. The wiring is read from the
// sources, as `FirstLaunchFlowTests` reads it.

@Suite("Update page")
struct UpdatePageTests {

    typealias Screen = FirstLaunchFlow.Screen
    typealias PageState = FirstLaunchFlow.UpdatePageState

    static let appPath = "Sources/ResectaApp/App/ResectaApp.swift"
    static let flowPath = "Sources/ResectaApp/App/FirstLaunchFlow.swift"
    static let viewPath = "Sources/ResectaApp/Views/UpdatePageView.swift"
    static let copyPath = "Sources/ResectaApp/Models/UpdatePageCopy.swift"

    // MARK: - The key

    @Test("The page's state has its own key, three values and no others")
    func keyAndValues() {
        #expect(FirstLaunchFlow.updatePageKey == "updatePage.searchableRemoved")
        #expect(PageState.allCases.map(\.rawValue) == ["notOwed", "owed", "seen"])
        #expect(FirstLaunchFlow.updatePageKey != FirstLaunchFlow.agreementKey)
        #expect(FirstLaunchFlow.updatePageKey != FirstLaunchFlow.noticeVersionKey)
        #expect(!FirstLaunchFlow.supersededAgreementKeys.contains(FirstLaunchFlow.updatePageKey))
    }

    // MARK: - The decision (pure)

    @Test("The decision: a stored value is kept; otherwise owed when the agreement was accepted or a superseded key is present",
          arguments: [
            // stored, agreement accepted, superseded key present, decision (nil: keep the stored value)
            (nil as String?, false, false, PageState.notOwed as PageState?),   // U1, U8: a new install
            (nil as String?, true, false, PageState.owed as PageState?),       // U2, U6: from 1.3.1, or a pre-release 1.4.0
            (nil as String?, false, true, PageState.owed as PageState?),       // U3: from 1.0.0 to 1.2.0
            (nil as String?, true, true, PageState.owed as PageState?),
            ("notOwed" as String?, true, false, nil as PageState?),        // U4: never decided again
            ("notOwed" as String?, false, true, nil as PageState?),
            ("owed" as String?, false, false, nil as PageState?),          // U5
            ("seen" as String?, false, false, nil as PageState?),          // U9
            ("seen" as String?, true, true, nil as PageState?),
            ("later" as String?, false, false, nil as PageState?),         // U7: kept as stored
          ])
    func decision(stored: String?, agreement: Bool, superseded: Bool, want: PageState?) {
        #expect(FirstLaunchFlow.updatePageDecision(
            stored: stored, agreementAccepted: agreement, supersededKeyPresent: superseded) == want)
    }

    @Test("A stored value reads as itself; anything else reads as owed")
    func reading() {
        #expect(PageState(stored: "notOwed") == .notOwed)
        #expect(PageState(stored: "owed") == .owed)
        #expect(PageState(stored: "seen") == .seen)
        #expect(PageState(stored: "later") == .owed)
        #expect(PageState(stored: "Seen") == .owed)
        #expect(PageState(stored: 2) == .owed)
        #expect(PageState(stored: true) == .owed)
    }

    // MARK: - The order (pure)

    @Test("The update page comes after the agreement, before the first-run page, and only while it is owed",
          arguments: [
            // agreement, first-run version seen, update page, screen
            (false, nil as Int?, PageState.owed, Screen.agreement),    // never before the agreement
            (false, 1 as Int?, PageState.owed, Screen.agreement),
            (true, nil as Int?, PageState.owed, Screen.update),         // then the first-run page
            (true, 1 as Int?, PageState.owed, Screen.update),           // a pre-release 1.4.0: then the app
            (true, nil as Int?, PageState.seen, Screen.notice),
            (true, 1 as Int?, PageState.seen, Screen.app),
            (true, nil as Int?, PageState.notOwed, Screen.notice),
            (true, 1 as Int?, PageState.notOwed, Screen.app),
            (false, nil as Int?, PageState.notOwed, Screen.agreement),
          ])
    func order(agreement: Bool, seen: Int?, page: PageState, want: Screen) {
        #expect(FirstLaunchFlow.screen(agreementAccepted: agreement, noticeVersionSeen: seen, updatePage: page) == want)
    }

    // MARK: - Cases, launch by launch

    @Test("U1: a new install gets the agreement, the first-run page and the app, and never the update page")
    func u1NewInstall() {
        withScratchDefaults { defaults in
            #expect(walk(defaults) == [.agreement, .notice, .app])
            #expect(defaults.string(forKey: FirstLaunchFlow.updatePageKey) == "notOwed")
            #expect(walk(defaults) == [.app])
        }
    }

    @Test("U1 then U4: a new install that agrees and closes the app is never taken for an updater later")
    func u1u4NewInstallAgreesThenRelaunches() {
        withScratchDefaults { defaults in
            #expect(launch(defaults) == .agreement)
            agree(defaults)                       // the app is closed on the first-run page
            #expect(walk(defaults) == [.notice, .app])
            #expect(walk(defaults) == [.app])
            #expect(defaults.string(forKey: FirstLaunchFlow.updatePageKey) == "notOwed")
        }
    }

    @Test("U2: from 1.3.1, the update page, then the first-run page, then the app; once")
    func u2From131() {
        withScratchDefaults { defaults in
            defaults.set(true, forKey: FirstLaunchFlow.agreementKey)
            #expect(walk(defaults) == [.update, .notice, .app])
            #expect(defaults.string(forKey: FirstLaunchFlow.updatePageKey) == "seen")
            #expect(walk(defaults) == [.app])
        }
    }

    @Test("U3: from 1.0.0 to 1.2.0, the agreement, the update page, the first-run page, the app; once")
    func u3From120() {
        withScratchDefaults { defaults in
            defaults.set(true, forKey: "disclaimerAccepted_v1")
            #expect(walk(defaults) == [.agreement, .update, .notice, .app])
            #expect(defaults.object(forKey: "disclaimerAccepted_v1") == nil, "Agree clears the superseded key")
            #expect(walk(defaults) == [.app])
        }
    }

    @Test("U3b: a superseded key counts by its presence: present but false, the page is owed")
    func u3bSupersededPresentButFalse() {
        withScratchDefaults { defaults in
            defaults.set(false, forKey: "disclaimerAccepted_v1")
            #expect(walk(defaults) == [.agreement, .update, .notice, .app])
            #expect(walk(defaults) == [.app])
        }
    }

    @Test("U4: a stored notOwed stays notOwed with the agreement now accepted")
    func u4NotOwedStays() {
        withScratchDefaults { defaults in
            defaults.set("notOwed", forKey: FirstLaunchFlow.updatePageKey)
            defaults.set(true, forKey: FirstLaunchFlow.agreementKey)
            defaults.set(true, forKey: "disclaimerAccepted_v1")
            #expect(walk(defaults) == [.notice, .app])
            #expect(defaults.string(forKey: FirstLaunchFlow.updatePageKey) == "notOwed")
        }
    }

    @Test("U5: owed stays owed at every launch until Continue; seen never goes back")
    func u5OwedUntilContinue() {
        withScratchDefaults { defaults in
            defaults.set(true, forKey: FirstLaunchFlow.agreementKey)
            for _ in 0..<3 {   // the app closed with the page up
                #expect(launch(defaults) == .update)
            }
            #expect(defaults.string(forKey: FirstLaunchFlow.updatePageKey) == "owed")
            _ = FirstLaunchFlow.recordUpdatePageSeen(in: defaults)
            for agreement in [true, false] {
                defaults.set(agreement, forKey: FirstLaunchFlow.agreementKey)
                defaults.set(true, forKey: "disclaimerAccepted_v1")
                #expect(launch(defaults) != .update)
                #expect(defaults.string(forKey: FirstLaunchFlow.updatePageKey) == "seen")
            }
        }
    }

    @Test("U6: a pre-release 1.4.0 (the first-run page already seen) gets the update page, then the app; once")
    func u6PreRelease140() {
        withScratchDefaults { defaults in
            defaults.set(true, forKey: FirstLaunchFlow.agreementKey)
            defaults.set(1, forKey: FirstLaunchFlow.noticeVersionKey)
            #expect(walk(defaults) == [.update, .app])
            #expect(walk(defaults) == [.app])
        }
    }

    @Test("U7: a stored value that is none of the three is kept, reads as owed, and Continue writes seen")
    func u7Unreadable() {
        withScratchDefaults { defaults in
            for stored in ["later", 2] as [Any] {
                defaults.set(stored, forKey: FirstLaunchFlow.updatePageKey)
                defaults.set(true, forKey: FirstLaunchFlow.agreementKey)
                defaults.removeObject(forKey: FirstLaunchFlow.noticeVersionKey)
                #expect(launch(defaults) == .update)
                #expect(defaults.object(forKey: FirstLaunchFlow.updatePageKey).map { "\($0)" } == "\(stored)",
                        "the read rewrote the value")
                #expect(walk(defaults) == [.update, .notice, .app])
                #expect(defaults.string(forKey: FirstLaunchFlow.updatePageKey) == "seen")
            }
        }
    }

    @Test("U8: the agreement key present but not accepted, and no superseded key: a new install")
    func u8AgreementPresentNotAccepted() {
        withScratchDefaults { defaults in
            defaults.set(false, forKey: FirstLaunchFlow.agreementKey)
            #expect(walk(defaults) == [.agreement, .notice, .app])
            #expect(defaults.string(forKey: FirstLaunchFlow.updatePageKey) == "notOwed")
        }
    }

    @Test("U9: seen stays seen when the agreement is asked again")
    func u9SeenWithAgreementAgain() {
        withScratchDefaults { defaults in
            defaults.set("seen", forKey: FirstLaunchFlow.updatePageKey)
            defaults.set(true, forKey: "disclaimerAccepted_v1")
            #expect(walk(defaults) == [.agreement, .notice, .app])
            #expect(defaults.string(forKey: FirstLaunchFlow.updatePageKey) == "seen")
        }
    }

    @Test("The reader never reads an absent key: it decides and stores first")
    func readerDecides() {
        withScratchDefaults { defaults in
            #expect(defaults.object(forKey: FirstLaunchFlow.updatePageKey) == nil)
            #expect(FirstLaunchFlow.updatePage(in: defaults) == .notOwed)
            #expect(defaults.string(forKey: FirstLaunchFlow.updatePageKey) == "notOwed")
        }
    }

    // MARK: - Wiring

    @Test("The decision stands in the app's init, outside the Debug-only code, after the test hooks and before any store")
    func decisionPlacement() throws {
        let app = try loadRepoFile(Self.appPath)
        let initStart = try #require(app.range(of: "    init() {\n"))
        let hooksEnd = try #require(app.range(of: "Self.handleUITestLaunchArguments()\n        #endif\n"))
        let decision = try #require(app.range(of: "_updatePage = State(initialValue: FirstLaunchFlow.updatePage(in: .standard))"))
        let firstStore = try #require(app.range(of: "let regexStore = SavedRegexStore()"))
        #expect(initStart.lowerBound < hooksEnd.lowerBound)
        #expect(hooksEnd.upperBound <= decision.lowerBound, "the decision comes after the test hooks")
        #expect(decision.upperBound < firstStore.lowerBound, "the decision comes before any store is made")
        // Every #if opened in the init before the decision is closed before it.
        let lead = Self.trimmedLines(String(app[initStart.lowerBound..<decision.lowerBound]))
        #expect(lead.filter { $0.hasPrefix("#if") }.count == lead.filter { $0 == "#endif" }.count,
                "the decision sits inside conditional code")
        #expect(app.components(separatedBy: "FirstLaunchFlow.updatePage(in: .standard)").count - 1 == 1, "one read, at launch")
    }

    @Test("The root is drawn from the decided state, and only the update page's Continue writes seen")
    func continueWiring() throws {
        let app = try loadRepoFile(Self.appPath)
        #expect(app.contains("updatePage: updatePage),"), "the screen rule is given the decided state")
        #expect(app.contains("onUpdateContinue: { updatePage = FirstLaunchFlow.recordUpdatePageSeen(in: .standard) },"))
        #expect(app.contains("case .update:\n                UpdatePageView(copy: UpdatePageCopy.page(), onContinue: onUpdateContinue)"))
        #expect(app.components(separatedBy: "recordUpdatePageSeen(").count - 1 == 1)
        #expect(app.components(separatedBy: " updatePage = ").count - 1 == 1, "the state is set in one place after launch")
    }

    @Test("Only the flow names the page's key; the test hooks write it through the flow, and only in Debug")
    func keyHasOneHome() throws {
        let sources = try swiftFiles(under: repoRoot().appendingPathComponent("Sources"))
        for file in sources where !file.path.hasSuffix(Self.flowPath) {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(!text.contains("updatePage.searchableRemoved"), "\(file.lastPathComponent) names the update page's key")
        }
        let app = try loadRepoFile(Self.appPath)
        let hooks = try #require(app.range(of: "private static func handleUITestLaunchArguments()"))
        let hooksClose = try #require(app.range(of: "    #endif\n", range: hooks.upperBound..<app.endIndex))
        let hookBody = app[hooks.upperBound..<hooksClose.lowerBound]
        for line in Self.trimmedLines(app) where line.contains("forKey: FirstLaunchFlow.updatePageKey") {
            #expect(hookBody.contains(line), "\(line) writes the key outside the Debug test hooks")
        }
    }

    @Test("--undecidedUpdatePage clears the state after every other hook; the three first-launch hooks write notOwed")
    func testHooks() throws {
        let app = try loadRepoFile(Self.appPath)
        let notOwed = try #require(app.range(of:
            "if [\"--uitesting\", \"--resetEULA\", \"--seedLegacyAcceptance\"].contains(where: { CommandLine.arguments.contains($0) }) {\n            defaults.set(FirstLaunchFlow.UpdatePageState.notOwed.rawValue, forKey: FirstLaunchFlow.updatePageKey)"))
        let resetNotice = try #require(app.range(of: "if CommandLine.arguments.contains(\"--resetNotice\") {"))
        let undecided = try #require(app.range(of: "if CommandLine.arguments.contains(\"--undecidedUpdatePage\") {"))
        let clear = try #require(app.range(of: "defaults.removeObject(forKey: FirstLaunchFlow.updatePageKey)"))
        #expect(notOwed.upperBound < resetNotice.lowerBound)
        #expect(resetNotice.upperBound < undecided.lowerBound, "the state is cleared after the hooks that write it")
        #expect(undecided.upperBound < clear.lowerBound)
    }

    // MARK: - The page

    @Test("The page draws only the words it is given, all from its own copy file")
    func wordsInOneFile() throws {
        let quoted = Self.codeLines(try loadRepoFile(Self.viewPath)).filter {
            !$0.contains("accessibilityIdentifier(") && $0.contains("\"")
        }
        #expect(quoted.isEmpty, "lines with words of the view's own: \(quoted)")
        let page = UpdatePageCopy.page()
        #expect(page.title == UpdatePageCopy.title)
        #expect(page.paragraphs == UpdatePageCopy.paragraphs)
        #expect(!page.paragraphs.isEmpty)
        #expect(page.continueTitle == "Continue")
        #expect(page.continueTitle == FirstRunNoticeCopy.continueTitle, "the button reads as the first-run page's")
    }

    @Test("The page's words are exactly its text: the title, three paragraphs and Continue, by SHA-256")
    func wordsExactly() {
        let page = UpdatePageCopy.page()
        let text = ([page.title] + page.paragraphs + [page.continueTitle]).joined(separator: "\n\n") + "\n"
        let digest = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        #expect(digest == "570ba7f79e9a1595822f28b6303a296ec75541148ebaab336d2072707c29ada2")
        #expect(page.paragraphs.count == 3)
        #expect(text.utf8.count == 949)
    }

    @Test("The page never shrinks its type, cuts a word, holds back Continue, announces anything or links out")
    func nothingCutOrAnnounced() throws {
        let source = Self.codeLines(try loadRepoFile(Self.viewPath)).joined(separator: "\n")
        for word in ["lineLimit", "minimumScaleFactor", "truncationMode", ".disabled(", "allowsHitTesting(false)",
                     "AccessibilityNotification", "UIAccessibility.post", "Link(", "openURL", "Image(", "@AppStorage",
                     "UserDefaults", "interactiveDismissDisabled"] {
            #expect(!source.contains(word), "the view holds \(word)")
        }
        #expect(source.contains(".accessibilityAddTraits(.isHeader)"), "the title is a heading")
        #expect(source.components(separatedBy: "Button(").count - 1 == 1, "one button")
    }

    // MARK: - Helpers

    /// One launch: the reader decides (once) and reads, then the screen shown first.
    private func launch(_ defaults: UserDefaults) -> Screen {
        screen(defaults, FirstLaunchFlow.updatePage(in: defaults))
    }

    /// One launch walked to the app, pressing each screen's one button as it comes: the screens in order.
    private func walk(_ defaults: UserDefaults) -> [Screen] {
        var page = FirstLaunchFlow.updatePage(in: defaults)
        var shown: [Screen] = []
        while shown.count < 6 {
            let next = screen(defaults, page)
            shown.append(next)
            switch next {
            case .agreement: agree(defaults)
            case .update: page = FirstLaunchFlow.recordUpdatePageSeen(in: defaults)
            case .notice: defaults.set(FirstLaunchFlow.currentNoticeVersion, forKey: FirstLaunchFlow.noticeVersionKey)
            case .app: return shown
            }
        }
        return shown
    }

    private func screen(_ defaults: UserDefaults, _ page: PageState) -> Screen {
        FirstLaunchFlow.screen(
            agreementAccepted: defaults.bool(forKey: FirstLaunchFlow.agreementKey),
            noticeVersionSeen: defaults.object(forKey: FirstLaunchFlow.noticeVersionKey) as? Int,
            updatePage: page)
    }

    /// What the gate's Agree writes (`EULAGateView`).
    private func agree(_ defaults: UserDefaults) {
        defaults.set(true, forKey: FirstLaunchFlow.agreementKey)
        for key in FirstLaunchFlow.supersededAgreementKeys {
            defaults.removeObject(forKey: key)
        }
    }

    static func trimmedLines(_ text: String) -> [String] {
        text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func codeLines(_ text: String) -> [String] {
        trimmedLines(text).filter { !$0.hasPrefix("//") }
    }

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)")
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func loadRepoFile(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func swiftFiles(under root: URL) throws -> [URL] {
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        return walker.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }
}

/// Fails while the update page carries placeholder words: they can never ship.
@Suite("Update page words")
struct UpdatePageCopyTests {
    @Test("The update page carries approved words: no placeholder is left")
    func noPlaceholder() throws {
        let page = UpdatePageCopy.page()
        for text in [page.title, page.continueTitle] + page.paragraphs {
            #expect(!text.localizedCaseInsensitiveContains("placeholder"), "placeholder words on the update page: \(text)")
        }
        let file = try String(contentsOf: URL(fileURLWithPath: "\(#filePath)")
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(UpdatePageTests.copyPath), encoding: .utf8)
        #expect(!file.localizedCaseInsensitiveContains("placeholder"), "the update page's copy file still says placeholder")
    }
}
