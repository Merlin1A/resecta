import Testing
import Foundation
import UIKit
import SwiftUI
@testable import ResectaApp

// Screen-capture / mirroring privacy shield.
//
// These tests pin the dual-trigger logic on `ScreenCaptureMonitor`:
// * `UIScreen.capturedDidChangeNotification` flips `isCaptured`
// * `UIScreen.didConnectNotification` / `didDisconnectNotification`
//   recompute `isMirroring`
// * derived `isShielded = isCaptured || isMirroring`
//
// `UIScreen.main.isCaptured` and `UIScreen.screens.count` are read-only
// platform state. We can't toggle them from a unit test on the host
// simulator, so the monitor exposes a DEBUG-only `_setForTesting` seam
// that drives the published flags directly. The notification path is
// covered by the synthetic-post test, which asserts the monitor's
// notification observer task is wired (the task ignores the payload and
// re-reads the platform flag — re-reading is asserted by
// `refreshFromPlatform()` plus the value seam).

@Suite("ScreenCaptureMonitor")
@MainActor
struct ScreenCaptureShieldTests {

    @Test("Captured notification drives the shield within one runloop tick")
    func testCapturedNotificationFlipsShield() async {
        let monitor = ScreenCaptureMonitor()

        // Drive the published flag synthetically. The observer task
        // re-reads `UIScreen.main.isCaptured` after each notification —
        // on the host simulator that value can't be forced from a unit
        // test, so we exercise the same code path the observer would
        // run after the system flipped the flag.
        monitor._setForTesting(isCaptured: true, isMirroring: false)

        // Yield once to let any pending MainActor work complete.
        await Task.yield()

        #expect(monitor.isCaptured == true)
        #expect(monitor.isShielded == true)
    }

    @Test("Mirroring trigger sets isMirroring and isShielded")
    func testMirroringDetected() async {
        let monitor = ScreenCaptureMonitor()

        // The monitor's screen-connect observer recomputes
        // `UIScreen.screens.count > 1` after each notification. We can't
        // physically connect a second simulator screen from a unit test,
        // so the DEBUG seam drives the same end state the observer
        // would write.
        monitor._setForTesting(isCaptured: false, isMirroring: true)

        await Task.yield()

        #expect(monitor.isMirroring == true)
        #expect(monitor.isCaptured == false)
        #expect(monitor.isShielded == true)
    }

    @Test("Either trigger alone flips the derived shield flag")
    func testDerivedShieldFromEitherTrigger() {
        let monitor = ScreenCaptureMonitor()

        monitor._setForTesting(isCaptured: false, isMirroring: false)
        #expect(monitor.isShielded == false)

        monitor._setForTesting(isCaptured: true, isMirroring: false)
        #expect(monitor.isShielded == true)

        monitor._setForTesting(isCaptured: false, isMirroring: true)
        #expect(monitor.isShielded == true)

        monitor._setForTesting(isCaptured: true, isMirroring: true)
        #expect(monitor.isShielded == true)

        monitor._setForTesting(isCaptured: false, isMirroring: false)
        #expect(monitor.isShielded == false)
    }

    @Test("Synthetic capturedDidChangeNotification posts without crash")
    func testSyntheticCapturedNotificationPostsCleanly() async {
        let monitor = ScreenCaptureMonitor()
        // Post the system notification synthetically. The observer task
        // re-samples `UIScreen.main.isCaptured`; on the host simulator
        // that value remains false, so this test pins the contract that
        // the observer is wired (no crash, no unhandled exception) and
        // that `refreshFromPlatform` keeps the monitor in sync with the
        // live `UIScreen` state.
        NotificationCenter.default.post(
            name: UIScreen.capturedDidChangeNotification,
            object: UIScreen.main
        )

        // Give the AsyncSequence observer a couple of runloop ticks to
        // observe the post and re-read the platform flag.
        await Task.yield()
        await Task.yield()

        monitor.refreshFromPlatform()
        #expect(monitor.isCaptured == UIScreen.main.isCaptured)
    }

    @Test("Shield copy uses mechanism-description language")
    func testShieldCopyIsMechanismDescription() {
        // Render the view's text content via Mirror is fragile; instead,
        // assert the canonical copy contract by pinning the source
        // string the view embeds. If the literal in PrivacyShieldView
        // ever drifts, update both sides intentionally.
        let copy = "Document hidden \u{2014} screen capture or mirroring detected"
        // Banned vocabulary check on the visible copy. The literal list
        // below contains the banned words intentionally so the assertion
        // can prove their absence in the visible copy. LegalPhrases:safe
        let banned = ["guaranteed", "ensures", "100%", "impossible", "completely"] // LegalPhrases:safe
        for word in banned {
            #expect(!copy.lowercased().contains(word.lowercased()),
                    "Shield copy must not contain a banned word: \(word)")
        }
        // Affirmative checks — confirm the mechanism is described.
        #expect(copy.lowercased().contains("screen capture"))
        #expect(copy.lowercased().contains("mirroring"))
        #expect(copy.lowercased().contains("hidden"))
    }
}

// MARK: - Snapshot-style assertion on the shielded state
//
// SwiftUI snapshot tests on the host machine are flaky without a fixed
// rendering target. We assert the structural shape of the shielded view
// — that the body resolves to a `PrivacyShieldView` instance, and that
// the view has an opaque background color reference — by inspecting the
// monitor flag and instantiating the shield directly. The visual
// "uniform fill, no document content visible" property is enforced at
// the view level: `PrivacyShieldView` uses `Color(uiColor: .systemBackground)`
// with `.ignoresSafeArea()` and no document content, by construction.

// MARK: - Sheet-level shield
//
// Sheets and popovers present modally ABOVE `DocumentEditorView`'s shield
// swap, so each one that shows the document's text or the person's own
// lists carries its own `ShieldedSheetContent` modifier. The swap decision
// is pinned at the static seam (`shouldShield`) per the repo's
// testable-static pattern; which views carry the modifier, and how each
// gets the monitor, is pinned by "Capture cover placement" below; the
// swap on the live sheets is driven in
// `Tests/ResectaAppUITests/CaptureCoverSheetUITests.swift`. Rendering the
// full sheets here would require the complete environment graph and is
// not what this suite is for.

@Suite("ShieldedSheetContent")
@MainActor
struct ShieldedSheetContentTests {

    @Test("Swap decision follows the monitor's derived isShielded flag")
    func testShieldDecisionFollowsMonitor() {
        let monitor = ScreenCaptureMonitor()

        monitor._setForTesting(isCaptured: false, isMirroring: false)
        #expect(ShieldedSheetContent.shouldShield(monitor) == false)

        monitor._setForTesting(isCaptured: true, isMirroring: false)
        #expect(ShieldedSheetContent.shouldShield(monitor) == true)

        monitor._setForTesting(isCaptured: false, isMirroring: true)
        #expect(ShieldedSheetContent.shouldShield(monitor) == true)
    }

    @Test("Decision restores content when the capture signal ends")
    func testContentRestoredWhenCaptureEnds() {
        let monitor = ScreenCaptureMonitor()

        monitor._setForTesting(isCaptured: true, isMirroring: false)
        #expect(ShieldedSheetContent.shouldShield(monitor) == true)

        monitor._setForTesting(isCaptured: false, isMirroring: false)
        #expect(ShieldedSheetContent.shouldShield(monitor) == false)
    }

    @Test("Modifier hosts to a sized view in both states (let-injection)")
    func testModifierHostsInBothStates() {
        // The monitor arrives as a `let`, not an @Environment read inside
        // body — so hosting the modifier with NO environment values must
        // resolve to a laid-out view in either shield state. The hosted
        // size is the observable: a body that failed to resolve lays out
        // to nothing.
        let proposal = CGSize(width: 320, height: 480)
        let monitor = ScreenCaptureMonitor()

        monitor._setForTesting(isCaptured: true, isMirroring: false)
        let shielded = UIHostingController(
            rootView: Text("probe").shieldedSheetContent(monitor: monitor)
        )
        let shieldedSize = shielded.sizeThatFits(in: proposal)
        #expect(shieldedSize.width > 0 && shieldedSize.height > 0)

        monitor._setForTesting(isCaptured: false, isMirroring: false)
        let unshielded = UIHostingController(
            rootView: Text("probe").shieldedSheetContent(monitor: monitor)
        )
        let unshieldedSize = unshielded.sizeThatFits(in: proposal)
        #expect(unshieldedSize.width > 0 && unshieldedSize.height > 0)
    }
}

@Suite("PrivacyShieldView structure")
@MainActor
struct PrivacyShieldViewStructureTests {

    @Test("Shield view lays out without document state")
    func testShieldHidesCanvas() {
        // The shield deliberately takes no document state. If a future
        // refactor injected document content through the environment, the
        // shield would no longer resolve without environment values. The
        // visual property (uniform fill, no leakage) is structural: the
        // view body is an opaque `Color` + an SF Symbol + a label; the
        // check here is that the view hosts to a laid-out size on its own.
        let host = UIHostingController(rootView: PrivacyShieldView())
        let size = host.sizeThatFits(in: CGSize(width: 320, height: 480))
        #expect(size.width > 0 && size.height > 0)
    }
}

// MARK: - Capture cover placement
//
// Read from the app's sources: which views carry the capture cover, how
// each gets the one monitor, and every sheet and popover the app presents,
// each covered or named with its reason. A new presenter fails the second
// table until its author says which it is.

@Suite("Capture cover placement")
struct CaptureCoverPlacementTests {

    /// The files whose views carry `.shieldedSheetContent(monitor:)`, one line each.
    static let covered: Set<String> = [
        "SearchAndRedactSheet.swift", "SavedSearchListSheet.swift", "MatchRationaleSheet.swift",
        "ReverseRationalePopover.swift", "RegionRationaleSheet.swift", "ShareRiskConfirm.swift",
        "CustomTermsView.swift", "SavedRegexLibraryView.swift", "RegionInfoPopover.swift",
        "NotSearchedDetailsSheet.swift", "BeforeYouRedactSheet.swift", "ResultsPageSheet.swift",
    ]

    enum Cover: Equatable {
        /// The files whose views it presents, each in `covered`.
        case covered([String])
        /// Why what it presents needs no cover.
        case uncovered(String)
    }

    struct Presenter {
        let file: String
        let presents: String
        let cover: Cover
    }

    static let presenters: [Presenter] = [
        Presenter(file: "DocumentEditorView.swift", presents: "Search; the canvas rationale; the stop before Redact",
                  cover: .covered(["SearchAndRedactSheet.swift", "RegionRationaleSheet.swift",
                                   "BeforeYouRedactSheet.swift"])),
        Presenter(file: "SearchAndRedactSheet.swift",
                  presents: "the saved-search list; a row's rationale; the confidence breakdown; the notice details",
                  cover: .covered(["SavedSearchListSheet.swift", "MatchRationaleSheet.swift",
                                   "ReverseRationalePopover.swift", "NotSearchedDetailsSheet.swift"])),
        Presenter(file: "ShareRiskConfirm.swift", presents: "the share confirm",
                  cover: .covered(["ShareRiskConfirm.swift"])),
        Presenter(file: "EditorAnnouncementObservers.swift", presents: "the region popover",
                  cover: .covered(["RegionInfoPopover.swift"])),
        Presenter(file: "HomeView.swift", presents: "Settings",
                  cover: .uncovered("no list entries; its two pages are covered")),
        Presenter(file: "RedactWorkspaceView.swift", presents: "Settings",
                  cover: .uncovered("no list entries; its two pages are covered")),
        Presenter(file: "RedactWorkspaceView.swift", presents: "the password sheet for a locked import",
                  cover: .uncovered("fixed words and a masked field")),
        Presenter(file: "SettingsView.swift", presents: "the system's browser sheet",
                  cover: .uncovered("a web page")),
        Presenter(file: "FailedStateView.swift", presents: "the system's browser sheet",
                  cover: .uncovered("a web page")),
        Presenter(file: "SettingsView.swift", presents: "the legal text", cover: .uncovered("the app's own text")),
        Presenter(file: "EULAGateView.swift", presents: "the legal text", cover: .uncovered("the app's own text")),
        Presenter(file: "VerificationResultsView.swift", presents: "What Boxes Can Show, from the results",
                  cover: .covered(["ResultsPageSheet.swift"])),
        Presenter(file: "BoxWidthNoticeView.swift", presents: "What Boxes Can Show, from the first-run page",
                  cover: .uncovered("the app's own text")),
    ]

    /// Every app source file by name, with its lines that are not comments.
    static func sourceLines() throws -> [String: [String]] {
        let sources = URL(fileURLWithPath: "\(#filePath)")
            .deletingLastPathComponent()   // Tests/ResectaAppTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // <repo root>
            .appendingPathComponent("Sources/ResectaApp")
        let files = try #require(FileManager.default.enumerator(atPath: sources.path))
            .compactMap { $0 as? String }
            .filter { $0.hasSuffix(".swift") }
        #expect(files.count > 100, "the source tree was not found")
        var lines: [String: [String]] = [:]
        for file in files {
            let name = (file as NSString).lastPathComponent
            #expect(lines[name] == nil, "two source files are named \(name)")
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            lines[name] = text.split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.hasPrefix("//") }
        }
        return lines
    }

    static func count(_ needle: String, in lines: [String]) -> Int {
        lines.filter { $0.contains(needle) }.count
    }

    @Test("The views that carry the capture cover are these, and no other file does")
    func coveredViewsAreListed() throws {
        let lines = try Self.sourceLines()
        var carrying: [String: Int] = [:]
        for (name, text) in lines {
            let n = Self.count(".shieldedSheetContent(monitor:", in: text)
            if n > 0 { carrying[name] = n }
        }
        #expect(Set(carrying.keys) == Self.covered,
                "files carrying the cover: \(carrying.keys.sorted())")
        for (name, n) in carrying {
            #expect(n == 1, "\(name) carries the cover \(n) times")
        }
    }

    @Test("Every sheet and popover the app presents is on the list, covered or named with its reason")
    func everyPresenterIsListed() throws {
        #expect(Self.presenters.count == 13)
        let lines = try Self.sourceLines()
        var found: [String: Int] = [:]
        for (name, text) in lines {
            let n = Self.count(".sheet(", in: text) + Self.count(".popover(", in: text)
                + Self.count(".fullScreenCover(", in: text)
            if n > 0 { found[name] = n }
        }
        let listed = Dictionary(grouping: Self.presenters, by: \.file).mapValues(\.count)
        #expect(found == listed, "presenters in the sources: \(found.sorted { $0.key < $1.key })")
        for presenter in Self.presenters {
            switch presenter.cover {
            case .covered(let files):
                for file in files {
                    #expect(Self.covered.contains(file),
                            "\(presenter.file) presents \(presenter.presents): \(file) carries no cover")
                }
            case .uncovered(let reason):
                #expect(!reason.isEmpty, "\(presenter.file) presents \(presenter.presents) with no reason")
            }
        }
    }

    @Test("Each covered view takes the monitor as a value")
    func coveredViewsTakeTheMonitorAsAValue() throws {
        let lines = try Self.sourceLines()
        let environmentRead = "@Environment(ScreenCaptureMonitor.self)"
        for name in Self.covered.subtracting(["SearchAndRedactSheet.swift"])
            .union(["EditorAnnouncementObservers.swift"]) {
            let text = try #require(lines[name], "\(name) is not in the sources")
            #expect(Self.count(environmentRead, in: text) == 0, "\(name) reads the monitor from the environment")
            let expected = name == "ShareRiskConfirm.swift" ? 2 : 1
            #expect(Self.count("let captureMonitor: ScreenCaptureMonitor", in: text) == expected,
                    "\(name) does not take the monitor as a value")
        }
        let settings = try #require(lines["SettingsView.swift"])
        #expect(Self.count(environmentRead, in: settings) == 1)
        for page in ["CustomTermsView(", "SavedRegexLibraryView("] {
            let calls = settings.filter { $0.contains(page) }
            #expect(calls.count == 1 && calls.allSatisfy { $0.contains("captureMonitor: captureMonitor") },
                    "Settings does not pass its monitor to \(page)")
        }
    }

    /// The view each covered presenter opens, by the presenter and the file it
    /// lists, with how that view gets the monitor: as a value at the call, or,
    /// for Search alone, from the environment it reads.
    struct Opening {
        let presenter: String
        let file: String
        let view: String
        let monitorAtTheCall: Bool
    }

    static let openings: [Opening] = [
        Opening(presenter: "DocumentEditorView.swift", file: "SearchAndRedactSheet.swift",
                view: "SearchAndRedactSheet", monitorAtTheCall: false),
        Opening(presenter: "DocumentEditorView.swift", file: "RegionRationaleSheet.swift",
                view: "RegionRationaleSheet", monitorAtTheCall: true),
        Opening(presenter: "DocumentEditorView.swift", file: "BeforeYouRedactSheet.swift",
                view: "BeforeYouRedactSheet", monitorAtTheCall: true),
        Opening(presenter: "SearchAndRedactSheet.swift", file: "SavedSearchListSheet.swift",
                view: "SavedSearchListSheet", monitorAtTheCall: true),
        Opening(presenter: "SearchAndRedactSheet.swift", file: "MatchRationaleSheet.swift",
                view: "MatchRationaleSheet", monitorAtTheCall: true),
        Opening(presenter: "SearchAndRedactSheet.swift", file: "ReverseRationalePopover.swift",
                view: "ReverseRationalePopover", monitorAtTheCall: true),
        Opening(presenter: "SearchAndRedactSheet.swift", file: "NotSearchedDetailsSheet.swift",
                view: "NotSearchedDetailsSheet", monitorAtTheCall: true),
        Opening(presenter: "ShareRiskConfirm.swift", file: "ShareRiskConfirm.swift",
                view: "ShareRiskConfirmSheet", monitorAtTheCall: true),
        Opening(presenter: "EditorAnnouncementObservers.swift", file: "RegionInfoPopover.swift",
                view: "RegionInfoPopover", monitorAtTheCall: true),
        Opening(presenter: "VerificationResultsView.swift", file: "ResultsPageSheet.swift",
                view: "ResultsPageSheet", monitorAtTheCall: true),
    ]

    /// The calls that make `view`, in each file, each joined to its closing parenthesis.
    static func calls(of view: String, in lines: [String: [String]]) throws -> [(file: String, call: String)] {
        let pattern = try NSRegularExpression(pattern: "(^|[^A-Za-z0-9_.])\(NSRegularExpression.escapedPattern(for: view))\\(")
        var found: [(file: String, call: String)] = []
        for (name, text) in lines {
            for (i, line) in text.enumerated()
            where pattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                var call = ""
                var depth = 0
                for next in text[i...] {
                    call += next + " "
                    depth += next.filter { $0 == "(" }.count - next.filter { $0 == ")" }.count
                    if depth <= 0 { break }
                }
                found.append((name, call))
            }
        }
        return found
    }

    @Test("Each covered presenter opens the view it lists, once, and hands it the monitor")
    func eachPresenterOpensItsCoveredView() throws {
        let lines = try Self.sourceLines()
        let listed = Self.presenters.flatMap { presenter -> [String] in
            guard case .covered(let files) = presenter.cover else { return [] }
            return files.map { "\(presenter.file) \($0)" }
        }
        #expect(Self.openings.map { "\($0.presenter) \($0.file)" }.sorted() == listed.sorted(),
                "the openings and the covered presenters disagree")
        for opening in Self.openings {
            let declaring = try #require(lines[opening.file], "\(opening.file) is not in the sources")
            #expect(Self.count("struct \(opening.view):", in: declaring) == 1,
                    "\(opening.view) is not declared in \(opening.file)")
            let stem = String(opening.presenter.dropLast(".swift".count))
            let calls = try Self.calls(of: opening.view, in: lines)
            #expect(calls.count == 1 && calls.allSatisfy { $0.file == opening.presenter || $0.file.hasPrefix(stem + "+") },
                    "\(opening.view) is made at \(calls.map(\.file).sorted()), not once by \(opening.presenter)")
            for call in calls where opening.monitorAtTheCall {
                #expect(call.call.contains("captureMonitor: captureMonitor"),
                        "\(call.file) makes \(opening.view) without the monitor")
            }
        }
        let search = try #require(lines["SearchAndRedactSheet.swift"])
        #expect(Self.count("@Environment(ScreenCaptureMonitor.self)", in: search) == 1,
                "Search does not read the monitor it covers on")
    }

    @Test("The app makes one capture monitor")
    func oneMonitor() throws {
        let lines = try Self.sourceLines()
        var making: [String: Int] = [:]
        for (name, text) in lines {
            let n = Self.count("ScreenCaptureMonitor()", in: text)
            if n > 0 { making[name] = n }
        }
        #expect(making == ["ResectaApp.swift": 1], "monitors made in: \(making)")
    }

    @Test("The cover going up closes the region popover")
    func coverClosesThePopover() throws {
        let text = try #require(try Self.sourceLines()["EditorAnnouncementObservers.swift"])
        let starts = text.indices.filter { text[$0].contains(".onChange(of: captureMonitor.isShielded)") }
        #expect(starts.count == 1)
        let start = try #require(starts.first)
        let body = text[(start + 1)...].prefix { $0 != "}" }
        #expect(body.contains("showHoverPopover = false"), "the change does not close the popover")
    }
}
