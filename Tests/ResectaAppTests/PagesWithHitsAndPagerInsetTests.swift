import Testing
import SwiftUI
@testable import ResectaApp

// Two pure-function contracts pinned without a
// SwiftUI host:
//
//   (a) The "N pages · M with hits" orientation line beneath the
//       search sheet's header chrome: exact text (singular/plural),
//       the completed-run-with-results gate, and the distinct-page
//       derivation shared by both Search's unfiltered results and
//       Scan review's staged detections.
//   (b) The bottom-chrome layout model (`ParkedChromeLayout`): the
//       page bar's mount rule (it stays while the sheet is parked at
//       the compact float, with or without a live result walk), the
//       parked-canvas inset, the toast clearance and the hint-capsule
//       lift — one truth table, including the park-with-no-query
//       boundary the compact-float draw tests rely on.

@Suite("Pages-with-hits header line")
@MainActor
struct PagesWithHitsLineTests {

    @Test("Text: plural default, singular page count, \"with hits\" never inflects")
    func lineTextGrammar() {
        #expect(SearchAndRedactSheet.pagesWithHitsLine(pageCount: 1, pagesWithHits: 1)
                == "1 page \u{00B7} 1 with hits")
        #expect(SearchAndRedactSheet.pagesWithHitsLine(pageCount: 1, pagesWithHits: 0)
                == "1 page \u{00B7} 0 with hits")
        #expect(SearchAndRedactSheet.pagesWithHitsLine(pageCount: 12, pagesWithHits: 5)
                == "12 pages \u{00B7} 5 with hits")
        #expect(SearchAndRedactSheet.pagesWithHitsLine(pageCount: 3, pagesWithHits: 3)
                == "3 pages \u{00B7} 3 with hits")
    }

    @Test("Gate: only a completed run with a non-empty result set shows the line")
    func gatePredicate() {
        #expect(SearchAndRedactSheet.shouldShowPagesWithHitsLine(
            hasCompletedRun: false, resultCount: 0, atCap: false) == false)
        #expect(SearchAndRedactSheet.shouldShowPagesWithHitsLine(
            hasCompletedRun: false, resultCount: 5, atCap: false) == false)
        #expect(SearchAndRedactSheet.shouldShowPagesWithHitsLine(
            hasCompletedRun: true, resultCount: 0, atCap: false) == false)
        #expect(SearchAndRedactSheet.shouldShowPagesWithHitsLine(
            hasCompletedRun: true, resultCount: 5, atCap: false) == true)
        // A capped run never scanned the tail: "M with hits" would read
        // as a document-wide count, so the line steps aside.
        #expect(SearchAndRedactSheet.shouldShowPagesWithHitsLine(
            hasCompletedRun: true, resultCount: 1_000, atCap: true) == false)
    }

    @Test("Distinct-page derivation counts unique pages, order-independent")
    func distinctPageDerivation() {
        #expect(SearchAndRedactSheet.distinctPageCount([]) == 0)
        #expect(SearchAndRedactSheet.distinctPageCount([0, 0, 0]) == 1)
        #expect(SearchAndRedactSheet.distinctPageCount([0, 1, 2, 1, 0]) == 3)
        #expect(SearchAndRedactSheet.distinctPageCount([4, 2, 4, 2, 4]) == 2)
    }
}

@Suite("Parked-chrome layout model")
@MainActor
struct ParkedChromeLayoutTests {

    private func layout(
        sheet: Bool = true,
        detent: PresentationDetent = .compactFloat,
        walk: Bool = true,
        pages: Int = 3,
        size: UserInterfaceSizeClass? = .compact,
        phase: DocumentState.PhaseKind = .editing,
        hug: CGFloat = CompactFloatDetent.hugHeight,
        barHeight: CGFloat = 0
    ) -> ParkedChromeLayout {
        ParkedChromeLayout(
            sheetPresented: sheet, detent: detent, walkLive: walk,
            pageCount: pages, sizeClass: size, phase: phase, hugHeight: hug,
            pageBarHeight: barHeight)
    }

    private static func repoFile(_ relativePath: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    @Test("The chrome steps aside for a walk only when the sheet is parked at the compact float with a walk live, on every size class")
    func stepsAsideForAWalk() {
        for size in [UserInterfaceSizeClass.compact, .regular] {
            for sheet in [false, true] {
                for detent in [PresentationDetent.compactFloat, .medium] {
                    for walk in [false, true] {
                        let value = layout(sheet: sheet, detent: detent, walk: walk, size: size)
                        let expected = sheet && detent == .compactFloat && walk
                        let label = "size \(String(describing: size)) sheet \(sheet) detent \(detent) walk \(walk)"
                        #expect(value.stepsAsideForWalk == expected, "\(label)")
                        #expect(value.showsPageBar == (size == .compact && !value.stepsAsideForWalk), "\(label)")
                    }
                }
            }
        }
        // The bar not eligible: no page bar, and the value as before.
        let noPage = layout(pages: 0)
        #expect(!noPage.showsPageBar)
        #expect(noPage.stepsAsideForWalk)
        #expect(!layout(walk: false, pages: 0).stepsAsideForWalk)
    }

    @Test("The page bar mounts only at compact width, with a page open, in the editing phase")
    func pageBarEligibility() {
        #expect(layout(sheet: false, walk: false).showsPageBar)
        #expect(!layout(sheet: false, walk: false, pages: 0).showsPageBar)
        #expect(!layout(sheet: false, walk: false, size: .regular).showsPageBar)
        #expect(!layout(sheet: false, walk: false, size: nil).showsPageBar)
        #expect(!layout(sheet: false, walk: false, phase: .verifying).showsPageBar)
        #expect(!layout(sheet: false, walk: false, phase: .verified).showsPageBar)
    }

    @Test("A one-page document shows the page bar, and bottom toasts clear it; no page shows none")
    func onePageDocumentShowsTheBar() {
        #expect(layout(sheet: false, walk: false, pages: 1).showsPageBar)
        #expect(layout(sheet: false, walk: false, pages: 1).toastClearance == ParkedChromeLayout.pageBarClearance)
        #expect(!layout(sheet: false, walk: false, pages: 0).showsPageBar)
    }

    @Test("The page bar steps aside while a walk is live at the compact float, and is back when the walk ends or the sheet rises")
    func pageBarStepsAsideWhileTheWalkIsParked() {
        // sheet × detent × walk — the parked walk owns paging, so the bar
        // does not sit above the parked strip.
        #expect(!layout(sheet: true, detent: .compactFloat, walk: true).showsPageBar)
        // A taller sheet covers the bar; it stays mounted behind it.
        #expect(layout(sheet: true, detent: .medium, walk: true).showsPageBar)
        #expect(layout(sheet: true, detent: .large, walk: true).showsPageBar)
        // The compact-float draw tests park with no query: the bar stays.
        #expect(layout(sheet: true, detent: .compactFloat, walk: false).showsPageBar)
        // The walk ends with the sheet: a stale walk flag with no sheet up
        // is not a walk, and a stale compact detent binding is not a park.
        #expect(layout(sheet: false, detent: .compactFloat, walk: true).showsPageBar)
        #expect(layout(sheet: false, detent: .compactFloat, walk: false).showsPageBar)
    }

    @Test("The canvas inset is the hug only while parked — bar shown, bar hidden, or no bar at all")
    func canvasInsetIsTheHugOnlyWhileParked() {
        #expect(layout(walk: true).canvasBottomInset == CompactFloatDetent.hugHeight)
        #expect(layout(walk: false).canvasBottomInset == CompactFloatDetent.hugHeight)
        #expect(layout(pages: 0).canvasBottomInset == CompactFloatDetent.hugHeight)
        #expect(layout(detent: .medium).canvasBottomInset == 0)
        #expect(layout(detent: .large).canvasBottomInset == 0)
        #expect(layout(sheet: false).canvasBottomInset == 0)
    }

    @Test("The model reads the hug it is given — the accessibility hug rides through the inset and the clearance")
    func readsTheGivenHug() {
        #expect(layout(hug: 120).canvasBottomInset == 120)
        #expect(layout(walk: false, hug: 120).toastClearance == 120 + ParkedChromeLayout.pageBarClearance)
        #expect(layout(walk: true, hug: 120).toastClearance == 120)
        #expect(layout(pages: 0, hug: 120).toastClearance == 120)
    }

    @Test("Toast clearance: the hug while parked, plus the bar while it is up and uncovered; zero under a taller sheet")
    func toastClearance() {
        let bar = ParkedChromeLayout.pageBarClearance
        let hug = CompactFloatDetent.hugHeight
        // No sheet: the import toast clears the bar.
        #expect(layout(sheet: false, walk: false).toastClearance == bar)
        #expect(layout(sheet: false, walk: false, pages: 0).toastClearance == 0)
        // Parked with a live walk: the bar steps aside — the hug alone.
        #expect(layout(walk: true).toastClearance == hug)
        // Parked with no walk: the bar stays — both.
        #expect(layout(walk: false).toastClearance == hug + bar)
        #expect(layout(pages: 0).toastClearance == hug)
        // A taller sheet covers the app-level host; the sheet-local
        // host needs nothing.
        #expect(layout(detent: .medium).toastClearance == 0)
        #expect(layout(detent: .large).toastClearance == 0)
    }

    @Test("The page bar's clearance is the chevron floor plus its vertical padding, read from the tokens")
    func pageBarClearanceIsTheBarsLayoutHeight() {
        #expect(ParkedChromeLayout.pageBarClearance
                == ResectaTokens.TouchTarget.minimum + 2 * ResectaTokens.Spacing.sm)
    }

    @Test("A bottom message is lifted by the page bar's measured height")
    func toastClearanceFollowsTheMeasuredBar() {
        // No sheet: the bar's own height.
        #expect(layout(sheet: false, walk: false, barHeight: 126).toastClearance == 126)
        // Parked with no walk: the hug plus the bar.
        #expect(layout(walk: false, hug: 120, barHeight: 126).toastClearance == 246)
        // Parked with a live walk: the bar steps aside, whatever it measured.
        #expect(layout(walk: true, hug: 120, barHeight: 126).toastClearance == 120)
        // A taller sheet: nothing.
        #expect(layout(detent: .medium, barHeight: 126).toastClearance == 0)
        #expect(layout(detent: .large, barHeight: 126).toastClearance == 0)
        // No page: no bar, so no bar's share.
        #expect(layout(sheet: false, walk: false, pages: 0, barHeight: 126).toastClearance == 0)
    }

    @Test("A bar not yet measured, or no taller than one line, lifts by the one-line bar's height")
    func toastClearanceFloorsAtTheOneLineBar() {
        let bar = ParkedChromeLayout.pageBarClearance
        #expect(layout(sheet: false, walk: false, barHeight: 0).toastClearance == bar)
        #expect(layout(sheet: false, walk: false, barHeight: 40).toastClearance == bar)
        #expect(layout(sheet: false, walk: false, barHeight: 62).toastClearance == bar)
        #expect(layout(sheet: false, walk: false, barHeight: 62.5).toastClearance == 62.5)
    }

    @Test("The editor measures the bar where it mounts, and both builders read that height")
    func barHeightSourcePins() throws {
        let editor = try Self.repoFile("Sources/ResectaApp/Views/DocumentEditorView.swift")
        let sheet = try Self.repoFile("Sources/ResectaApp/Views/Search/SearchAndRedactSheet+CompactApply.swift")
        let start = try #require(editor.range(of: "private var pageNavigationBarInset"))
        let end = try #require(editor.range(of: "var parkedChromeLayout", range: start.upperBound..<editor.endIndex))
        let inset = editor[start.upperBound..<end.lowerBound]
        let measure = try #require(inset.range(of: ".onGeometryChange(for: CGFloat.self)"),
                                   "the bar is measured where it mounts")
        let padding = try #require(inset.range(of: ".padding(.bottom, layout.canvasBottomInset)"))
        #expect(measure.lowerBound < padding.lowerBound,
                "the bar is measured before its bottom padding, so a parked sheet's height is not counted twice")
        let read = "pageBarHeight: toastManager.pageBarHeight"
        #expect(editor.components(separatedBy: read).count - 1 == 1)
        #expect(sheet.components(separatedBy: read).count - 1 == 1)
    }

    @Test("The hint-capsule lift is zero in every state — the capsule rides the bottom inset")
    func hintCapsuleLiftIsZero() {
        #expect(layout().hintCapsuleLift == 0)
        #expect(layout(walk: false).hintCapsuleLift == 0)
        #expect(layout(sheet: false, walk: false).hintCapsuleLift == 0)
        #expect(layout(detent: .medium).hintCapsuleLift == 0)
    }

    @Test("Equatable over the inputs")
    func equatableOverInputs() {
        #expect(layout() == layout())
        // A live walk moves the chrome (the bar steps aside); so does the page count.
        #expect(layout() != layout(walk: false))
        #expect(layout(walk: false) != layout(walk: false, pages: 0))
        #expect(layout() != layout(hug: 120))
    }
}

// The sheet-local toast host at a medium or large detent: it sits above the
// footer, so a notice never covers Select All or Apply.
@Suite("Sheet toast host lift")
@MainActor
struct SheetToastHostLiftTests {

    @Test("With the footer up, the host lifts by the footer's height on top of the clearance")
    func liftsAboveTheFooter() {
        #expect(SearchAndRedactSheet.sheetToastLift(clearance: 12, footerHeight: 64, footerShown: true) == 76)
    }

    @Test("Without the footer, the host keeps the clearance alone")
    func clearanceAloneWithoutTheFooter() {
        #expect(SearchAndRedactSheet.sheetToastLift(clearance: 12, footerHeight: 64, footerShown: false) == 12)
    }
}
