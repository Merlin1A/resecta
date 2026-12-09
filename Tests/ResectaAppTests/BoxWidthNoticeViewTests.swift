import Testing
import Foundation
import SwiftUI
import UIKit
@testable import ResectaApp

// The first-run page's view: its rows, its fallback when the words do not fit
// one screen, the layout values it copies from the agreement gate, and what
// its source may not hold. The page's words come from the Settings section's
// copy where the app already has them; a row whose words are not yet in the
// app is filled with a neutral word to the same length, so the fit is
// measured at the right size and no unshipped sentence enters a test.

@Suite("First-run page")
struct BoxWidthNoticeViewTests {

    static let viewPath = "Sources/ResectaApp/Views/BoxWidthNoticeView.swift"
    static let gatePath = "Sources/ResectaApp/Views/EULAGateView.swift"
    static let tagPath = "Sources/ResectaApp/Views/BetaTaggedName.swift"

    /// A neutral filler of the given length.
    static func filler(length: Int) -> String {
        String(String(repeating: "word ", count: length / 5 + 1).prefix(length))
    }

    static func sampleCopy(measured: [MeasuredLineKinds.Kind] = []) -> BoxWidthNoticeView.Copy {
        BoxWidthNoticeView.Copy(
            title: "What Boxes Can Show",
            firstParagraph: RedactionBoxesCopy.widthParagraph,
            secondParagraph: RedactionBoxesCopy.switchParagraph(measured: measured),
            switchName: RedactionBoxesCopy.switchName,
            switchTag: RedactionBoxesCopy.betaTag,
            switchSpokenName: RedactionBoxesCopy.switchSpokenName,
            switchHint: nil,
            offNote: filler(length: 71),
            fullPageRow: "What Boxes Can Show",
            continueTitle: "Continue")
    }

    // MARK: - Rows

    @Test("The first-run page lists the switch, then the off note only while the switch is off, then the full page only when there is one")
    func rows() {
        let cases: [(Bool, Bool, [BoxWidthNoticeView.Row])] = [
            (false, false, [.boxSwitch, .offNote]),
            (false, true, [.boxSwitch, .offNote, .fullPage]),
            (true, false, [.boxSwitch]),
            (true, true, [.boxSwitch, .fullPage]),
        ]
        #expect(cases.count == 4)
        for (on, page, want) in cases {
            #expect(BoxWidthNoticeView.rows(switchOn: on, fullPageGiven: page) == want, "switch on \(on), full page \(page)")
        }
        #expect(BoxWidthNoticeView.rowMinHeight >= ResectaTokens.TouchTarget.minimum)
    }

    // MARK: - Fit

    @Test("The first-run page leaves its tile out before it lets the page scroll")
    func fitSteps() {
        let cases: [(Int, Int, BoxWidthNoticeView.Fit)] = [
            (0, 700, .whole), (600, 0, .whole),
            (628, 700, .whole), (629, 700, .withoutTile),
            (700, 700, .withoutTile), (701, 700, .scrolls),
        ]
        #expect(cases.count == 6)
        #expect(BoxWidthNoticeView.tileBlock == 72)
        for (column, screen, want) in cases {
            #expect(BoxWidthNoticeView.fit(columnWithoutTile: column, firstScreen: screen) == want, "column \(column), screen \(screen)")
        }
        var falls = 0
        for screen in 1...300 {
            var last = BoxWidthNoticeView.fit(columnWithoutTile: 1, firstScreen: screen).rawValue
            for column in 2...300 {
                let step = BoxWidthNoticeView.fit(columnWithoutTile: column, firstScreen: screen).rawValue
                if step < last { falls += 1 }
                last = step
            }
        }
        #expect(falls == 0, "the step fell as the column grew \(falls) times")
    }

    @Test("The tile shows at the ordinary text sizes and only when the page fits with it")
    func tileCells() {
        #expect(DynamicTypeSize.allCases.count == 12)
        #expect(BoxWidthNoticeView.Fit.allCases.count == 3)
        var shown = 0
        for size in DynamicTypeSize.allCases {
            for step in BoxWidthNoticeView.Fit.allCases where BoxWidthNoticeView.showsTile(at: size, fit: step) {
                #expect(step == .whole && !size.isAccessibilitySize)
                shown += 1
            }
        }
        #expect(shown == 7)
    }

    @Test("The first-run page's symbols are ones the system has")
    func symbolExists() throws {
        let source = try loadRepoFile(Self.viewPath)
        let names = source.components(separatedBy: "Image(systemName: \"").dropFirst()
            .compactMap { $0.split(separator: "\"", maxSplits: 1).first.map(String.init) }
        #expect(names.count == 2, "the view's symbols: \(names)")
        for name in names {
            #expect(UIImage(systemName: name) != nil, "the system has no symbol \(name)")
        }
    }

    // MARK: - Measured fit

    /// A record, not a gate: with today's words the page is taller than an iPhone 17's first screen at the
    /// default size (796 against 695 points when measured), so it takes the designed fallback and scrolls under
    /// Continue. What the fallback promises is gated on screen, at the default size, by the first-run page's UI test.
    @Test("A record of the first-run page's measure at the default text size")
    @MainActor
    func measuredAtDefaultSize() throws {
        let measure = try Self.measure(copy: Self.sampleCopy(), size: .large)
        print("first-run page measure, default size: column \(measure.column), first screen \(measure.screen), step \(measure.step)")
        let measured = try Self.measure(copy: Self.sampleCopy(measured: MeasuredLineKinds.Kind.allCases), size: .large)
        print("first-run page measure, default size, with the measured sentence: column \(measured.column), first screen \(measured.screen), step \(measured.step)")
    }

    @Test("At the largest text size the first-run page scrolls under Continue")
    @MainActor
    func scrollsAtLargestSize() throws {
        let measure = try Self.measure(copy: Self.sampleCopy(), size: .accessibility5)
        print("first-run page measure, largest size: column \(measure.column), first screen \(measure.screen), step \(measure.step)")
        #expect(measure.step == .scrolls)
    }

    // MARK: - Source pins

    /// The gate's lines the page copies, each trimmed of its leading spaces.
    static let gateLines = [
        "horizontalSizeClass == .regular",
        "? ResectaTokens.BrandedSurface.panelMaxWidthRegular",
        ": ResectaTokens.BrandedSurface.panelMaxWidthCompact",
        "VStack(spacing: ResectaTokens.Spacing.md) {",
        ".isAccessibilitySize",
        ".padding(.bottom, ResectaTokens.Spacing.xs)",
        ".font(.title2.weight(.semibold))",
        ".multilineTextAlignment(.center)",
        ".accessibilityAddTraits(.isHeader)",
        ".foregroundStyle(.primary)",
        ".multilineTextAlignment(.leading)",
        ".frame(maxWidth: .infinity, alignment: .leading)",
        ".frame(maxWidth: columnMaxWidth)",
        ".padding(.horizontal, ResectaTokens.Spacing.md)",
        ".padding(.vertical, ResectaTokens.HomeEntry.verticalPad)",
        ".frame(maxWidth: .infinity, minHeight: viewportHeight, alignment: .center)",
        "geometry.containerSize.height",
        "viewportHeight = max(0, height)",
        ".scrollBounceBehavior(.basedOnSize)",
        ".scrollEdgeEffectStyle(.soft, for: .bottom)",
        ".safeAreaBar(edge: .bottom) {",
        ".frame(maxWidth: .infinity)",
        ".buttonStyle(.borderedProminent)",
        ".controlSize(.large)",
        ".tint(ResectaTokens.BrandTeal.fill)",
        ".frame(maxWidth: columnMaxWidth)",
        ".padding(.horizontal, ResectaTokens.Spacing.md)",
        ".padding(.vertical, ResectaTokens.Spacing.md)",
        ".background(Color(.systemGroupedBackground).ignoresSafeArea())",
    ]

    @Test("Each layout value the first-run page copies from the agreement gate still stands in both files")
    func gateValuesStand() throws {
        #expect(Self.gateLines.count == 29)
        #expect(Set(Self.gateLines).count == 27)
        let gate = Self.trimmedLines(try loadRepoFile(Self.gatePath))
        let page = Self.trimmedLines(try loadRepoFile(Self.viewPath))
        for line in Set(Self.gateLines).sorted() {
            #expect(Self.holds(gate, line), "the agreement gate changed this value; the first-run page copies it and must follow: \(line)")
            #expect(Self.holds(page, line), "the first-run page no longer copies this value of the agreement gate: \(line)")
        }
    }

    @Test("The first-run page draws only the words it is given")
    func noWordsOfItsOwn() throws {
        let quoted = Self.codeLines(try loadRepoFile(Self.viewPath)).filter {
            !$0.contains("accessibilityIdentifier(") && !$0.contains("systemName:") && $0.contains("\"")
        }
        #expect(quoted.isEmpty, "lines with words of the view's own: \(quoted)")
    }

    @Test("Nothing on the first-run page sets the switch but the person's own toggle")
    func onlyTheToggleSetsTheSwitch() throws {
        let source = Self.codeLines(try loadRepoFile(Self.viewPath)).joined(separator: "\n")
        #expect(source.components(separatedBy: "isOn: $boxesAcrossColumn").count - 1 == 1)
        #expect(!source.contains("boxesAcrossColumn ="))
        #expect(!source.contains("boxesAcrossColumn.toggle("))
    }

    @Test("The first-run page never shrinks its type, cuts a word, holds back Continue or announces anything")
    func nothingCutOrAnnounced() throws {
        let source = Self.codeLines(try loadRepoFile(Self.viewPath)).joined(separator: "\n")
        for word in ["lineLimit", "minimumScaleFactor", "truncationMode", ".disabled(", "allowsHitTesting(false)",
                     "AccessibilityNotification", "UIAccessibility.post"] {
            #expect(!source.contains(word), "the view holds \(word)")
        }
    }

    @Test("The switch's name and its tag are never shrunk or cut")
    func tagNeverCut() throws {
        let source = Self.codeLines(try loadRepoFile(Self.tagPath)).joined(separator: "\n")
        for word in ["lineLimit", "minimumScaleFactor", "truncationMode"] {
            #expect(!source.contains(word), "the tagged name holds \(word)")
        }
    }

    // MARK: - Helpers

    struct Measure {
        let column: Int
        let screen: Int
        let step: BoxWidthNoticeView.Fit
    }

    /// Host the column and the bar in a key window the size of the test
    /// host's screen and read the first screen as the gate's scroll view
    /// sees it: the window less its top and bottom safe areas and the bar.
    @MainActor
    static func measure(copy: BoxWidthNoticeView.Copy, size: DynamicTypeSize) throws -> Measure {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.screen.bounds
        let column = UIHostingController(rootView: BoxWidthNoticeColumn(
            copy: copy, boxesAcrossColumn: .constant(false), fullPageGiven: true, showsTile: false,
            columnMaxWidth: ResectaTokens.BrandedSurface.panelMaxWidthCompact, openFullPage: {})
            .environment(\.dynamicTypeSize, size))
        let bar = UIHostingController(rootView: BoxWidthNoticeBar(
            title: copy.continueTitle, columnMaxWidth: ResectaTokens.BrandedSurface.panelMaxWidthCompact, action: {})
            .environment(\.dynamicTypeSize, size))
        window.rootViewController = column
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        defer { window.isHidden = true }
        let insets = window.safeAreaInsets
        try #require(insets.top > 0 && insets.bottom > 0, "the hosted window has no safe areas to measure against")
        let fitting = CGSize(width: window.bounds.width, height: UIView.layoutFittingExpandedSize.height)
        let columnHeight = column.sizeThatFits(in: fitting).height
        let barHeight = bar.sizeThatFits(in: fitting).height
        let screen = window.bounds.height - insets.top - insets.bottom - barHeight
        try #require(columnHeight > 0 && screen > 0)
        let wholeColumn = Int(columnHeight.rounded(.up))
        let firstScreen = Int(screen.rounded(.down))
        return Measure(column: wholeColumn, screen: firstScreen,
                       step: BoxWidthNoticeView.fit(columnWithoutTile: wholeColumn, firstScreen: firstScreen))
    }

    static func trimmedLines(_ text: String) -> [String] {
        text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// A line holds a value when it is the value, or (for a fragment that
    /// starts with a dot and is not a whole modifier) contains it.
    static func holds(_ lines: [String], _ value: String) -> Bool {
        value == ".isAccessibilitySize" ? lines.contains { $0.contains(value) } : lines.contains(value)
    }

    /// The source's lines with comment lines dropped.
    static func codeLines(_ text: String) -> [String] {
        trimmedLines(text).filter { !$0.hasPrefix("//") && !$0.hasPrefix("///") }
    }

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)")
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func loadRepoFile(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }
}
