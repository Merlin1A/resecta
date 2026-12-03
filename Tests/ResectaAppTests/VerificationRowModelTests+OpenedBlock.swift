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

    @Test("The expanded block per outcome: the lead, the explainer unless the caption is it, the rule, the detail unless skipped")
    func expandedBlockItemsPerOutcome() {
        typealias Item = LayerResultRow.ExpandedItem
        func items(_ layer: LayerResult, _ modes: [PipelineMode] = [], pages: Bool = true,
                   shared: Bool = true) -> [Item] {
            LayerResultRow.expandedItems(model: VerificationRowModel(layer: layer, perPageModes: modes),
                                         layer: layer, opensPages: pages, passSharedWithReCheck: shared)
        }
        let took = Item.timing("Took under 0.1 s")
        let ocr = Item.explainer("Reads page images against redactions.")
        let ocrRule = Item.rule(VerificationRowModel.rule(for: .ocrCheck))
        // Passed: the caption already is the explainer — never shown twice.
        #expect(items(Self.layer(.pass, identity: .ocrCheck)) == [ocrRule, .detail("Engine detail."), took])
        // Every other outcome opens with the explainer, then the rule.
        #expect(items(Self.layer(.warn("x"), identity: .ocrCheck, pages: [1]))
                == [ocr, ocrRule, .detail("Engine detail."), .pageChips([1]), took])
        #expect(items(Self.layer(.warn("x"), identity: .ocrCheck, cnv: true))
                == [ocr, ocrRule, .detail("Engine detail."), took])
        #expect(items(Self.layer(.attention("x"), identity: .ocrCheck, pages: [0], terms: ["t"]), pages: false)
                == [.lead("It matches text you redacted. Use text\u{00A0}search to redact the rest."), ocr, ocrRule, .detail("Engine detail."), took])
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
        // The sweep note: its lines and its pages; its time is the re-check's
        // when the re-check carried the pass, else its own.
        #expect(items(Self.sweepNote)
                == [.explainer("Runs the detectors on the redacted PDF."),
                    .rule(VerificationRowModel.rule(for: .detectionSweep)), .detail("Engine detail."),
                    .queryLines, .pageChips([0, 2]), .timing("Timed with Search Re-check")])
        #expect(items(Self.sweepNote, shared: false)
                == [.explainer("Runs the detectors on the redacted PDF."),
                    .rule(VerificationRowModel.rule(for: .detectionSweep)), .detail("Engine detail."),
                    .queryLines, .pageChips([0, 2]), took])
        // The page-count gate: no explainer; its rule; the caption is the engine's line.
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
