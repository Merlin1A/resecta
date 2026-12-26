import CoreGraphics
import Foundation
import Testing
@testable import RedactionEngine

// Text recognition can lose an accent. Scan looks for a person's own terms on
// a recognised page once more with the accents off both sides, as typed search
// does, and lists what only that gives beside the rest: once for each time the
// page prints it, and never where a row already shows it. All other rows stay
// as they are, and typed text is compared as before.

@Suite("Scan lists a person's own term on a recognised page also where its accent is lost", .tags(.search))
struct ScanTermsOnRecognisedPagesTests {

    struct Page: Sendable, CustomTestStringConvertible {
        let scan: CourierPageScan
        /// The rows by name, in order; a star marks one found only without
        /// accents. `ofOneReading`: where the fast reading is not asked for.
        let rows: [String], ofOneReading: [String]
        var testDescription: String { "\(scan.alwaysFlag) on \(scan.testDescription)" }

        init(_ term: String, typed: [String] = [], read: [String] = [], fast: [String]? = nil, _ rows: [String], ofOneReading: [String]? = nil) {
            scan = CourierPageScan(typed: typed, read: read, fast: fast, categories: [.ssn], alwaysFlag: [term])
            (self.rows, self.ofOneReading) = (rows, ofOneReading ?? rows)
        }
    }

    static let pages: [Page] = [
        // A scanned page.
        Page("García", read: ["Paid to Garcia today"], ["read Custom: Garcia*"]),
        Page("Garcia", read: ["Paid to García today"], ["read Custom: García*"]),
        Page("García", read: ["Paid to García today"], ["read Custom: García"]),
        Page("García", read: ["Garcia and Garcia", "no name here", "García, Garcia"],
             ["read Custom: Garcia*", "read Custom: Garcia*", "read Custom: García", "read Custom: Garcia*"]),
        Page("Inés", read: ["Her business with Ines"], ["read Custom: Ines*"]),
        // Typed text alone.
        Page("García", typed: ["Paid to Garcia today"], []),
        Page("García", typed: ["Paid to García today"], ["typed Custom: García"]),
        // Typed text and a picture: the typed row shows the word already.
        Page("García", typed: ["Paid to García today"], read: ["Paid to Garcia today"], ["typed Custom: García"]),
        Page("García", typed: ["Paid to García today"], read: ["Paid to Garcia today, Garcia"], ["typed Custom: García", "read Custom: Garcia*"]),
        Page("García", typed: ["Paid to Garcia today"], read: ["Paid to Garcia today"], ["read Custom: Garcia*"]),
        // The two readings of one page.
        Page("García", read: ["Paid to García today"], fast: ["Paid to Garcia today"], ["read Custom: García"]),
        Page("Garcia", read: ["Paid to García today"], fast: ["Paid to Garcia today"], ["read Custom: Garcia"], ofOneReading: ["read Custom: García*"]),
        Page("García", read: ["Paid to Garcia today"], fast: ["Paid to Garcia today"], ["read Custom: Garcia*"]),
        Page("García", read: ["Paid to Garda today"], fast: ["Paid to Garcia today"], ["read Custom: Garcia*"], ofOneReading: []),
        // The look-alike correction reads "1505" as letters: the name stands
        // in both of its readings, the number in one of them.
        Page("García", read: ["Acct 1505 Garcia"], ["read Custom: Garcia*"]),
        Page("Peña 1505", read: ["Acct Pena 1505"], ["read Custom: Pena 1505*"]),
    ]

    private static func name(_ row: SearchResult) -> String { CourierPageScan.name(row) + (row.scanLimit == .withoutAccents ? "*" : "") }

    @Test("What Scan lists of one term", arguments: pages)
    func rows(page: Page) async throws {
        let rows = try await page.scan.rows(at: .balanced)
        #expect(rows.map(Self.name) == (DocumentSearcher.readsFastOCRBeside ? page.rows : page.ofOneReading))
        for row in rows where row.scanLimit == .withoutAccents {
            #expect(row.isAddedBeside && row.hasBox, "it moves and replaces no other row")
        }
    }

    @Test("Every other row of the page is the one it was")
    func otherRows() async throws {
        let lines = ["Garcia SSN 219-09-9999, García", "Acct 1505 Garcia", "SSN 515-50-1855"]
        for typed in [[], ["SSN 219-09-9999", "García"]] {
            func scan(_ terms: [String]) async throws -> [SearchResult] {
                try await CourierPageScan(typed: typed, read: lines, fast: lines, alwaysFlag: terms).rows(at: .balanced)
            }
            func shape(_ rows: [SearchResult]) -> [String] { rows.map { "\(CourierPageScan.name($0)) \($0.normalizedRect) \($0.isAddedBeside)" } }
            let without = try await scan([]), with = try await scan(["GÁRCIA"])
            #expect(shape(with.filter { $0.term != "Custom" }) == shape(without))
            #expect(with.contains { $0.scanLimit == .withoutAccents } && !without.isEmpty)
        }
    }

    // MARK: - The readings merged

    typealias Hit = DocumentSearcher.OCRScanHit

    @Test("On random readings the merge gives what it gave without the terms found only without accents", arguments: [1, 2, 3])
    func randomReadings(seed: UInt64) {
        var random = OptionalSpaceMatchTests.Seeded(state: seed), added = 0, leftOut = 0
        func hits(_ most: Int, x: Double = 0.1) -> [Hit] {
            (0..<Int.random(in: 0...most, using: &random)).map { _ in
                let start = Int.random(in: 0...5, using: &random) * 10 + [0, 5].randomElement(using: &random)!
                var hit = ScanMergedReadingsTests.hit(start..<start + 4, term: "Custom", x: x)
                if Bool.random(using: &random) { hit.result = hit.result.foundWithoutAccents() }
                return hit
            }.sorted { $0.range.location < $1.range.location }
        }
        for number in 0..<500 {
            // The fast reading's boxes lie a little to one side, so that a row
            // without the union of both shows.
            let corrected = hits(4), uncorrected = hits(4)
            let fast = number % 2 == 0 ? [] : hits(3, x: number % 4 == 1 ? 0.08 : 0.12)
            func asPrinted(_ hits: [Hit]) -> [Hit] { hits.filter { !$0.result.isFoundWithoutAccents } }
            func shape(_ rows: [SearchResult]) -> [String] {
                rows.map { "\($0.id) \($0.normalizedRect) \($0.isAddedBeside) \($0.isUncorrectedReadingAddition)" }
            }
            let before = DocumentSearcher.mergedReadings(
                corrected: asPrinted(corrected), uncorrected: asPrinted(uncorrected), fast: asPrinted(fast), lines: ScanMergedReadingsTests.lines)
            let after = DocumentSearcher.recognisedScan(corrected: corrected, uncorrected: uncorrected, fast: fast, lines: ScanMergedReadingsTests.lines)
            let rows = after.listed, new = rows.filter(\.isFoundWithoutAccents)
            // Each word found only without accents is on a row of its line, or
            // a reading gives it there with its accents, and the merge has
            // placed that. (Where the fast reading gives another word of the
            // line, the merge keeps one row for the two, as before.)
            let readings = corrected + uncorrected + fast
            func isListed(_ hit: Hit, in rows: [SearchResult]) -> Bool {
                rows.contains { $0.matchedText == hit.result.matchedText && abs($0.normalizedRect.midY - hit.result.normalizedRect.midY) < 0.01 }
            }
            let open = readings.filter { hit in
                hit.result.isFoundWithoutAccents && !asPrinted(readings).contains { $0.range == hit.range } && !isListed(hit, in: rows)
            }
            // The rows of the term cover the whole box of every hit, but for
            // the one case of `boxOfTheOtherReading`.
            let bare = readings.filter { !DocumentSearcher.coveredWhole($0.result, by: rows) }
            let notCovered = bare.filter { !$0.result.isFoundWithoutAccents || !isListed($0, in: before.results) }
            leftOut += bare.count
            guard notCovered.isEmpty else {
                Issue.record("readings \(number): no row covers \(notCovered.map { "\($0.range) \($0.result.normalizedRect)" }) of \(shape(rows))")
                return
            }
            guard shape(after.results) == shape(before.results), open.isEmpty,
                  shape(rows.filter { !$0.isFoundWithoutAccents }) == shape(before.results) else {
                Issue.record("readings \(number): \(shape(after.results)), not \(shape(before.results)); open: \(open.map(\.range))")
                return
            }
            added += new.count
        }
        #expect(added > 100, "\(added) rows found only without accents")
        #expect(leftOut > 0, "no page held the case of boxOfTheOtherReading")
    }

    /// A known limit, where the fast reading is read beside the accurate one.
    /// The accurate reading has "García" on a line, the fast one "Garcia" on
    /// the same line, in a box that begins a little further left. The word is
    /// listed as it is, by the box of the reading that has it so, and that row
    /// stays the one it was: the strip only the other box holds is under none.
    @Test("A row that lists the word as it is does not take in the box of a reading that lost the accent")
    func boxOfTheOtherReading() throws {
        let asItIs = ScanMergedReadingsTests.hit(0..<4, term: "Custom")
        var lost = ScanMergedReadingsTests.hit(0..<4, term: "Custom", x: 0.08)
        lost.result = lost.result.foundWithoutAccents()
        func rows(accurate: Hit, fast: Hit) -> [SearchResult] {
            DocumentSearcher.recognisedScan(corrected: [accurate], uncorrected: [], fast: [fast], lines: ScanMergedReadingsTests.lines).listed
        }
        let row = try #require(rows(accurate: asItIs, fast: lost).first)
        #expect(row.id == asItIs.result.id && row.normalizedRect == asItIs.result.normalizedRect)
        #expect(rows(accurate: asItIs, fast: lost).count == 1 && !DocumentSearcher.coveredWhole(lost.result, by: [row]))
        // Lost by both, the row takes both boxes.
        var lostToo = asItIs
        lostToo.result = lostToo.result.foundWithoutAccents()
        let both = rows(accurate: lostToo, fast: lost)
        #expect(both.count == 1 && [lostToo, lost].allSatisfy { DocumentSearcher.coveredWhole($0.result, by: both) })
    }
}
