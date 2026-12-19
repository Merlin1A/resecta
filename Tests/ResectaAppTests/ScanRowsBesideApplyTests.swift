import CoreGraphics
import Foundation
import PDFKit
import Testing
import UIKit
@testable import RedactionEngine
@testable import ResectaApp

// Scan lists some matches beside the rest (`SearchResult.isAddedBeside`).
// Applied, they come after all the others, and the boxes placed for them
// cover none of the others: a result an earlier box covers is skipped, and its
// text is then not looked for in the exported file.

@Suite("Apply: what Scan lists beside the rest comes after the rest", .tags(.search))
@MainActor
struct ScanRowsBesideApplyTests {

    private static let lines = ["500 Oak Street", "Suite 12", "Kansas City, MO 64108  Phone 555-201-0147"]
    private static let options = SearchOptions(includeOCR: false)

    /// A typed page of `lines`.
    private static func page() throws -> PDFDocument {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { ctx in
            ctx.beginPage()
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont(name: "Courier", size: 10)!, .foregroundColor: UIColor.black]
            for (row, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 40, y: 80 + 22 * CGFloat(row)), withAttributes: attributes)
            }
        }
        return try #require(PDFDocument(data: data))
    }

    /// What Scan lists at the Balanced setting for `document`.
    private static func scan(_ document: PDFDocument) async throws -> [SearchResult] {
        let searcher = DocumentSearcher()
        let vector = try #require(PresetThresholdBundle.loadFromEngineBundle().presets[.balanced])
        await searcher.setThresholdVector(vector)
        var rows: [SearchResult] = []
        for await row in searcher.search(
            SendablePDFDocument(document), mode: .piiScan(categories: Set(PIICategory.allCases), options: options),
            progress: { _, _ in }) { rows.append(row) }
        return rows
    }

    private static func apply(_ rows: [SearchResult]) -> PreparedApply {
        prepareApply(selected: rows, existingRectsByPage: [:], existingStripRectsByPage: [:], appliedAt: Date(),
                     searchRecord: AppliedSearchRecord(
                        query: AppliedSearchQuery(kind: .piiScan(categories: Set(PIICategory.allCases)), options: options),
                        foundCount: rows.count))
    }

    private static func lookedFor(_ prepared: PreparedApply) -> [String] {
        PipelineCoordinator.sensitiveTerms(
            fromAppliedRegions: prepared.createdRegions, metadata: prepared.createdMetadata, audit: prepared.createdAudit).map(\.text)
    }

    @Test("An address over three lines is listed beside the phone number on its last line: the number is boxed on its own and still looked for after the export")
    func phoneInsideAWideAddress() async throws {
        let rows = try await Self.scan(Self.page())
        let phone = try #require(rows.first { $0.piiCategory == .phone }, "\(rows.map(\.matchedText))")
        let wide = try #require(rows.first { $0.isAddedBeside && $0.piiCategory == .address }, "\(rows.map(\.matchedText))")
        try #require(!phone.isAddedBeside && phone.matchedText.contains("555-201-0147"))
        try #require(wide.normalizedRect.contains(phone.normalizedRect), "the address covers the number's line")
        for order in [rows, [wide] + rows.filter { $0.id != wide.id }] {
            let prepared = Self.apply(order)
            #expect(prepared.appliedResultIDs.contains(phone.id), "the number has a box of its own")
            #expect(Self.lookedFor(prepared).contains(phone.matchedText), "\(Self.lookedFor(prepared))")
            #expect(prepared.appliedResultIDs.contains(wide.id), "the address is applied too")
        }
    }

    private static func row(_ text: String, x: CGFloat, width: CGFloat, beside: Bool) -> SearchResult {
        SearchResult(pageIndex: 0, normalizedRect: CGRect(x: x, y: 0.5, width: width, height: 0.03), matchedText: text,
                     contextSnippet: text, source: .ocr(confidence: 0.9), term: "Name", isSelected: true, piiCategory: .name,
                     piiConfidence: 0.9).addedBeside(beside)
    }

    @Test("The others keep their order among themselves, and so do those listed beside them")
    func orderAmongThemselves() {
        let wide = Self.row("Jane Ann Doe", x: 0.1, width: 0.5, beside: false), within = Self.row("Jane", x: 0.1, width: 0.1, beside: false)
        #expect(Self.apply([wide, within]).coveredResultIDs == [within.id])
        #expect(Self.apply([within, wide]).coveredResultIDs.isEmpty)
        let wideBeside = Self.row("Jane Ann Doe", x: 0.1, width: 0.5, beside: true), withinBeside = Self.row("Ann", x: 0.2, width: 0.1, beside: true)
        #expect(Self.apply([wideBeside, withinBeside, within]).coveredResultIDs == [withinBeside.id])
        #expect(Self.apply([withinBeside, wideBeside, within]).coveredResultIDs.isEmpty)
    }

    @Test("One listed beside the rest that another's box holds is not boxed again, whichever comes first")
    func besideRowUnderAListedBox() {
        let wide = Self.row("Jane Ann Doe", x: 0.1, width: 0.5, beside: false), within = Self.row("Ann", x: 0.2, width: 0.1, beside: true)
        #expect(Self.apply([within, wide]).coveredResultIDs == [within.id])
        #expect(Self.apply([wide, within]).coveredResultIDs == [within.id])
    }

    @Test("Two boxes over the same words: the check after the export says the same whichever box comes first on the page")
    func checkReadsTheBoxesInEitherOrder() async throws {
        let document = try Self.page(), rows = try await Self.scan(document)
        let phone = try #require(rows.first { $0.piiCategory == .phone }, "\(rows.map(\.matchedText))")
        let wide = try #require(rows.first { $0.isAddedBeside && $0.piiCategory == .address }, "\(rows.map(\.matchedText))")
        let a = try #require(Self.apply([wide]).createdRegions[0]?.first), p = try #require(Self.apply([phone]).createdRegions[0]?.first)
        let request = SearchRecheckRequest(
            record: AppliedSearchRecord(query: AppliedSearchQuery(kind: .piiScan(categories: Set(PIICategory.allCases)), options: Self.options),
                                        foundCount: rows.count),
            appliedCount: 2, appliedPages: [0])
        // The address's box cut to the half away from the number, and the number's box to its left half: both leave words bare.
        let box = a.normalizedRect, below = phone.normalizedRect.midY < box.midY
        let aCut = RedactionRegion(id: a.id, normalizedRect: CGRect(x: box.minX, y: below ? box.midY : box.minY, width: box.width,
                                                                    height: box.height / 2), source: a.source)
        let pCut = RedactionRegion(id: p.id, normalizedRect: CGRect(x: p.normalizedRect.minX, y: p.normalizedRect.minY,
                                                                    width: p.normalizedRect.width / 2, height: p.normalizedRect.height),
                                   source: p.source)
        var outcomes: [RegionCoverage.Outcome] = []
        for (first, second) in [(a, p), (aCut, pCut)] {
            let one = try await RegionCoverage.check(source: SendablePDFDocument(document), requests: [request], regions: [0: [first, second]])
            let other = try await RegionCoverage.check(source: SendablePDFDocument(document), requests: [request], regions: [0: [second, first]])
            #expect(one == other, "\(one)\n\(other)")
            outcomes.append(one)
        }
        #expect(!outcomes[1].shortfalls.isEmpty || outcomes[1].unboxedScanMatches > 0, "the cut boxes leave words bare: \(outcomes[1])")
    }
}
