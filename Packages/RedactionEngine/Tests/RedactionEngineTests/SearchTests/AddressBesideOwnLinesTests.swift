import CoreGraphics
import Foundation
import Testing
@testable import RedactionEngine

// From a ZIP line the assembler walks up to three lines above it, as 1.4.0
// did, whatever their text: a heading, a "To:" line, a court's filing date.
// 1.4.0's block, with those lines, stays as 1.4.0 listed it. The block listed
// beside it at the higher score has the address alone: from the topmost
// street, unit, box or route line, or the line its state came from, down to
// the ZIP. A street line cut off would leave a row that looks whole, and the
// street printed beside its box.
// One 1.4.0 listed on some launches only is listed beside whole, as it was there.

@Suite("An address listed beside 1.4.0's has its own lines, not the lines above them", .tags(.search))
struct AddressBesideOwnLinesTests {
    typealias Match = PIIDetector.PIIMatch

    /// The lines one under the other, close enough to join.
    static func given(_ lines: [String]) -> [OCREngine.TextLine] {
        lines.enumerated().map { i, text in
            OCREngine.TextLine(text: text, normalizedRect: CGRect(x: 0.1, y: 0.8 - 0.025 * Double(i), width: 0.6, height: 0.02), confidence: 1)
        }
    }

    static func assembly(_ lines: [String]) async -> DocumentSearcher.AddressAssembly {
        let given = given(lines), page = lines.joined(separator: "\n") as NSString
        return await DocumentSearcher().assembledAddressMatches(lines: given, lineRanges: [], haystack: page) { range in
            given[page.substring(to: range.location).components(separatedBy: "\n").count - 1].normalizedRect
        }
    }

    /// Each match's text and its score in hundredths.
    static func rows(_ matches: [Match]) -> [String] {
        matches.map { "\($0.text) \(Int(($0.confidence * 100).rounded()))" }
    }

    @Test("1.4.0's block stays as 1.4.0 listed it, and the one beside it starts at the address", arguments: [
        (["Filed: 12/17/2023", "12 Main St, Tacoma, WA 98402"],
         ["Filed: 12/17/2023, 12 Main St, Tacoma, WA 98402 60"], ["12 Main St, Tacoma, WA 98402 80"]),
        (["To: Dana Reyes", "12 Main St", "Suite 5, Tacoma, WA 98402"],
         ["To: Dana Reyes, 12 Main St, Suite 5, Tacoma, WA 98402 60"], ["12 Main St, Suite 5, Tacoma, WA 98402 80"]),
        (["Write to us at", "P.O. Box 4827", "Suite 5, Tacoma, WA 98402"],
         ["Write to us at, P.O. Box 4827, Suite 5, Tacoma, WA 98402 45"], ["P.O. Box 4827, Suite 5, Tacoma, WA 98402 65"]),
        (["Questions about this notice", "Tacoma, Washington", "Suite 5, 98402"], // the state from the line above
         ["Questions about this notice, Tacoma, Washington, Suite 5, 98402 45"], ["Tacoma, Washington, Suite 5, 98402 65"]),
        (["12 Main St, Tacoma, WA 98402"], ["12 Main St, Tacoma, WA 98402 60"], ["12 Main St, Tacoma, WA 98402 80"]), // nothing above
        (["Filed: 12/17/2023", "12 Main St Tacoma WA 98402"], // one score: nothing beside
         ["Filed: 12/17/2023, 12 Main St Tacoma WA 98402 80"], []),
        (["123 5th Ave", "Kansas City, MO 64108"], [], ["123 5th Ave, Kansas City, MO 64108 65"]), // a numbered street
        (["To: Dana Reyes", "123 5TH AVE", "LA MESA CA 91942"], [], ["123 5TH AVE, LA MESA CA 91942 65"]),
        (["APT 4B", "123 5TH AVE", "LA MESA CA 91942"], [], ["APT 4B, 123 5TH AVE, LA MESA CA 91942 65"]), // a unit line
        (["Dana Reyes", "3rd Floor", "Kansas City, MO 64108"], [], ["3rd Floor, Kansas City, MO 64108 65"]),
        (["1505 O\u{2019}Brien St", "Kansas City, MO 64108"], [], ["1505 O\u{2019}Brien St, Kansas City, MO 64108 65"]),
        (["4 Broadway", "Kansas City, MO 64108"], [], ["4 Broadway, Kansas City, MO 64108 65"]), // no "St" or "Ave", known by name
        (["1200 W. Broadway", "Kansas City, MO 64108"], [], ["1200 W. Broadway, Kansas City, MO 64108 65"]),
        (["123 5th Ave", "Suite 5, Tacoma, WA 98402"], // 1.4.0's block and its score stay
         ["123 5th Ave, Suite 5, Tacoma, WA 98402 45"], ["123 5th Ave, Suite 5, Tacoma, WA 98402 65"]),
        // No line of an address: each stays out.
        (["Filed 12/17/2023", "Kansas City, MO 64108"], [], ["Kansas City, MO 64108 65"]),
        (["Account 48213 due on the 5th", "Kansas City, MO 64108"], [], ["Kansas City, MO 64108 65"]),
        (["Unit prices in dollars", "Kansas City, MO 64108"], [], ["Kansas City, MO 64108 65"]),
        (["Page 1 of 5", "Kansas City, MO 64108"], [], ["Kansas City, MO 64108 65"]),
        (["Dana Reyes", "Kansas City, MO 64108"], [], ["Kansas City, MO 64108 65"]),
        // The limits: a house number with a letter, and a street with no type. Each stays out though it is the street.
        (["123A Main St", "Kansas City, MO 64108"], [], ["Kansas City, MO 64108 65"]),
        (["4741 Central", "Kansas City, MO 64108"], [], ["Kansas City, MO 64108 65"]),
        (["Order 5521 notes", "Ship to CA warehouse, 12 Main St, Tacoma, WA 98402"], // 1.4.0 read CA and left it off
         [], ["Ship to CA warehouse, 12 Main St, Tacoma, WA 98402 80"]),
    ] as [([String], [String], [String])])
    func ownLines(lines: [String], listed: [String], beside: [String]) async throws {
        let assembly = await Self.assembly(lines)
        #expect(Self.rows(assembly.matches) == listed)
        #expect(Self.rows(assembly.matchesBeside) == beside)
        // The box of the one beside reaches no higher than its first line.
        let given = Self.given(lines)
        for match in assembly.matchesBeside {
            let first = try #require(lines.firstIndex { match.text.hasPrefix($0) })
            let box = assembly.blocks[try #require(match.block)].box.rect
            #expect(abs(box.maxY - given[first].normalizedRect.maxY) < 1e-9, "\(match.text)")
        }
    }

    @Test("A block 1.4.0 listed on some launches only is listed beside whole, as it was on those")
    func listedOnSomeLaunches() async throws {
        // 1.4.0 read "West Virginia" or "Virginia" by launch, and only the first fits 25301.
        let lines = ["Questions about this notice", "Charleston, West Virginia 25301"], whole = lines.joined(separator: ", ")
        try #require(AddressSpatialAssembler().assemble(lines: Self.given(lines)).contains {
            $0.confidenceBefore == nil && $0.confidenceOnSomeLaunches != nil && $0.lineIndexes == [0, 1]
        })
        let assembly = await Self.assembly(lines)
        #expect(assembly.matches.isEmpty)
        #expect(assembly.matchesBeside.map { $0.text } == [whole])
        #expect(assembly.matchesOfSomeLaunches.map { $0.text } == [whole])
    }

    // MARK: - A whole Scan

    static let heading = "In Case of Errors or Questions"
    static let address = "12 Main St, Tacoma, WA 98402"

    /// Whether a row's box holds the middle of a character of the heading,
    /// line 0 of a `CourierPageScan` page.
    static func reachesTheHeading(_ row: SearchResult) -> Bool {
        row.hasBox && (0..<heading.utf16.count).contains { i in
            row.normalizedRect.contains(CGPoint(x: (40 + 6 * Double(i) + 3) / 612, y: (737.5 + 5.25) / 792))
        }
    }

    @Test("A scanned page: the address is covered at every setting; 1.4.0's row over the heading stays where it listed it, and no other reaches it")
    func scannedPage() async throws {
        let lines = [Self.heading, Self.address], page = CourierPageScan(read: lines)
        for setting in CourierPageScan.settings {
            let rows = try await page.rows(at: setting), names = rows.map(CourierPageScan.name)
            #expect(page.covers(Self.address, onLine: 1, of: lines, by: rows), "\(setting): \(names)")
            let over = rows.filter(Self.reachesTheHeading)
            #expect(!over.contains { $0.isAddedBeside }, "\(setting): \(names)")
            // 1.4.0 listed the block at 0.60: under Conservative's cutoff.
            #expect(over.isEmpty == (setting == .conservative), "\(setting): \(names)")
        }
    }

    @Test("A scanned page: no address is listed beside 1.4.0's on a line where 1.4.0 lists a row")
    func scannedLineListed() async throws {
        // As on a W-2: a label shares the address's line, so the one beside
        // holds letters that 1.4.0's row of the address alone does not. On a
        // scanned page a row's box is its line's.
        let lines = [Self.heading, "f. Employee's address and ZIP code: \(Self.address)"], page = CourierPageScan(read: lines)
        for setting in CourierPageScan.settings {
            let rows = try await page.rows(at: setting), names = rows.map(CourierPageScan.name)
            #expect(page.covers(Self.address, onLine: 1, of: lines, by: rows), "\(setting): \(names)")
            #expect(!rows.contains { $0.isAddedBeside && $0.piiCategory == .address }, "\(setting): \(names)")
        }
    }
}
