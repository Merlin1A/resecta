import Testing
import Foundation
import SwiftUI
@testable import ResectaApp
@testable import RedactionEngine

// The opened row's items and its timing line, in the row-model suite.

extension VerificationRowModelTests {
    static let typedLine = SearchRecheckQueryLine(
        label: "\u{201C}Delia\u{201D}", foundCount: 1, foundHitCap: false,
        appliedCount: 1, remainingCount: 0, route: .textLayer)

    @Test("The grouped row per outcome: the lead, the glyph line, the rule, the detail unless skipped; pages on the collapsed row, the full set opened past five")
    func groupedBlockItemsPerOutcome() {
        typealias Item = LayerResultRow.ExpandedItem
        // As the results page builds the row: the model and the block read
        // the same `pagesOnChips`.
        func items(_ layer: LayerResult, _ modes: [PipelineMode] = [], chips: Bool = true,
                   shared: Bool = true) -> [Item] {
            LayerResultRow.groupedExpandedItems(
                model: VerificationRowModel(layer: layer, perPageModes: modes, pagesOnChips: chips),
                layer: layer, pagesOnChips: chips, passSharedWithReCheck: shared)
        }
        // The collapsed row's chips and its "+n more", from the pages its
        // meta line carries.
        func shownChips(_ layer: LayerResult, chips: Bool = true) -> [Int] {
            LayerResultRow.collapsedChipPages(LayerResultRow.metaLinePages(layer: layer, pagesOnChips: chips))
        }
        func moreText(_ layer: LayerResult, chips: Bool = true) -> String? {
            LayerResultRow.moreChipsText(LayerResultRow.metaLinePages(layer: layer, pagesOnChips: chips))
        }
        let took = Item.timing("Took under 0.1 s")
        let ocr = Item.explainer("Reads page images against redactions.")
        let ocrRule = Item.rule(VerificationRowModel.rule(for: .ocrCheck))
        // Passed: the glyph line shows (the grouped row's caption is not it), then the rule.
        let passed = Self.layer(.pass, identity: .ocrCheck)
        #expect(items(passed) == [ocr, ocrRule, .detail("Engine detail."), took])
        #expect(shownChips(passed) == [])
        #expect(moreText(passed) == nil)
        // A page on a warning: its chip on the collapsed row, which stays on
        // top while the row is open; the block does not repeat it.
        let warned = Self.layer(.warn("x"), identity: .ocrCheck, pages: [1])
        #expect(items(warned) == [ocr, ocrRule, .detail("Engine detail."), took])
        #expect(shownChips(warned) == [1])
        #expect(moreText(warned) == nil)
        // Past five pages: four chips and "+n more" collapsed; the full set opened.
        let many = Self.layer(.warn("x"), identity: .ocrCheck, pages: Array(0...6))
        #expect(items(many) == [ocr, ocrRule, .detail("Engine detail."), .pageChips(Array(0...6)), took])
        #expect(shownChips(many) == [0, 1, 2, 3])
        #expect(moreText(many) == "+3\u{00A0}more")
        // Without the redacted PDF: no chips anywhere.
        #expect(items(many, chips: false) == [ocr, ocrRule, .detail("Engine detail."), took])
        #expect(shownChips(many, chips: false) == [])
        #expect(moreText(many, chips: false) == nil)
        #expect(items(Self.layer(.warn("x"), identity: .ocrCheck, cnv: true))
                == [ocr, ocrRule, .detail("Engine detail."), took])
        let review = Self.layer(.attention("x"), identity: .ocrCheck, pages: [0], terms: ["t"])
        #expect(items(review, chips: false)
                == [.lead("It matches text you redacted. Use text\u{00A0}search to redact the rest."), ocr, ocrRule, .detail("Engine detail."), took])
        #expect(shownChips(review, chips: false) == [])
        #expect(moreText(review, chips: false) == nil)
        #expect(items(Self.layer(.fail("x"), identity: .ocrCheck)) == [ocr, ocrRule, .detail("Engine detail."), took])
        #expect(items(Self.layer(.info("x"), identity: .ocrCheck)) == [ocr, ocrRule, .detail("Engine detail."), took])
        #expect(items(Self.layer(.notApplicable("x"), identity: .characterCount), [.secureRasterization])
                == [.explainer("Compares character counts with the record."),
                    .rule(VerificationRowModel.rule(for: .characterCount)), .detail("Engine detail."), took])
        // Skipped: the lead first; no engine detail (it names a reason that does not apply).
        #expect(items(Self.layer(.skipped, identity: .characterLineage))
                == [.lead("A full run saves the record it compares with."),
                    .explainer("Compares kept characters with the record."),
                    .rule(VerificationRowModel.rule(for: .characterLineage)), took])
        // The sweep note: its lines, its pages on the collapsed row; its time
        // is the re-check's when the re-check carried the pass, else its own.
        #expect(items(Self.sweepNote)
                == [.explainer("Runs the detectors on the redacted PDF."),
                    .rule(VerificationRowModel.rule(for: .detectionSweep)), .detail("Engine detail."),
                    .queryLines, .timing("Timed with Search Re-check")])
        #expect(items(Self.sweepNote, shared: false)
                == [.explainer("Runs the detectors on the redacted PDF."),
                    .rule(VerificationRowModel.rule(for: .detectionSweep)), .detail("Engine detail."),
                    .queryLines, took])
        #expect(shownChips(Self.sweepNote) == [0, 2])
        #expect(moreText(Self.sweepNote) == nil)
        // The page-count gate: no glyph line; its rule; the caption is the engine's line.
        #expect(items(Self.layer(.fail("x"), identity: nil, detail: ""))
                == [.rule(VerificationRowModel.pageCountGateRule), took])
    }

    @Test("The re-check carried the output pass exactly when its own row has a query line")
    func reCheckCarriedTheOutputPassTable() {
        let typedRecheck = Self.layer(.pass, identity: .searchRecheck, lines: [Self.typedLine])
        // Query lines on the re-check row: the pass ran under it.
        #expect(LayerResultRow.reCheckCarriedTheOutputPass([typedRecheck, Self.sweepNote]))
        // None on the re-check row: the sweep's own query line does not count.
        #expect(!LayerResultRow.reCheckCarriedTheOutputPass([Self.idleRecheck, Self.sweepNote]))
        // No re-check row.
        #expect(!LayerResultRow.reCheckCarriedTheOutputPass([Self.sweepNote]))
        // An empty list.
        #expect(!LayerResultRow.reCheckCarriedTheOutputPass([]))
    }

    @Test("The grouped block's timing follows the check the output pass ran under")
    func groupedTimingFollowsThePass() {
        typealias Item = LayerResultRow.ExpandedItem
        func timing(_ layer: LayerResult, shared: Bool) -> [Item] {
            LayerResultRow.groupedExpandedItems(model: VerificationRowModel(layer: layer, perPageModes: []),
                                                layer: layer, pagesOnChips: true, passSharedWithReCheck: shared)
                .filter { if case .timing = $0 { true } else { false } }
        }
        let typedRecheck = Self.layer(.pass, identity: .searchRecheck, lines: [Self.typedLine])
        #expect(timing(Self.sweepNote, shared: true) == [.timing("Timed with Search Re-check")])
        #expect(timing(Self.sweepNote, shared: false) == [.timing("Took under 0.1 s")])
        #expect(timing(typedRecheck, shared: true) == [.timing("Took under 0.1 s, shared with Detection Sweep")])
        #expect(timing(Self.idleRecheck, shared: false) == [.timing("Took under 0.1 s")])
    }
}
