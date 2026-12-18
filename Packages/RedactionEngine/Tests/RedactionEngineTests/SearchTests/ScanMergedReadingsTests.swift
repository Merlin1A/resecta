import CoreGraphics
import Foundation
import Testing
@testable import RedactionEngine

// A recognised page is read through the confusable correction, as Vision read
// it, and on iOS 27 by the fast reader too. What the overlap step leaves out
// on a reading is listed beside the rest (`isAddedBeside`) unless the results
// listed already hold it.

@Suite("Scan lists what only one reading of a recognised line names", .tags(.search))
struct ScanMergedReadingsTests {

    // MARK: - The readings merged

    typealias Hit = DocumentSearcher.OCRScanHit

    /// A line is ten characters, each a hundredth of the page wide.
    static let text = String(repeating: "ab12 c345\n", count: 6)
    static let lines = (0..<6).map { NSRange(location: 10 * $0, length: 10) }

    /// A result on `characters` of one line (or whole lines), as Scan makes it:
    /// its box is every whole line it touches.
    static func hit(_ characters: Range<Int>, term: String = "phone", x: Double = 0.1, width: Double = 0.6, ranged: Bool = true,
                    beside: Bool = false) -> Hit {
        let first = characters.lowerBound / 10, last = (characters.upperBound - 1) / 10
        let words = (text as NSString).substring(with: NSRange(characters))
        var hit = Hit(result: SearchResult(
            pageIndex: 0, normalizedRect: CGRect(x: x, y: 0.9 - 0.1 * Double(last), width: width, height: 0.05 + 0.1 * Double(last - first)),
            matchedText: words, contextSnippet: words, source: .ocr(confidence: 0.9), term: term).addedBeside(beside),
                      range: ranged ? NSRange(characters) : NSRange(location: 60, length: 0))
        hit.characters = DocumentSearcher.lettersAndDigits(IndexSet(integersIn: characters), in: text as NSString)
        return hit
    }

    // MARK: - The fast reading, compared by its boxes

    @Test("A result is given up for the boxes of its term only where they cover its whole box")
    func coveredWhole() {
        func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double, term: String = "phone") -> SearchResult {
            SearchResult(pageIndex: 0, normalizedRect: CGRect(x: x, y: y, width: width, height: height), matchedText: "x", contextSnippet: "x",
                         source: .ocr(confidence: 0.9), term: term)
        }
        let result = rect(0.25, 0.25, 0.5, 0.25)
        func covered(_ rows: [SearchResult]) -> Bool { DocumentSearcher.coveredWhole(result, by: rows) }
        #expect(!covered([]))
        #expect(covered([rect(0.25, 0.25, 0.5, 0.25)]))
        #expect(!covered([rect(0.25, 0.25, 0.5, 0.25, term: "ssn")]))
        #expect(!covered([rect(0.25, 0.25, 0.375, 0.25)]), "three quarters of it")
        #expect(covered([rect(0.125, 0.25, 0.375, 0.25), rect(0.5, 0.125, 0.5, 0.5)]), "two together")
        #expect(!covered([rect(0.25, 0.25, 0.25, 0.25), rect(0.5, 0.25, 0.25, 0.125)]), "a corner is open")
        let unplaced = SearchResult.unboxed(pageIndex: 0, matchedText: "219", contextSnippet: "219", source: .ocr(confidence: 0.9), term: "phone")
        #expect(DocumentSearcher.coveredWhole(unplaced, by: [unplaced]) && !DocumentSearcher.coveredWhole(unplaced, by: [result]))
    }

    @Test("Random boxes are judged as a count of the small squares they cover")
    func coveredWholeOnAGrid() {
        var random = OptionalSpaceMatchTests.Seeded(state: 9), covered = 0
        func box() -> (Range<Int>, Range<Int>) {
            func side() -> Range<Int> { let from = Int.random(in: 0...5, using: &random); return from..<Int.random(in: from + 1...8, using: &random) }
            return (side(), side())
        }
        for _ in 0..<4_000 {
            let own = box(), others = (0..<Int.random(in: 1...6, using: &random)).map { _ in box() }
            func row(_ box: (Range<Int>, Range<Int>)) -> SearchResult {
                SearchResult(pageIndex: 0, normalizedRect: CGRect(x: Double(box.0.lowerBound) / 8, y: Double(box.1.lowerBound) / 8,
                                                                  width: Double(box.0.count) / 8, height: Double(box.1.count) / 8),
                             matchedText: "x", contextSnippet: "x", source: .ocr(confidence: 0.9), term: "phone")
            }
            let expected = own.0.allSatisfy { x in own.1.allSatisfy { y in others.contains { $0.0.contains(x) && $0.1.contains(y) } } }
            #expect(DocumentSearcher.coveredWhole(row(own), by: others.map(row)) == expected, "\(own) by \(others)")
            covered += expected ? 1 : 0
        }
        #expect(covered > 300, "\(covered)")
    }

    @Test("A row beside the list is left out where the list, with the uncorrected results in it, holds it, and is kept by name")
    func addedRowTheListHolds() {
        func scan(_ corrected: [Hit], _ uncorrected: [Hit]) -> DocumentSearcher.RecognisedScan {
            DocumentSearcher.mergedReadings(corrected: corrected, uncorrected: uncorrected, fast: [], lines: Self.lines)
        }
        let listed = Self.hit(0..<2), other = Self.hit(5..<9), wide = Self.hit(0..<9, beside: true), wider = Self.hit(0..<14, beside: true)
        let part = scan([listed, wide], [other])
        #expect(part.results.count == 3 && part.coveredByBox.isEmpty, "two digits are open")
        let whole = Self.hit(2..<9), both = scan([listed, wide], [whole])
        #expect(Set(both.results.map(\.id)) == [listed.result.id, whole.result.id] && both.coveredByBox.map(\.id) == [wide.result.id])
        #expect(scan([listed, wider], [whole]).results.map(\.id).contains(wider.result.id), "it goes on over the next line")
        // One the corrected results alone hold is listed for a reason of its
        // own: an address beside its state's code.
        #expect(scan([Self.hit(0..<9), Self.hit(0..<9, beside: true)], []).results.count == 2)
    }

    @Test("A fast result beside the list is left out where the list or a corrected result beside it covers its box")
    func addedFastRowIsCovered() {
        func scan(_ corrected: [Hit], _ fast: [Hit]) -> DocumentSearcher.RecognisedScan {
            DocumentSearcher.mergedReadings(corrected: corrected, uncorrected: [], fast: fast, lines: Self.lines)
        }
        let accurate = Self.hit(0..<9, beside: true), fast = Self.hit(1..<8, beside: true), wide = Self.hit(0..<9, width: 0.7, beside: true)
        let same = scan([accurate], [fast])
        #expect(same.results.map(\.id) == [accurate.result.id] && same.coveredByBox.map(\.id) == [fast.result.id])
        #expect(scan([Self.hit(0..<9)], [fast]).results.count == 1)
        #expect(scan([accurate], [Self.hit(1..<8, term: "ssn", beside: true)]).results.count == 2, "another term's")
        #expect(scan([Self.hit(0..<9, term: "ssn", beside: true)], [wide]).results.count == 2)
        // A listed fast result merged with a corrected one has no row of its
        // own: it is kept by name, as that row can go as a typed one's repeat.
        let listed = Self.hit(0..<9), merged = Self.hit(1..<8), pair = scan([listed], [merged])
        #expect(pair.results.map(\.id) == [listed.result.id] && pair.coveredByBox.map(\.id) == [merged.result.id])
    }

    @Test("A corrected result that gives way to more fast ones is kept by name, in the list and beside it", arguments: [false, true])
    func gaveWayToFastRows(beside: Bool) {
        let wide = Self.hit(0..<9, beside: beside), fast = [Self.hit(0..<4, beside: beside), Self.hit(5..<9, beside: beside)]
        let scan = DocumentSearcher.mergedReadings(corrected: [wide], uncorrected: [], fast: fast, lines: Self.lines)
        let given = beside ? fast.map(\.result.id) : [wide.result.id]
        #expect(Set(scan.results.map(\.id) + scan.coveredByBox.map(\.id)) == Set(([wide] + fast).map(\.result.id)))
        #expect(Set(scan.coveredByBox.map(\.id)) == Set(given), "\(scan.results.count) rows")
    }
}
