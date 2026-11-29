import Testing
import Foundation
import CoreGraphics
@testable import RedactionEngine

// On a page read on both legs (a text layer and its picture), the OCR leg's
// results less those a text-layer rect already holds. Scan's uncorrected
// reading adds results to that leg; the rects go first to the corrected
// reading's results, as if Scan had read no other way, so an addition never
// takes a rect a corrected result would have taken.

@Suite("Hybrid merge: an addition of the uncorrected reading takes no corrected result's rect", .tags(.search))
struct HybridMergeAdditionTests {

    private static func ocr(_ rect: CGRect, _ text: String, _ category: PIICategory, addition: Bool = false) -> SearchResult {
        var result = SearchResult(pageIndex: 0, normalizedRect: rect, matchedText: text, contextSnippet: text,
                                  source: .ocr(confidence: 0.9), term: category.rawValue, piiCategory: category)
        result.isUncorrectedReadingAddition = addition
        return result
    }

    /// A letter: line 1 "15 Elm Street", line 2 "Springfield, IL 62704  Tel (217) 555-0100".
    private static let line1 = CGRect(x: 0.100, y: 0.80, width: 0.30, height: 0.03)
    private static let line2 = CGRect(x: 0.110, y: 0.76, width: 0.55, height: 0.03)
    /// The text layer holds the phone and misreads the street, so it holds no address.
    private static let phoneInTheLayer = CGRect(x: 0.45, y: 0.765, width: 0.18, height: 0.02)

    @Test("The corrected phone repeats the layer's phone and is dropped, as before; the address only the uncorrected reading assembles, placed ahead of it, is kept")
    func additionAheadOfACorrectedResult() {
        let phone = Self.ocr(Self.line2, "(217) 555-0100", .phone)
        let address = Self.ocr(Self.line1.union(Self.line2), "15 Elm Street Springfield, IL 62704", .address, addition: true)
        let page = DocumentSearcher.addingUncorrectedOnly([address], to: [phone], fastOnly: [])
        #expect(page.map(\.id) == [address.id, phone.id], "the address goes first in page order")
        let merged = DocumentSearcher.mergeHybridResults(textLayerRects: [Self.phoneInTheLayer], ocr: page)
        #expect(merged.map(\.id) == [address.id], "\(merged.map(\.matchedText))")
        let before = DocumentSearcher.mergeHybridResults(textLayerRects: [Self.phoneInTheLayer], ocr: [phone])
        #expect(merged.filter { !$0.isUncorrectedReadingAddition }.map(\.id) == before.map(\.id),
                "the corrected results come out as they do with no addition")
    }

    @Test("An addition over a text-layer rect no corrected result took repeats it and is dropped; each rect accounts for one result")
    func additionOverAnUnclaimedRect() {
        let number = CGRect(x: 0.30, y: 0.50, width: 0.20, height: 0.02)
        let addition = Self.ocr(CGRect(x: 0.10, y: 0.495, width: 0.50, height: 0.03), "515-555-0181", .phone, addition: true)
        #expect(DocumentSearcher.mergeHybridResults(textLayerRects: [number], ocr: [addition]).isEmpty)
        let second = Self.ocr(CGRect(x: 0.10, y: 0.495, width: 0.50, height: 0.03), "515-555-0188", .phone, addition: true)
        #expect(DocumentSearcher.mergeHybridResults(textLayerRects: [number], ocr: [addition, second]).map(\.id) == [second.id])
    }
}
