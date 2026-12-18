import CoreGraphics
import Foundation
import Testing
@testable import RedactionEngine

// A recognised line is read through the confusable correction and as Vision
// read it. A result of the second reading that shared one character with a
// result of the first was left out whole, and what only it named was on no
// row. It is now listed beside the rest (`isAddedBeside`) unless the first
// reading's results together hold every letter and digit of it.

@Suite("Scan lists what only one reading of a recognised line names", .tags(.search))
struct ScanMergedReadingsTests {

    // MARK: - Whole pages

    struct Page: Sendable, CustomTestStringConvertible {
        let scan: CourierPageScan
        /// Words that have to be covered, with their line.
        let words: [(words: String, line: Int)]
        var testDescription: String { scan.testDescription }
    }

    /// Always Flag patterns that each reading matches in part: the corrected
    /// reading gives "ISOS" for "1505" and "OISBI" for "01581".
    static let pages: [Page] = [
        Page(scan: CourierPageScan(read: ["Acct 1505", "Jane", "Doe"], alwaysFlagPatterns: [#"Acct \d{4}\s+\w+"#, #"Jane\s+Doe"#]),
             words: [("Acct 1505", 0), ("Jane", 1), ("Doe", 2)]),
        Page(scan: CourierPageScan(read: ["Acct 1505 Sean", "O\u{2019}Brien"], alwaysFlag: ["O\u{2019}Brien"],
                                   alwaysFlagPatterns: [#"Acct \d{4}\s+\w+\s+O.Brien"#]),
             words: [("Acct 1505 Sean", 0), ("O\u{2019}Brien", 1)]),
        Page(scan: CourierPageScan(read: ["Jane", "Unit 1505"], alwaysFlag: ["Unit 1505"], alwaysFlagPatterns: [#"Jane\s+Unit"#]),
             words: [("Jane", 0), ("Unit 1505", 1)]),
        Page(scan: CourierPageScan(read: ["1501 Oak Street", "c/o Mary", "Smith, Westborough, MA 01581"], indents: [6, 9],
                                   alwaysFlagPatterns: [#"Mary\s+Smith"#]),
             words: [("1501 Oak Street", 0), ("c/o Mary", 1), ("Smith, Westborough, MA 01581", 2)]),
    ]

    @Test("What one reading matches stays covered where the other matches a part of it", arguments: pages)
    func partsOfOneMatch(page: Page) async throws {
        for setting in CourierPageScan.settings {
            let rows = try await page.scan.rows(at: setting)
            for (words, line) in page.words {
                #expect(page.scan.covers(words, onLine: line, of: page.scan.read, by: rows), "\(words) at \(setting): \(rows.map(CourierPageScan.name))")
            }
        }
    }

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

    static func merged(_ corrected: [Hit], _ uncorrected: [Hit], fast: [Hit] = []) -> [SearchResult] {
        DocumentSearcher.mergedReadings(corrected: corrected, uncorrected: uncorrected, fast: fast, lines: lines).results
    }

    @Test("A result of the uncorrected reading is left out only where the corrected results together hold its letters and digits")
    func heldTogether() {
        let wide = Self.hit(0..<9)
        #expect(Self.merged([Self.hit(0..<2)], [wide]).map(\.isAddedBeside) == [false, true])
        #expect(Self.merged([Self.hit(0..<4), Self.hit(5..<9)], [wide]).count == 2, "the space between the two is no word")
        #expect(Self.merged([Self.hit(0..<4), Self.hit(6..<9)], [wide]).count == 3)
        let added = Self.merged([Self.hit(0..<2)], [wide]).last
        #expect(added?.isUncorrectedReadingAddition == true, "the checks' second run, made without that reading, knows it by its mark")
    }

    @Test("An address with no range is left out where the corrected results touch each of its lines")
    func rangelessAddress() {
        let block = Self.hit(0..<20, term: "address", ranged: false)
        #expect(Self.merged([Self.hit(0..<2)], [block]).map(\.isAddedBeside).sorted { !$0 && $1 } == [false, false])
        #expect(Self.merged([Self.hit(0..<2, term: "address"), Self.hit(12..<14, term: "address")], [block]).count == 2)
        #expect(Self.merged([Self.hit(0..<2, term: "address")], [block]).count == 2, "its second line is touched by none")
    }

    /// The list as it was made before: an uncorrected result only where no
    /// corrected one lies.
    static func list(_ corrected: [Hit], _ uncorrected: [Hit], fast: [Hit]) -> [SearchResult] {
        let union = DocumentSearcher.unionFastOCRResults(accurate: corrected.map(\.result), fast: fast.map(\.result))
        let ids = Set(corrected.map(\.result.id))
        return DocumentSearcher.addingUncorrectedOnly(
            DocumentSearcher.uncorrectedReadingOnly(uncorrected, besides: corrected), to: union, fastOnly: union.filter { !ids.contains($0.id) })
    }

    @Test("On random readings the list stays as it was, and every result lies in what is listed", arguments: [1, 2, 3])
    func randomReadings(seed: UInt64) {
        var random = OptionalSpaceMatchTests.Seeded(state: seed), added = 0
        func hits(_ most: Int) -> [Hit] {
            (0..<Int.random(in: 0...most, using: &random)).map { _ in
                let ranged = Int.random(in: 0..<4, using: &random) > 0, start = Int.random(in: 0...50, using: &random)
                let term = ranged ? ["phone", "ssn"].randomElement(using: &random)! : "address"
                let end = min(start + Int.random(in: 1...18, using: &random), 60)
                return ranged ? Self.hit(start..<end, term: term, beside: Int.random(in: 0..<4, using: &random) == 0)
                    : Self.hit(start / 10 * 10..<(end + 9) / 10 * 10, term: term, ranged: false, beside: Bool.random(using: &random))
            }.sorted { $0.range.location < $1.range.location }
        }
        for number in 0..<700 {
            let corrected = hits(4), uncorrected = hits(4), fast = number % 2 == 0 ? [] : hits(3)
            let rows = Self.merged(corrected, uncorrected, fast: fast)
            func own(_ hits: [Hit]) -> [Hit] { hits.filter { !$0.result.isAddedBeside } }
            let before = Self.list(own(corrected), own(uncorrected), fast: own(fast))
            let listed = rows.filter { !$0.isAddedBeside }
            let same = listed.map(\.id) == before.map(\.id) && listed.map(\.normalizedRect) == before.map(\.normalizedRect)
                && listed.map(\.isUncorrectedReadingAddition) == before.map(\.isUncorrectedReadingAddition)
            let open = (corrected + uncorrected + fast).filter { !Self.isCovered($0, by: rows) }
            guard same, open.isEmpty else {
                Issue.record("readings \(number): list as before: \(same); open: \(open.map(\.range)) of \(corrected.map(\.range)), \(uncorrected.map(\.range)), \(fast.map(\.range))")
                return
            }
            added += rows.count - listed.count
        }
        #expect(added > 100, "\(added) rows beside")
    }

    /// Whether the boxes of `rows` cover the middle of each line the result
    /// holds a letter or digit on.
    static func isCovered(_ hit: Hit, by rows: [SearchResult]) -> Bool {
        Set(hit.characters.map { $0 / 10 }).allSatisfy { line in
            rows.contains { $0.normalizedRect.contains(CGPoint(x: hit.result.normalizedRect.midX, y: 0.925 - 0.1 * Double(line))) }
        }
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

    @Test("What was left out only for the boxes over it is kept by name, so that it can be asked about again")
    func coveredByBoxIsKept() {
        let onFast = Self.hit(10..<14), besideOnFast = Self.hit(12..<16, beside: true), uncorrected = Self.hit(15..<19)
        let scan = DocumentSearcher.mergedReadings(corrected: [Self.hit(0..<9)], uncorrected: [uncorrected, Self.hit(0..<4)],
                                                   fast: [onFast, besideOnFast], lines: Self.lines)
        #expect(scan.results.map(\.id).contains(onFast.result.id) && scan.results.count == 2)
        #expect(Set(scan.coveredByBox.map(\.id)) == [besideOnFast.result.id, uncorrected.result.id],
                "not the one whose characters the corrected reading holds")
        #expect(scan.words[uncorrected.result.id]?.text.isEmpty == false, "each has its words")
    }
}
