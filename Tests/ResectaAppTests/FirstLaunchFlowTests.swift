import Testing
import Foundation
@testable import ResectaApp

// The first-launch sequence: the agreement under a key bumped for the 1.3.0
// terms (so a 1.2.0 install agrees again), then the first-run page once per
// version of it, then the app. The order is pure
// (`FirstLaunchFlow.screen`); the keys are read from a scratch defaults
// suite the way the app reads the standard one; the wiring is read from the
// sources, as the home screen's contract tests read theirs.

@Suite("First-launch flow")
struct FirstLaunchFlowTests {

    static let appPath = "Sources/ResectaApp/App/ResectaApp.swift"
    static let gatePath = "Sources/ResectaApp/Views/EULAGateView.swift"
    static let flowPath = "Sources/ResectaApp/App/FirstLaunchFlow.swift"

    // MARK: - Keys

    @Test("The agreement key is bumped past the one 1.0.0–1.2.0 shipped, which is now superseded")
    func agreementKeyBumped() {
        #expect(FirstLaunchFlow.agreementKey == "disclaimerAccepted_v2")
        #expect(FirstLaunchFlow.supersededAgreementKeys == ["disclaimerAccepted_v1"])
        #expect(!FirstLaunchFlow.supersededAgreementKeys.contains(FirstLaunchFlow.agreementKey))
    }

    // MARK: - Order

    @Test("A fresh install opens on the agreement")
    func freshInstall() {
        withScratchDefaults { defaults in
            #expect(screen(in: defaults) == .agreement)
        }
    }

    @Test("A 1.2.0 install (the old key accepted) opens on the agreement again")
    func upgradeFromAcceptedEarlierTerms() {
        withScratchDefaults { defaults in
            defaults.set(true, forKey: "disclaimerAccepted_v1")
            #expect(screen(in: defaults) == .agreement)
        }
    }

    @Test("Agree leads to the first-run page; Continue leads to the app, and a relaunch stays there")
    func agreeThenNoticeThenApp() {
        withScratchDefaults { defaults in
            defaults.set(true, forKey: FirstLaunchFlow.agreementKey)
            #expect(screen(in: defaults) == .notice)
            defaults.set(FirstLaunchFlow.currentNoticeVersion, forKey: FirstLaunchFlow.noticeVersionKey)
            #expect(screen(in: defaults) == .app)
            // A relaunch reads the same keys.
            #expect(screen(in: defaults) == .app)
        }
    }

    @Test("The first-run page shows once per version of it, after the agreement and never before it",
          arguments: [
            // agreement, version seen, current version, screen
            (false, nil as Int?, 1, FirstLaunchFlow.Screen.agreement),   // a new install
            (true, nil as Int?, 1, FirstLaunchFlow.Screen.notice),       // an update from 1.3.x, or a launch ended on the page
            (true, 1 as Int?, 1, FirstLaunchFlow.Screen.app),            // after Continue, and after an app update that leaves the page as it is
            (true, 1 as Int?, 2, FirstLaunchFlow.Screen.notice),         // the page's words raised: once more
            (true, 2 as Int?, 2, FirstLaunchFlow.Screen.app),
            (false, 1 as Int?, 1, FirstLaunchFlow.Screen.agreement),     // never the page before the agreement
          ])
    func noticeCases(agreement: Bool, seen: Int?, current: Int, want: FirstLaunchFlow.Screen) {
        #expect(FirstLaunchFlow.screen(agreementAccepted: agreement, noticeVersionSeen: seen,
                                       currentNoticeVersion: current) == want)
    }

    @Test("The first-run page's version is 1, and the app reads it through the flow")
    func noticeVersion() {
        #expect(FirstLaunchFlow.currentNoticeVersion == 1)
        #expect(FirstLaunchFlow.screen(agreementAccepted: true, noticeVersionSeen: 1) == .app)
    }

    // MARK: - The page's words

    @Test("The first-run page's paragraphs, switch name, tag, spoken name and hint are the Settings section's own")
    func noticeWordsAreSettings() {
        let page = FirstRunNoticeCopy.page()
        #expect(page.firstParagraph + "\n\n" + page.secondParagraph == RedactionBoxesCopy.footer())
        #expect(page.switchName == RedactionBoxesCopy.switchName)
        #expect(page.switchTag == RedactionBoxesCopy.betaTag)
        #expect(page.switchSpokenName == RedactionBoxesCopy.switchSpokenName)
        #expect(page.switchHint == RedactionBoxesCopy.switchHint)
    }

    @Test("The first-run page's own words: its title, the row to the full page, the off note and Continue")
    func noticeOwnWords() {
        let page = FirstRunNoticeCopy.page()
        #expect(page.title == "What Boxes Can Show")
        #expect(page.fullPageRow == page.title)
        #expect(page.offNote == RedactionBoxesCopy.switchName + " is off. You can turn it on here or later in Settings.")
        #expect(page.continueTitle == "Continue")
    }

    @Test("The developer's note does not come back: no view file and no seen-flag key under Sources")
    func noDeveloperNote() throws {
        #expect(!FileManager.default.fileExists(atPath: repoRoot()
            .appendingPathComponent("Sources/ResectaApp/Views/DeveloperNoteView.swift").path))
        let sources = try swiftFiles(under: repoRoot().appendingPathComponent("Sources"))
        for file in sources {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(!text.contains("developerNoteSeen"), "\(file.lastPathComponent) names the retired note's key")
        }
    }

    // MARK: - Wiring

    @Test("The app and the gate read the agreement key through FirstLaunchFlow; no other source names a versioned key")
    func keysHaveOneHome() throws {
        let app = try loadRepoFile(Self.appPath)
        let gate = try loadRepoFile(Self.gatePath)
        #expect(app.contains("@AppStorage(FirstLaunchFlow.agreementKey)"))
        #expect(gate.contains("@AppStorage(FirstLaunchFlow.agreementKey)"))
        #expect(gate.contains("FirstLaunchFlow.supersededAgreementKeys"), "Agree clears the superseded flags")
        let sources = try swiftFiles(under: repoRoot().appendingPathComponent("Sources"))
        for file in sources where !file.path.hasSuffix(Self.flowPath) {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(!text.contains("disclaimerAccepted_v"), "\(file.lastPathComponent) names a versioned agreement key")
        }
    }

    @Test("The root swaps on the flow's screen, and the gate fades under Reduce Motion")
    func rootGateWiring() throws {
        let app = try loadRepoFile(Self.appPath)
        #expect(app.contains("FirstLaunchFlow.screen("))
        #expect(app.contains("value: screen)"), "the swap animates on the screen, not on acceptance alone")
        #expect(app.contains("reduceMotion: reduceMotion"))
    }

    @Test("The first-run page's row opens What Boxes Can Show, the page Settings and the results open")
    func noticeOpensTheFullPage() throws {
        let app = try loadRepoFile(Self.appPath)
        #expect(app.contains("fullPage: .whatBoxesCanShow, onContinue: onNoticeContinue)"))
        #expect(!app.contains("fullPage: nil"), "the first-run page is built without its row to the full page")
    }

    @Test("Continue on the first-run page records the page's version and nothing else")
    func noticeContinueRecordsOnlyTheVersion() throws {
        let app = try loadRepoFile(Self.appPath)
        #expect(app.contains("onNoticeContinue: { noticeVersionSeen = FirstLaunchFlow.currentNoticeVersion }) {"))
        #expect(app.components(separatedBy: "noticeVersionSeen = ").count == 2, "the version seen is written in one place")
    }

    @Test("--uitesting passes the gate and the first-run page; --resetEULA and --seedLegacyAcceptance show the gate; --resetNotice shows the page")
    func launchHooks() throws {
        let app = try loadRepoFile(Self.appPath)
        #expect(app.contains("defaults.set(true, forKey: FirstLaunchFlow.agreementKey)"))
        #expect(app.contains("defaults.set(FirstLaunchFlow.currentNoticeVersion, forKey: FirstLaunchFlow.noticeVersionKey)"))
        let record = try #require(app.range(of: "defaults.set(FirstLaunchFlow.currentNoticeVersion, forKey: FirstLaunchFlow.noticeVersionKey)"))
        let clear = try #require(app.range(of: "defaults.removeObject(forKey: FirstLaunchFlow.noticeVersionKey)"))
        #expect(record.lowerBound < clear.lowerBound, "--resetNotice clears what --uitesting records")
        #expect(app.contains("\"--resetNotice\""))
        #expect(app.contains("defaults.set(false, forKey: FirstLaunchFlow.agreementKey)"))
        #expect(app.contains("\"--seedLegacyAcceptance\""))
        #expect(app.contains("\"--resetEULA\""))
        #expect(app.contains("\"--uitesting\""))
        let hooks = try #require(app.range(of: "private static func handleUITestLaunchArguments()"))
        let debugOpen = try #require(app.range(of: "#if DEBUG\n    /// Handle launch arguments for UI testing."))
        #expect(debugOpen.lowerBound < hooks.lowerBound, "the hooks stay DEBUG-only")
    }

    // MARK: - Helpers

    private func screen(in defaults: UserDefaults) -> FirstLaunchFlow.Screen {
        FirstLaunchFlow.screen(
            agreementAccepted: defaults.bool(forKey: FirstLaunchFlow.agreementKey),
            noticeVersionSeen: defaults.object(forKey: FirstLaunchFlow.noticeVersionKey) as? Int)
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
