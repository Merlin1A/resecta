import CoreGraphics
import Foundation
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// A person with a saved custom term in letters the reading does not return
// gets "Could not verify" from the Detection Sweep, with the pages where the
// term could stand. Its possible items stay on the results screen and in
// Share as before, with their page and Review in Scan, beside the reason; and
// the reason says no less for having pages.

@Suite("The sweep's possible items beside a custom term it could not look for")
@MainActor
struct SweepItemsBesideATermTests {

    /// The sweep's row as the engine gives it: one possible item on page 1 of
    /// two or none, page 2 read or not, a custom term in other letters or
    /// none, with the pages where it could stand (nil: not known). `named`
    /// false leaves the pages off the finished row.
    private static func row(
        termUnread: Bool, everyPageRead: Bool = true, itemLeft: Bool = true, termPages: [Int]? = nil, named: Bool = true
    ) -> LayerResult {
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
                RecheckObservation(pageIndex: 0, route: .ocr, regexTimedOut: false, counts: [0: count(itemLeft ? [item] : [])]),
                RecheckObservation(pageIndex: 1, route: everyPageRead ? .ocr : .unopenable, regexTimedOut: false,
                                   counts: everyPageRead ? [0: count([])] : [:]),
            ],
            pageCount: 2, notLookedFor: WordsNotLookedFor(scanTerms: termUnread ? ["Иван"] : []), unreadTermPages: termPages)
        return LayerResult(
            name: VerificationLayer.detectionSweep.name, symbolName: VerificationLayer.detectionSweep.symbolName, status: o.status,
            shortDescription: o.copyOverride?.short ?? "", detailDescription: o.copyOverride?.detail ?? "",
            pageReferences: named ? o.pageReferences : nil, durationSeconds: 1, reviewTermTexts: o.reviewTermTexts, layer: .detectionSweep,
            queryLines: o.queryLines, couldNotVerify: o.status.isWarn, couldNotVerifyPart: o.partSentence,
            couldNotVerifyPartPages: o.partPages, possibleItemPages: o.possibleItemPages)
    }

    private static func report(_ layer: LayerResult) -> VerificationReport {
        VerificationReport(layers: [layer], overallStatus: VerificationEngine().aggregateStatus([layer]), durationSeconds: 1,
                           perPageModes: [.secureRasterization, .secureRasterization])
    }

    @Test("The items keep their row, their page, Review in Scan and their line in Share; the reason has a row of its own")
    func bothRows() throws {
        let note = Self.report(Self.row(termUnread: false)), both = Self.report(Self.row(termUnread: true, termPages: [1]))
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
        #expect(FindingRowModel.mainLine(items, report: both, previewAvailable: false)
                == VerificationRowModel.sweepRemainingCaption(note.layers[0]))
        #expect(FindingRowModel.step(items, report: both, previewAvailable: true) == .reviewInScan)
        #expect(reason.pages == [1], "the term's page, not the item's")
        #expect(FindingRowModel.subLine(reason, report: both)?.contains(WordsNotLookedForCopy.scanTerms) == true)
        #expect(LayerResultRow.offersReviewInScan(layer: both.layers[0]))
        #expect(DocumentEditorView.possibleItemLines(report: both, formFieldCount: 0)
                == DocumentEditorView.possibleItemLines(report: note, formFieldCount: 0))
        #expect(!DocumentEditorView.possibleItemLines(report: both, formFieldCount: 0).isEmpty)
        #expect(both.overallStatus.isWarn, "the headline is not a pass")
    }

    @Test("With a page not read as well, the row is as it is without the term: no unread page is named as an item's")
    func aPageNotRead() {
        for (unread, termPages, pages) in [(false, nil, [1]), (true, [1], [1]), (true, [0], [0, 1]), (true, nil, [0, 1])] as [(Bool, [Int]?, [Int])] {
            let layer = Self.row(termUnread: unread, everyPageRead: false, termPages: termPages)
            #expect(layer.couldNotVerify && layer.pageReferences == pages && layer.possibleItemPages == nil)
            #expect(!VerificationRowModel.hasItemsRemaining(layer) && !LayerResultRow.offersReviewInScan(layer: layer))
        }
    }

    @Test("With its pages the reason says no less than without them: the same headline, mark, sentence, and question before Share",
          arguments: [[0], [1], [0, 1]], [false, true])
    func pagesMakeNothingMilder(termPages: [Int], itemLeft: Bool) throws {
        let with = Self.report(Self.row(termUnread: true, itemLeft: itemLeft, termPages: termPages))
        let without = Self.report(Self.row(termUnread: true, itemLeft: itemLeft, termPages: termPages, named: false))
        #expect(with.layers[0].pageReferences == termPages && without.layers[0].pageReferences == nil)

        #expect(VerificationResultsView.mastheadTitle(report: with) == "Some Checks Incomplete")
        #expect(VerificationResultsView.mastheadTitle(report: without) == "Some Checks Incomplete")
        #expect(VerificationResultsView.mastheadSubtitle(report: with) == VerificationResultsView.mastheadSubtitle(report: without))
        #expect(VerificationResultsView.completionAnnouncement(report: with) == VerificationResultsView.completionAnnouncement(report: without))
        for report in [with, without] {
            #expect(VerificationRowModel.outcome(for: report.layers[0], perPageModes: report.perPageModes) == .couldNotVerify)
            #expect(report.layers[0].shortDescription.contains(WordsNotLookedForCopy.scanTerms), "\(report.layers[0].shortDescription)")
            #expect(DocumentEditorView.shareNeedsIncompleteWarnConfirm(report: report, acknowledged: false))
        }

        // One row for the reason, with the same mark, and it leads to the page.
        let rows = [with, without].map { VerificationProblemModel.derive(report: $0, coveredPages: [], formValueCount: 0) }
        let marks: [VerificationProblem.Mark] = itemLeft ? [.possibleItems, .couldNotVerify] : [.couldNotVerify]
        #expect(rows[0].map(\.mark) == marks && rows[1].map(\.mark) == marks)
        #expect(rows[0].last?.kind == (itemLeft ? .couldNotFinish : .couldNotRunOnPages) && rows[1].last?.kind == .couldNotFinish)
        #expect(rows[0].last?.pages == termPages)

        // Share's line is the same line with the pages after it. (Its last words
        // are held together by no-break spaces.)
        let line = try #require(DocumentEditorView.couldNotVerifyItemLines(report: with).first)
        let bare = try #require(DocumentEditorView.couldNotVerifyItemLines(report: without).first)
        let pages = termPages.count == 1 ? "page \(termPages[0] + 1)" : "pages 1 and 2"
        #expect(bare == "Detection Sweep: could not verify")
        #expect(line.replacingOccurrences(of: "\u{00A0}", with: " ") == "Detection Sweep: could not verify on \(pages)")
        #expect(DocumentEditorView.possibleItemLines(report: with, formFieldCount: 0).count == (itemLeft ? 1 : 0))
    }
}
