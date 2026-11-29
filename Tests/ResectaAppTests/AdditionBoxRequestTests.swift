import Testing
import Foundation
import CoreGraphics
@testable import RedactionEngine
@testable import ResectaApp

// A box placed for a result Scan's uncorrected reading added is recorded as
// such on the region's audit entry at the apply, so every run's re-check
// request names it, with or without the session's deselection facts.

@Suite("A box placed for an addition of the uncorrected reading is named on its request", .tags(.search))
@MainActor
struct AdditionBoxRequestTests {

    private static func result(_ x: CGFloat, addition: Bool) -> SearchResult {
        var result = SearchResult(pageIndex: 0, normalizedRect: CGRect(x: x, y: 0.5, width: 0.2, height: 0.03),
                                  matchedText: "515-555-0181", contextSnippet: "Call 515-555-0181", source: .ocr(confidence: 0.9),
                                  term: "Phone", isSelected: true, piiCategory: .phone, piiConfidence: 0.9)
        result.isUncorrectedReadingAddition = addition
        return result
    }

    @Test("The apply records the addition on its box's audit entry; the Scan's request names that box alone, with no deselection facts")
    func applyRecordsTheAdditionsBox() throws {
        let record = AppliedSearchRecord(
            query: AppliedSearchQuery(kind: .piiScan(categories: [.phone]), options: SearchOptions()), foundCount: 1)
        let corrected = Self.result(0.1, addition: false), added = Self.result(0.6, addition: true)
        let prepared = prepareApply(selected: [corrected, added], existingRectsByPage: [:], existingStripRectsByPage: [:],
                                    appliedAt: Date(), searchRecord: record)
        let boxes = try #require(prepared.createdRegions[0])
        try #require(boxes.count == 2, "\(boxes)")
        let addedBox = try #require(boxes.first { prepared.createdAudit[$0.id]?.resultID == added.id })
        let correctedBox = try #require(boxes.first { prepared.createdAudit[$0.id]?.resultID == corrected.id })
        #expect(prepared.createdAudit[addedBox.id]?.uncorrectedReadingAddition == true)
        #expect(prepared.createdAudit[correctedBox.id]?.uncorrectedReadingAddition == false)
        let requests = PipelineCoordinator.appliedSearches(fromRegions: prepared.createdRegions, audit: prepared.createdAudit)
        try #require(requests.count == 1)
        #expect(requests[0].placedForAdditions == [addedBox.id])
        #expect(requests[0].deselected.isEmpty)
    }
}
