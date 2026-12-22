import CoreGraphics
import Foundation
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// A person with a saved custom term in letters the reading does not return
// gets "Could not verify" from the Detection Sweep on every file. Its
// possible items stay on the results screen and in Share as before, with
// their page and Review in Scan, beside the reason.

@Suite("The sweep's possible items beside a custom term it could not look for")
@MainActor
struct SweepItemsBesideATermTests {

    /// The sweep's row as the engine gives it: one possible item on page 1 of
    /// two, page 2 read or not, a custom term in other letters or none.
    private static func row(termUnread: Bool, everyPageRead: Bool = true) -> LayerResult {
        let request = SearchRecheckRequest(
            record: AppliedSearchRecord(
                query: AppliedSearchQuery(kind: .piiScan(categories: Set(PIICategory.allCases)), options: SearchOptions()), foundCount: 0),
            appliedCount: 0, appliedPages: [], origin: .sweep)
        let item = RecheckObservation.RemainingItem(
            pageIndex: 0, category: .email, normalizedRect: CGRect(x: 0.1, y: 0.5, width: 0.2, height: 0.04), matchedText: "jane@example.com")
        func count(_ items: [RecheckObservation.RemainingItem]) -> RecheckObservation.Count {
            RecheckObservation.Count(remaining: items.count, hitCap: false, perTerm: [:], items: items)
        }
        let o = DetectionSweep.fold(
            requests: [request],
            observations: [
                RecheckObservation(pageIndex: 0, route: .ocr, regexTimedOut: false, counts: [0: count([item])]),
                RecheckObservation(pageIndex: 1, route: everyPageRead ? .ocr : .unopenable, regexTimedOut: false,
                                   counts: everyPageRead ? [0: count([])] : [:]),
            ],
            pageCount: 2, notLookedFor: WordsNotLookedFor(scanTerms: termUnread ? ["Иван"] : []))
        return LayerResult(
            name: VerificationLayer.detectionSweep.name, symbolName: VerificationLayer.detectionSweep.symbolName, status: o.status,
            shortDescription: o.copyOverride?.short ?? "", detailDescription: o.copyOverride?.detail ?? "",
            pageReferences: o.pageReferences, durationSeconds: 1, reviewTermTexts: o.reviewTermTexts, layer: .detectionSweep,
            queryLines: o.queryLines, couldNotVerify: o.status.isWarn, couldNotVerifyPart: o.partSentence,
            couldNotVerifyPartPages: o.partPages, possibleItemPages: o.possibleItemPages)
    }

    private static func report(_ layer: LayerResult) -> VerificationReport {
        VerificationReport(layers: [layer], overallStatus: VerificationEngine().aggregateStatus([layer]), durationSeconds: 1,
                           perPageModes: [.secureRasterization, .secureRasterization])
    }

    @Test("The items keep their row, their page, Review in Scan and their line in Share; the reason has a row of its own")
    func bothRows() throws {
        let note = Self.report(Self.row(termUnread: false)), both = Self.report(Self.row(termUnread: true))
        let before = VerificationProblemModel.derive(report: note, coveredPages: [], formValueCount: 0)
        let after = VerificationProblemModel.derive(report: both, coveredPages: [], formValueCount: 0)
        #expect(before.map(\.kind) == [.possibleItems])
        #expect(after.map(\.kind) == [.possibleItems, .couldNotFinish])
        let items = try #require(after.first), was = try #require(before.first), reason = try #require(after.last)
        #expect(items.pages == [0] && items.pages == was.pages && items.mark == was.mark)
        for chips in [false, true] {
            #expect(FindingRowModel.mainLine(items, report: both, previewAvailable: chips)
                    == FindingRowModel.mainLine(was, report: note, previewAvailable: chips))
        }
        #expect(FindingRowModel.mainLine(items, report: both, previewAvailable: false) == "1 possible item remains on page\u{00A0}1."
                || FindingRowModel.mainLine(items, report: both, previewAvailable: false) == "1 possible item remains on page 1.")
        #expect(FindingRowModel.step(items, report: both, previewAvailable: true) == .reviewInScan)
        #expect(reason.pages.isEmpty)
        #expect(FindingRowModel.subLine(reason, report: both)?.contains(WordsNotLookedForCopy.scanTerms) == true)
        #expect(LayerResultRow.offersReviewInScan(layer: both.layers[0]))
        #expect(DocumentEditorView.possibleItemLines(report: both, formFieldCount: 0)
                == DocumentEditorView.possibleItemLines(report: note, formFieldCount: 0))
        #expect(!DocumentEditorView.possibleItemLines(report: both, formFieldCount: 0).isEmpty)
        #expect(both.overallStatus.isWarn, "the headline is not a pass")
    }

    @Test("With a page not read as well, the row is as it is without the term: no unread page is named as an item's")
    func aPageNotRead() {
        for unread in [false, true] {
            let layer = Self.row(termUnread: unread, everyPageRead: false)
            #expect(layer.couldNotVerify && layer.pageReferences == [1] && layer.possibleItemPages == nil)
            #expect(!VerificationRowModel.hasItemsRemaining(layer) && !LayerResultRow.offersReviewInScan(layer: layer))
        }
    }
}
