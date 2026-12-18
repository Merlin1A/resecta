import Testing
import Foundation
import PDFKit
@testable import RedactionEngine

// Many thin boxes over one match, each under the touched threshold on its
// own. The boxes on a match that are not neighbours' boxes are read together:
// at the threshold or more they are boxes drawn over it, and a part left bare
// is a shortfall. Boxes that each cover another match stay neighbours' boxes,
// however many there are.

@Suite("Coverage check: thin boxes over one match are read together", .tags(.search, .critical))
struct RegionCoverageThinBoxTests {

    private typealias Match = RegionCoverage.PageMatch
    private typealias Source = RedactionRegion.Source

    private static let columns = RegionCoverage.gridColumns
    private static let samples = CGFloat(RegionCoverage.gridColumns * RegionCoverage.gridRows)

    private static func box(_ rect: CGRect, _ source: Source = .manual) -> RedactionRegion {
        RedactionRegion(id: UUID(), normalizedRect: rect, source: source)
    }

    /// A box over `rows` sample rows of one sample column of `match`, the rows counted from its lower edge.
    private static func sliver(of match: CGRect, column: Int, rows: Range<Int>) -> CGRect {
        let dx = match.width / CGFloat(columns), dy = match.height / CGFloat(RegionCoverage.gridRows)
        return CGRect(x: match.minX + (CGFloat(column) + 0.01) * dx, y: match.minY + CGFloat(rows.lowerBound) * dy,
                      width: 0.98 * dx, height: CGFloat(rows.count) * dy)
    }

    /// `count` columns of `match`, spread evenly, each under two boxes (five rows, then one): each box is under the threshold.
    private static func slivers(over match: CGRect, columns count: Int, _ source: Source = .manual) -> [RedactionRegion] {
        (0..<count).flatMap { i -> [RedactionRegion] in
            let column = Int((Double(i) + 0.5) * Double(columns) / Double(count))
            return [box(sliver(of: match, column: column, rows: 0..<5), source), box(sliver(of: match, column: column, rows: 5..<6), source)]
        }
    }

    private static func fraction(_ match: CGRect, _ boxes: [RedactionRegion]) -> CGFloat {
        RegionCoverage.coveredFraction(of: match, by: boxes)
    }

    private static func eachIsThin(_ match: CGRect, _ boxes: [RedactionRegion]) -> Bool {
        boxes.allSatisfy { fraction(match, [$0]) < RegionCoverage.touchedThreshold }
    }

    // MARK: - On a page

    @Test("A typed name under thin boxes, each under 2 %: the name is partly covered, whether the boxes were drawn by hand or placed by the search",
          arguments: [(6, false), (16, false), (24, false), (32, false), (40, false), (47, false), (40, true)])
    func nameUnderThinBoxes(columns: Int, placedBySearch: Bool) async throws {
        let term = "THOMPSON"
        let doc = try #require(PDFDocument(data: TestFixtures.textPagesPDF(["Account holder MARGARET THOMPSON of the north office"])))
        var rects: [CGRect] = []
        for await r in DocumentSearcher().search(SendablePDFDocument(doc), mode: .text(term, options: SearchOptions()), progress: { _, _ in }) {
            rects.append(r.normalizedRect)
        }
        try #require(rects.count == 1, "one match of the name: \(rects)")
        let boxes = Self.slivers(over: rects[0], columns: columns, placedBySearch ? .searchMatch(term: term) : .manual)
        try #require(Self.eachIsThin(rects[0], boxes), "every box is under the threshold on its own")

        let coverage = try await RegionCoverage.check(
            source: SendablePDFDocument(doc), requests: [TestFixtures.textRequest(term)], regions: [0: boxes])
        #expect(coverage.shortfalls == [RegionCoverage.Shortfall(pageIndex: 0, requestIndex: 0, coveredFraction: Self.fraction(rects[0], boxes))])
        #expect(coverage.excusedMatches == 0, "\(coverage)")
    }

    // MARK: - The rule

    private static let name = CGRect(x: 0.10, y: 0.50, width: 0.48, height: 0.024)
    private static let lineAbove = CGRect(x: 0.10, y: 0.53, width: 0.48, height: 0.024)

    /// The box of the line above, reaching down onto the top sample row of `name`.
    private static let neighbourBox = box(CGRect(x: 0.09, y: 0.5205, width: 0.50, height: 0.035), .searchMatch(term: "ABOVE"))

    private static func typed(_ rect: CGRect, _ term: String, request: Int = 0) -> Match {
        Match(requestIndex: request, rect: rect, term: term)
    }

    @Test("A neighbour's box over 2 % of the name does not excuse the thin boxes drawn on it as well")
    func neighbourBoxBesideThinBoxes() throws {
        let matches = [Self.typed(Self.name, "NAME"), Self.typed(Self.lineAbove, "ABOVE", request: 1)]
        try #require(Self.fraction(Self.name, [Self.neighbourBox]) >= RegionCoverage.touchedThreshold)
        try #require(Self.fraction(Self.lineAbove, [Self.neighbourBox]) == 1)
        let alone = RegionCoverage.pageJudgement(page: 0, matches: matches, boxes: [Self.neighbourBox])
        #expect(alone.shortfalls.isEmpty && alone.excused == 1, "the neighbour's box alone: \(alone)")

        let boxes = [Self.neighbourBox] + [4, 14, 24, 34, 44].map { Self.box(Self.sliver(of: Self.name, column: $0, rows: 0..<5)) }
        try #require(Self.eachIsThin(Self.name, Array(boxes.dropFirst())))
        let judged = RegionCoverage.pageJudgement(page: 0, matches: matches, boxes: boxes)
        #expect(judged.shortfalls == [RegionCoverage.Shortfall(pageIndex: 0, requestIndex: 0, coveredFraction: Self.fraction(Self.name, boxes))])
        #expect(judged.excused == 0, "\(judged)")
    }

    @Test("The boxes that are no neighbour's count from 2 % together: five samples of 288 beside a neighbour's box are excused, six in two boxes are not")
    func theThresholdTogether() throws {
        let matches = [Self.typed(Self.name, "NAME"), Self.typed(Self.lineAbove, "ABOVE", request: 1)]
        let first = Self.box(Self.sliver(of: Self.name, column: 10, rows: 0..<3))
        let two = Self.box(Self.sliver(of: Self.name, column: 30, rows: 0..<2))
        let three = Self.box(Self.sliver(of: Self.name, column: 30, rows: 0..<3))
        try #require(Self.fraction(Self.name, [first, two]) == 5 / Self.samples)
        try #require(Self.fraction(Self.name, [first, three]) == 6 / Self.samples)
        let under = RegionCoverage.pageJudgement(page: 0, matches: matches, boxes: [Self.neighbourBox, first, two])
        #expect(under.shortfalls.isEmpty && under.excused == 1, "\(under)")
        let over = RegionCoverage.pageJudgement(page: 0, matches: matches, boxes: [Self.neighbourBox, first, three])
        #expect(over.shortfalls.map(\.requestIndex) == [0] && over.excused == 0, "\(over)")
    }

    // MARK: - What stays excused

    /// A long match with a one-letter match of another search on every fourth column, each under its own box.
    private static func letters(term: String, source: Source) -> (matches: [Match], boxes: [RedactionRegion]) {
        let rects = stride(from: 2, to: columns, by: 4).map { sliver(of: name, column: $0, rows: 0..<5) }
        return (rects.map { typed($0, term, request: 1) }, rects.map { box($0, source) })
    }

    @Test("A long match left unticked under the one-letter boxes of another search stays excused: each box covers a letter that search found")
    func lettersOfAnotherSearch() throws {
        let (letters, boxes) = Self.letters(term: "e", source: .searchMatch(term: "e"))
        try #require(boxes.count == 12 && Self.eachIsThin(Self.name, boxes))
        try #require(Self.fraction(Self.name, boxes) >= RegionCoverage.touchedThreshold)
        let judged = RegionCoverage.pageJudgement(page: 0, matches: [Self.typed(Self.name, "a long phrase")] + letters, boxes: boxes)
        #expect(judged.shortfalls.isEmpty && judged.excused == 1, "\(judged)")
    }

    @Test("The same for a Scan match: excused when unticked, a match with no box when its own box is gone; under thin boxes drawn by hand it is partly covered",
          arguments: [true, false])
    func scanMatch(unticked: Bool) throws {
        var scan = Match(requestIndex: 0, rect: Self.name, term: PIICategory.address.rawValue)
        scan.isScan = true
        scan.unselected = unticked
        let (letters, boxes) = Self.letters(term: "e", source: .searchMatch(term: "e"))
        let judged = RegionCoverage.pageJudgement(page: 0, matches: [scan] + letters, boxes: boxes)
        #expect(judged.shortfalls.isEmpty && judged.excused == 1, "\(judged)")
        #expect(judged.unboxedScan == (unticked ? 0 : 1), "\(judged)")

        let drawn = Self.slivers(over: Self.name, columns: 16)
        try #require(Self.eachIsThin(Self.name, drawn))
        let underDrawn = RegionCoverage.pageJudgement(page: 0, matches: [scan], boxes: drawn)
        #expect(underDrawn.shortfalls.map(\.requestIndex) == [0], "\(underDrawn)")
        #expect(underDrawn.excused == 0 && underDrawn.unboxedScan == 0, "\(underDrawn)")
    }

    // MARK: - Never fewer shortfalls than one box at a time

    /// SplitMix64, so every run reads the same pages.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// The same question asked one box at a time: does a box that is 2 % of the match on its own, and no neighbour's, lie on it?
    private static func shortOneBoxAtATime(_ m: Int, _ matches: [Match], _ boxes: [RedactionRegion]) -> Bool {
        let whole = fraction(matches[m].rect, boxes)
        guard whole >= RegionCoverage.touchedThreshold, whole < RegionCoverage.coveredThreshold else { return false }
        return boxes.contains { box in
            fraction(matches[m].rect, [box]) >= RegionCoverage.touchedThreshold
                && !matches.indices.contains {
                    $0 != m && fraction(matches[$0].rect, [box]) >= RegionCoverage.coveredThreshold
                        && RegionCoverage.vouches(matches[$0], for: box)
                }
        }
    }

    @Test("Over 400 seeded pages, every match that one box at a time reports is reported, and the boxes read together report more")
    func neverFewerShortfalls() {
        var rng = Seeded(state: 20_261_218)
        let terms = ["A", "B"]
        var oneAtATime = 0, onlyTogether = 0
        for page in 0..<400 {
            let matches = (0..<Int.random(in: 1...4, using: &rng)).map { i in
                var match = Match(requestIndex: i, rect: CGRect(
                    x: 0.1 + CGFloat.random(in: 0...0.2, using: &rng), y: 0.5 + CGFloat(i) * 0.02,
                    width: CGFloat.random(in: 0.02...0.4, using: &rng), height: 0.024), term: terms.randomElement(using: &rng)!)
                match.unselected = Int.random(in: 0..<4, using: &rng) == 0
                return match
            }
            let boxes = (0..<Int.random(in: 1...14, using: &rng)).map { _ -> RedactionRegion in
                let on = matches.randomElement(using: &rng)!.rect
                let source: Source = Bool.random(using: &rng) ? .manual : .searchMatch(term: terms.randomElement(using: &rng)!)
                if Int.random(in: 0..<5, using: &rng) == 0 {
                    return Self.box(on.insetBy(dx: -0.002, dy: -CGFloat.random(in: 0.0005...0.008, using: &rng)), source)
                }
                return Self.box(Self.sliver(of: on, column: Int.random(in: 0..<Self.columns, using: &rng),
                                            rows: 0..<Int.random(in: 1...6, using: &rng)), source)
            }
            let reported = Set(RegionCoverage.pageShortfalls(page: 0, matches: matches, boxes: boxes).map(\.requestIndex))
            for m in matches.indices {
                let whole = Self.fraction(matches[m].rect, boxes)
                if Self.shortOneBoxAtATime(m, matches, boxes) {
                    oneAtATime += 1
                    #expect(reported.contains(m), "page \(page), match \(m): \(matches) \(boxes.map(\.normalizedRect))")
                } else if reported.contains(m), whole >= RegionCoverage.touchedThreshold, whole < RegionCoverage.coveredThreshold {
                    onlyTogether += 1
                }
            }
        }
        #expect(oneAtATime > 50, "\(oneAtATime)")
        #expect(onlyTogether > 5, "\(onlyTogether)")
    }
}
