import Testing
import SwiftUI
@testable import ResectaApp
@testable import RedactionEngine

// Pins the VoiceOver labels, hints, and values added by the
// Wave 1 accessibility sweep.
// The strings are exposed as `static` constants on each view so they can
// be unit-tested without rendering.

@Suite("Accessibility labels and hints")
struct AccessibilityLabelTests {

    // The triage batch-actions menu label and the triage
    // min-confidence slider label + spoken value retired with their
    // controls: the batch menu's job moved to the footer Select All +
    // Select-Where predicates, and the review-side confidence slider
    // followed the per-run Confidence slider out (predicates are the
    // confidence tools). The result row's spoken contracts are pinned
    // by `SearchResultRowContractTests`.

    // MARK: - Settings picker hints

    @Test("Fill Color picker hint describes what the color controls")
    func testSettingsFillColorHint() {
        // The leading color swatch is .accessibilityHidden,
        // so without a hint VoiceOver announces "Fill Color, Black,
        // popup button" with no context on what gets filled.
        #expect(
            SettingsView.fillColorAccessibilityHint
            == "Color used to fill redacted areas in the output."
        )
    }

    @Test("Settings picker hint — Fill Color pinned")
    func testSettingsPickerHints() {
        // Re-asserts the picker hint so a regression surfaces here even
        // if the individual test is skipped. Settings has no mode picker:
        // Secure Rasterization is the only mode.
        #expect(!SettingsView.fillColorAccessibilityHint.isEmpty)
        #expect(SettingsView.fillColorAccessibilityHint.contains("redacted areas"))
    }

    // MARK: - Verify-Before-Export conditional hint

    @Test("Verify toggle default hint mentions verification before export")
    func testVerifyToggleDefaultHint() {
        // The default branch — when paranoid mode is off, the
        // hint describes the toggle's behavior using mechanism-description
        // copy.
        let hint = SettingsView.verifyToggleHint(paranoidMode: false)
        #expect(hint == SettingsView.verifyToggleDefaultHint)
        #expect(hint == "When enabled, the app runs verification checks before you can export")
    }

    @Test("Verify toggle paranoid hint explains the lock reason")
    func testParanoidLockedHint() {
        // The paranoid branch — when paranoid mode forces the
        // toggle on, swap the hint copy so VoiceOver explains *why* the
        // control reads as disabled. Paranoid-mode override #2 — paranoid mode
        // forces verification on; see SettingsView.workflowSection.
        let hint = SettingsView.verifyToggleHint(paranoidMode: true)
        #expect(hint == SettingsView.verifyToggleParanoidLockedHint)
        #expect(hint == "Locked on because Paranoid Mode is enabled.")
    }

    @Test("Verify toggle hint flips on paranoid mode change")
    func testVerifyToggleHintFlipsOnParanoidChange() {
        // The hint must differ between paranoid on/off so VoiceOver users
        // hear the lock reason when the toggle is forced on.
        #expect(
            SettingsView.verifyToggleHint(paranoidMode: true)
            != SettingsView.verifyToggleHint(paranoidMode: false)
        )
    }

    // MARK: - The brief message at the accessibility sizes

    @Test("A receipt takes the large layout at the accessibility sizes")
    func testReceiptTakesTheLargeLayoutAtAccessibilitySizes() {
        for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            #expect(ReceiptView.takesLargeLayout(size), "\(size)")
        }
        for size in [DynamicTypeSize.large, .xxxLarge] {
            #expect(!ReceiptView.takesLargeLayout(size), "\(size)")
        }
    }

    @Test("The receipt's mark is the tone's symbol in a 20-point box")
    func testReceiptMarkBox() {
        #expect(ReceiptView.Metrics.markSide == 20)
        for tone in MessageTone.allCases {
            #expect(!ReceiptView.symbol(for: tone).isEmpty, "\(tone)")
        }
    }

    // MARK: - Verification results action cards (nested-control fix)

    @Test("Share card VoiceOver label is pinned")
    func testShareCardAccessibilityLabel() {
        // The Share card was rebuilt as a single Button hosting
        // `HomeChoiceCardContent`; its spoken label is set explicitly via
        // this constant so the rebuild can't silently drop or alter the
        // VoiceOver string. (Combined content + explicit .accessibilityLabel
        // → one button element reading this label.)
        #expect(
            VerificationResultsView.shareCardAccessibilityLabel
            == "Share Document. Save the redacted PDF or share it from this device."
        )
    }

    @Test("Preview card VoiceOver label is pinned")
    func testPreviewCardAccessibilityLabel() {
        // The Preview card was rebuilt as a single NavigationLink hosting
        // `HomeChoiceCardContent`; same explicit-label contract as Share.
        #expect(
            VerificationResultsView.previewCardAccessibilityLabel
            == "Preview Redacted Document. Open the redacted PDF in a read-only viewer."
        )
    }

    // MARK: - Layer-scoped verification phrases + row labels

    private static func layer(
        status: VerificationStatus,
        shortDescription: String = "No issues found.",
        pageReferences: [Int]? = nil,
        durationSeconds: Double = 0
    ) -> LayerResult {
        LayerResult(
            name: "OCR Check",
            symbolName: "text.viewfinder",
            status: status,
            shortDescription: shortDescription,
            detailDescription: "Detail.",
            pageReferences: pageReferences,
            durationSeconds: durationSeconds
        )
    }

    /// The row's spoken label over its display model.
    private static func rowLabel(_ layer: LayerResult) -> String {
        LayerResultRow.accessibilityLabel(model: .init(layer: layer, perPageModes: []), layer: layer)
    }

    // The duration is not spoken: it is not
    // in the collapsed row any more (the expanded row's "Took … s" line is
    // its own reachable element), so the label ends at the pages.
    @Test("Row label speaks the reported diagnostic and the pages, never the duration")
    func testRowLabelWarnWithPagesAndDuration() {
        let label = Self.rowLabel(Self.layer(
            status: .warn("w"),
            shortDescription: "OCR could not be run on 1 page",
            pageReferences: [3, 7],
            durationSeconds: 1.34
        ))
        #expect(label == "OCR Check, Warning. OCR could not be run on 1 page. Pages 4 and 8.")
    }

    // The expanded row's last line: "Took under 0.1 s" for every duration
    // below a tenth of a second (six of ten layers finish there — "0.0s"
    // read as "did not run"), else one decimal with a space before the unit.
    @Test("The expanded timing line prints the under-0.1 s floor and one decimal above it",
          arguments: [
            (0.04, "Took under 0.1 s"),
            (0.1, "Took 0.1 s"),
            (1.34, "Took 1.3 s"),
            (0.0, "Took under 0.1 s"),
            (296.2, "Took 4 min 56 s"),
            (60.0, "Took 1 min 0 s"),
          ])
    func expandedTimingTextPinsTheUnderOneTenthFloor(seconds: Double, expected: String) {
        #expect(LayerResultRow.expandedTimingText(durationSeconds: seconds) == expected)
    }

    @Test("The re-check row's timing is shared with the sweep when the re-check carried the pass; else both rows read plain")
    func sharedPostPassTiming() {
        // The re-check carried the output pass (a typed search).
        #expect(LayerResultRow.expandedTimingText(durationSeconds: 4.2, layer: .searchRecheck,
                                                  passSharedWithReCheck: true)
                == "Took 4.2 s, shared with Detection Sweep")
        #expect(LayerResultRow.expandedTimingText(durationSeconds: 296.2, layer: .searchRecheck,
                                                  passSharedWithReCheck: true)
                == "Took 4 min 56 s, shared with Detection Sweep")
        #expect(LayerResultRow.expandedTimingText(durationSeconds: 1.8, layer: .detectionSweep,
                                                  passSharedWithReCheck: true)
                == "Timed with Search Re-check")
        #expect(LayerResultRow.expandedTimingText(durationSeconds: 1.8, layer: .ocrCheck,
                                                  passSharedWithReCheck: true) == "Took 1.8 s")
        // The pass ran under the sweep (no typed search): every row plain.
        #expect(LayerResultRow.expandedTimingText(durationSeconds: 4.2, layer: .searchRecheck,
                                                  passSharedWithReCheck: false) == "Took 4.2 s")
        #expect(LayerResultRow.expandedTimingText(durationSeconds: 296.2, layer: .searchRecheck,
                                                  passSharedWithReCheck: false) == "Took 4 min 56 s")
        #expect(LayerResultRow.expandedTimingText(durationSeconds: 1.8, layer: .detectionSweep,
                                                  passSharedWithReCheck: false) == "Took 1.8 s")
        #expect(LayerResultRow.expandedTimingText(durationSeconds: 1.8, layer: .ocrCheck,
                                                  passSharedWithReCheck: false) == "Took 1.8 s")
    }

    @Test("Row label singular page suffix")
    func testRowLabelSingularPage() {
        let label = Self.rowLabel(Self.layer(
            status: .fail("f"),
            shortDescription: "Text remains on 1 page.",
            pageReferences: [0]
        ))
        #expect(label.contains("Page 1.,") == false)
        #expect(label.hasSuffix("Text remains on 1 page. Page 1."))
    }

    @Test("Row label pass: no page suffix, no duration tail at zero")
    func testRowLabelPassNoSuffixes() {
        let label = Self.rowLabel(Self.layer(status: .pass))
        // No identity: the title is the engine name, the caption its line.
        #expect(label == "OCR Check, Passed. No issues found.")
    }

    @Test("Expand hint only on expandable rows",
          arguments: [
            (true, false, "Shows details"),
            (true, true, "Hides details"),
            (false, false, ""),
            (false, true, ""),
          ])
    func testRowHintConditional(isExpandable: Bool, isExpanded: Bool, expected: String) {
        // VerificationProgressView rows are display-only (`onTap: {}`);
        // advertising a tap there promises a no-op.
        #expect(
            LayerResultRow.accessibilityHint(
                isExpandable: isExpandable, isExpanded: isExpanded
            ) == expected
        )
    }

    @Test("A finished check is spoken by its row's title and outcome word, never with its detail; a pass is silent")
    func testLayerCompletionAnnouncement() {
        let warn = Self.layer(
            status: .warn("w"),
            shortDescription: "OCR could not be run on 1 page."
        )
        let title = VerificationRowModel.title(for: warn)
        #expect(warn.runningAnnouncement == "\(title), \(VerificationOutcome.warning.word).")

        let fail = Self.layer(
            status: .fail("f"),
            shortDescription: "Text remains on 1 page."
        )
        #expect(fail.runningAnnouncement == "\(title), \(VerificationOutcome.failed.word).")
        #expect(fail.runningAnnouncement?.contains("Text remains") == false)

        // A skipped check is spoken with the could-not-verify word, never as a warning.
        #expect(Self.layer(status: .skipped).runningAnnouncement
                == "\(title), \(VerificationOutcome.couldNotVerify.word).")
        #expect(Self.layer(status: .info("i")).runningAnnouncement == "\(title), \(VerificationOutcome.note.word).")
        #expect(Self.layer(status: .attention("a")).runningAnnouncement
                == "\(title), \(VerificationOutcome.needsReview.word).")

        // Passed and nothing-to-check are silent.
        #expect(Self.layer(status: .pass).runningAnnouncement == nil)
        #expect(Self.layer(status: .notApplicable("n")).runningAnnouncement == nil)

        // At most one in three seconds.
        let t0 = Date(timeIntervalSince1970: 1_000)
        #expect(PipelineRunner.announcementDue(lastAnnounced: nil, now: t0))
        #expect(!PipelineRunner.announcementDue(lastAnnounced: t0, now: t0.addingTimeInterval(2.9)))
        #expect(PipelineRunner.announcementDue(lastAnnounced: t0, now: t0.addingTimeInterval(3)))
    }

    // MARK: - The accessibility rows (the P3 review's ten)

    @Test("Search sheet header stacks Dismiss, the title and Apply from the first accessibility size",
          arguments: [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5])
    func testHeaderStacksAtAccessibilitySizes(size: DynamicTypeSize) {
        #expect(SearchSheetHeaderSection.stacksAtAccessibilitySizes(size))
    }

    @Test("Search sheet header keeps its single row below the accessibility sizes",
          arguments: [DynamicTypeSize.xSmall, .large, .xxxLarge])
    func testHeaderRowBelowAccessibilitySizes(size: DynamicTypeSize) {
        #expect(!SearchSheetHeaderSection.stacksAtAccessibilitySizes(size))
    }

    @Test("Search result row speaks the category, the page, the tier and 'applied' — the shape 'Address, page 1, medium confidence, applied'")
    func testSearchRowLabelShape() {
        let address = SearchResult(
            pageIndex: 0,
            normalizedRect: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.03),
            matchedText: "12 Elm Street",
            contextSnippet: "lives at 12 Elm Street since",
            source: .textLayer,
            term: "Address",
            piiCategory: .address,
            piiConfidence: 0.6
        )
        #expect(SearchResultRow.spokenCategory(for: address) == "Address")
        let spoken = SearchResultRow.accessibilityLabel(
            for: address, tier: .medium, showsTier: true, isApplied: true
        )
        #expect(spoken == "Address, page 1, medium confidence, applied")
        #expect(!spoken.contains("Elm"))

        let literal = SearchResult(
            pageIndex: 4,
            normalizedRect: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.03),
            matchedText: "Amount",
            contextSnippet: "the Amount due",
            source: .textLayer,
            term: "Amount"
        )
        #expect(SearchResultRow.spokenCategory(for: literal) == nil)
        #expect(SearchResultRow.accessibilityLabel(for: literal, tier: .high, showsTier: false)
                == "Search match, page 5")
    }

    @Test("Search result rows carry a per-row identifier keyed by the result's id")
    func testSearchRowIdentifier() {
        let result = SearchResult(
            pageIndex: 0,
            normalizedRect: .zero,
            matchedText: "a",
            contextSnippet: "a",
            source: .textLayer,
            term: "a"
        )
        #expect(SearchResultRow.accessibilityIdentifier(for: result)
                == "searchResultRow-\(result.id.uuidString)")
    }

    @Test("A staged term's remove control is named 'Remove ⟨term⟩'")
    func testRemoveTermLabel() {
        #expect(SearchToolbarSection.removeTermAccessibilityLabel("Amount") == "Remove Amount")
    }

    @Test("The Custom Terms add row's controls sit on the 46-pt effective floor")
    func testAddRowControlFloor() {
        #expect(CustomTermsView.addRowControlMinimumSide == 46)
        #expect(CustomTermsView.addRowControlMinimumSide == ResectaTokens.TouchTarget.minimum)
    }

    @Test("The parked strip's Apply capsule is named 'Applied' once the match is marked")
    func testApplyCapsuleLabelFollowsItsState() {
        #expect(SearchAndRedactSheet.applyAccessibilityLabel(applied: false) == "Apply")
        #expect(SearchAndRedactSheet.applyAccessibilityLabel(applied: true) == "Applied")
        #expect(SearchAndRedactSheet.applyAccessibilityLabel(applied: true) == AppliedFilter.applied.rawValue)
    }

    @Test("The page bar's counter is one spoken element: 'Page k of N, n regions'")
    func testPageBarCounterLabel() {
        #expect(PageNavigationBar.pageAccessibilityLabel(page: 1, pageCount: 23, regionCount: 28)
                == "Page 1 of 23, 28 boxes")
        #expect(PageNavigationBar.pageAccessibilityLabel(page: 3, pageCount: 5, regionCount: 1)
                == "Page 3 of 5, 1 box")
        #expect(PageNavigationBar.pageAccessibilityLabel(page: 2, pageCount: 5, regionCount: 0)
                == "Page 2 of 5, 0 boxes")
    }

    @Test("The parked strip offers the 'Show full sheet' action")
    func testShowFullSheetActionName() {
        #expect(SearchAndRedactSheet.showFullSheetActionName == "Show full sheet")
    }
}
