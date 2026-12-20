import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// The assembler reads an address's state and city better than version 1.4.0
// did. What 1.4.0 lists stays, at the score 1.4.0 gave it; an address it left
// off, or scores lower, is only ever listed beside that
// (`AddressAssembly.matchesBeside`). With the higher score in the list itself,
// an address could win its group from a date of birth on the same line and
// then fall to its own cutoff, and the date was listed alone.

@Suite("An address read better than 1.4.0 read it is listed beside what 1.4.0 lists", .tags(.search))
struct AddressBesideTests {
    typealias Match = PIIDetector.PIIMatch

    static let dateThenStreet = "DOB: 04/12/1980, 12345 Main St"
    static let seattle = "12 California Ave, Seattle, WA, 98101"
    static let kansasCity = "12 Main St, Kansas City, MO, 64108-2345"

    // MARK: - The two scores

    @Test("An address has the score 1.4.0 gave it and its own, the higher of the two", arguments: [
        ([dateThenStreet], [35, 55]), // no state: the words before the first comma were no city
        (["Chart 48213, 12345 Main St"], [35, 55]),
        (["DOB: 04/12/1980, 12345 Main St, Foo, D.C. 20001"], [35, 60]), // "D.C." was no state
        (["12 Main St, Tacoma, WA 98402"], [60, 80]),
        (["12 Main St", "Suite 5, Tacoma, WA 98402"], [60, 80]),
        (["12345 Main St"], [55, 55]),
        (["Tacoma, 12345 Main St"], [55, 55]), // a city the list holds
        (["8710 Washington Rd Springfield CA 98741"], [80, 80]), // only the wider reading lists it
        (["Kansas City, MO 64108"], [nil, 65]), // read as Kansas
        (["Charleston, West Virginia 25301"], [nil, 65]), // read as Virginia on some launches
        (["Little Rock, Arkansas 72201"], [nil, 65]),
        (["Tacoma, WA 98402"], [65, 65]),
    ] as [([String], [Int?])])
    func bothScores(lines: [String], expected: [Int?]) {
        #expect(AddressWiderReadingTests.scores(lines) == expected)
    }

    static func assembly(_ lines: [String]) async -> DocumentSearcher.AddressAssembly {
        let given = lines.enumerated().map { i, text in
            OCREngine.TextLine(text: text, normalizedRect: CGRect(x: 0.1, y: 0.8 - 0.1 * Double(i), width: 0.6, height: 0.02), confidence: 1)
        }
        let page = lines.joined(separator: "\n") as NSString
        return await DocumentSearcher().assembledAddressMatches(lines: given, lineRanges: [], haystack: page) { range in
            given[page.substring(to: range.location).components(separatedBy: "\n").count - 1].normalizedRect
        }
    }

    @Test("The list is given the old score alone, and the rows beside it the higher or the only one", arguments: [
        (["12 Main St, Tacoma, WA 98402"], [60], [80]),
        (["12345 Main St"], [55], []), // one score: nothing to add
        (["Kansas City, MO 64108"], [], [65]), // not on 1.4.0's list: never in the first step
    ] as [([String], [Int], [Int])])
    func whichScoreGoesWhere(lines: [String], listed: [Int], beside: [Int]) async {
        let assembly = await Self.assembly(lines)
        func hundredths(_ matches: [Match]) -> [Int] { matches.map { Int(($0.confidence * 100).rounded()) } }
        #expect(hundredths(assembly.matches) == listed)
        #expect(hundredths(assembly.matchesBeside) == beside)
    }

    // MARK: - An address 1.4.0 listed on some launches

    /// 1.4.0 took the first state it met in a list with no fixed order, so it
    /// listed an address naming two states on some launches only. Where its
    /// overlap step then widened another match over that address, the row
    /// covered more than its own words: that match is asked about as well.
    @Test("What an address listed on some launches widened is a candidate, the address itself is not")
    func widenedOnSomeLaunches() async {
        let page = "Phone 555-201-0147 Little Rock, Arkansas 72201"
        let phone = Match(text: "555-201-0147", range: NSRange(location: 6, length: 12), kind: .phone, confidence: 0.9)
        func address(_ location: Int) -> Match {
            let range = NSRange(location: location, length: (page as NSString).length - location)
            return Match(text: (page as NSString).substring(with: range), range: range, kind: .address, confidence: 0.5)
        }
        func ranges(_ some: [Match]) async -> [NSRange] {
            var assembly = DocumentSearcher.AddressAssembly()
            assembly.matchesOfSomeLaunches = some
            return await DocumentSearcher().candidates([phone], assembly).map(\.range)
        }
        #expect(await ranges([]) == [phone.range])
        #expect(await ranges([address(10)]) == [phone.range, NSRange(location: 6, length: (page as NSString).length - 6)])
        #expect(await ranges([address(19)]) == [phone.range], "they share no character")
    }

    /// Two lines an address of two states runs over, and what stands before it
    /// on the first. On half of 1.4.0's launches the phone's row reached over
    /// both.
    @Test("What some launches of 1.4.0 covered is covered on each")
    func coveredOnEveryLaunch() async throws {
        let lines = ["Texas 12 Main St", "8710 Washington Rd April", "12 1980 12 Main St Address: 555-201-0147 Little Rock, Arkansas 72201"]
        for setting in CourierPageScan.settings {
            let page = CourierPageScan(read: lines, indents: [0, 12]), rows = try await page.rows(at: setting)
            #expect(page.covers(lines[1], onLine: 1, of: lines, by: rows), "\(setting): \(rows.map(CourierPageScan.name))")
            #expect(page.covers(lines[2], onLine: 2, of: lines, by: rows), "\(setting): \(rows.map(CourierPageScan.name))")
        }
    }

    // MARK: - Whole pages

    static func read(_ lines: [String], typed: Bool) -> CourierPageScan {
        typed ? CourierPageScan(typed: lines) : CourierPageScan(read: lines)
    }

    /// Lines of which 1.4.0 lists no address, at any setting or at the higher
    /// cutoffs, typed and recognised; and one it lists at every setting,
    /// "12 Main St, Tacoma, WA 98402", which is still listed once.
    @Test("An address 1.4.0 left off is listed beside, once, at every setting", arguments: [
        ["500 Oak Street, Kansas City, MO 64108"],
        ["12 Main St, Charleston, West Virginia 25301"],
        ["12 Main St, Tacoma, WA 98402"],
        ["12 Main St", "Suite 5, Tacoma, WA 98402"],
        ["1391 Washington Pl, Columbus, OH, 43215"],
    ], [true, false])
    func listedOnce(lines: [String], typed: Bool) async throws {
        for setting in CourierPageScan.settings {
            let page = Self.read(lines, typed: typed), rows = try await page.rows(at: setting)
            let names = rows.map(CourierPageScan.name), open = try await page.open(rows, at: setting).names
            #expect(open == [], "\(setting): \(names)")
            #expect(Set(names).count == names.count, "\(setting): \(names)")
            #expect(rows.contains { $0.piiCategory == .address }, "\(setting): \(names)")
        }
    }

    @Test("A date of birth keeps its row beside an address with a higher score", arguments: CourierPageScan.settings, [true, false])
    func dateKeepsItsRow(setting: SettingsPreset, typed: Bool) async throws {
        for line in [Self.dateThenStreet, Self.dateThenStreet + ", Foo, D.C. 20001"] {
            let page = Self.read([line], typed: typed), rows = try await page.rows(at: setting)
            let names = rows.map(CourierPageScan.name), open = try await page.open(rows, at: setting).names
            #expect(open == [], "\(names)")
            #expect(page.covers("04/12/1980", onLine: 0, of: [line], by: rows.filter { !$0.isAddedBeside }), "\(names)")
            if !typed { #expect(page.covers(line, onLine: 0, of: [line], by: rows), "\(names)") }
        }
    }

    // MARK: - A Name that is only the state's code

    // A state's code beside the ZIP can also be read as a Name ("WA", "MO").
    // It meets the address in the overlap step, where a near-tie goes to the
    // Name, and 1.4.0 lists a Name reading "WA" over the whole address. That
    // row stays, and the address is listed as a second one.

    static func name(_ text: String, over range: NSRange) -> Match {
        Match(text: text, range: range, kind: .name, confidence: 0.80)
    }

    /// What is listed beside the Name `code` whose row reaches over `line`.
    static func beside(_ code: String, over line: String, name: Match? = nil) async -> [String] {
        let assembly = await assembly([line])
        let listed = [name ?? self.name(code, over: NSRange(location: 0, length: (line as NSString).length))]
        return await DocumentSearcher().matchesLeftOut(
            of: listed, among: assembly.matches + assembly.matchesBeside, assembly: assembly, pageText: line).map(\.text)
    }

    @Test("Beside a Name reading its state's code, the address is listed as well",
          arguments: [(seattle, "WA"), (kansasCity, "MO"), ("12 Main St, Washington, D.C. 20001", "D.C.")])
    func addressBesideItsCode(line: String, code: String) async {
        #expect(await Self.beside(code, over: line) == [line])
    }

    @Test("Beside any other Name over it, or a code that does not reach over it, nothing is added", arguments: [
        ("California", nil), ("CA", nil), ("wa", nil), ("Ave", nil),
    ] as [(String, Int?)])
    func noOtherName(text: String, _: Int?) async {
        #expect(await Self.beside(text, over: Self.seattle) == [])
        let kind = Match(text: "WA", range: NSRange(location: 0, length: (Self.seattle as NSString).length), kind: .ssn, confidence: 0.8)
        #expect(await Self.beside("WA", over: Self.seattle, name: kind) == [], "not a Name")
    }

    @Test("Of two addresses under one Name, the one with that code is listed as well")
    func twoAddressesUnderOneName() async {
        let page = "Seattle, WA, 98101 Kansas City, MO, 64108"
        let addresses = ["Seattle, WA, 98101 Kansas", "Kansas City, MO, 64108"].map {
            Match(text: $0, range: (page as NSString).range(of: $0), kind: .address, confidence: 0.65)
        }
        for (code, expected) in [("WA", "Seattle, WA, 98101 Kansas"), ("MO", "Kansas City, MO, 64108")] {
            let listed = [Self.name(code, over: NSRange(location: 0, length: (page as NSString).length))]
            let rows = await DocumentSearcher().matchesLeftOut(of: listed, among: addresses, assembly: .init(), pageText: page)
            #expect(rows.map(\.text) == [expected])
        }
    }

    /// Where the system's name model is not installed, 1.4.0 lists no row of
    /// these pages at any setting, so the address listed beside is the only row.
    @Test("A scanned page lists each address whole at every setting, and 1.4.0's rows stay", arguments: [seattle, kansasCity])
    func scannedPage(line: String) async throws {
        for setting in CourierPageScan.settings {
            let rows = try await CourierPageScan(read: [line]).rows(at: setting), names = rows.map(CourierPageScan.name)
            #expect(names.contains("read Address: \(line)"), "\(setting): \(names)")
            if !PIIDetector.isNameNERAvailable() {
                #expect(names == ["read Address: \(line)"] && rows.allSatisfy(\.isAddedBeside), "\(setting): \(names)")
            } else {
                #expect(rows.contains { !$0.isAddedBeside }, "\(setting): \(names)")
            }
        }
    }

    /// Where the system's name model is not installed, the page read only by
    /// recognition is listed otherwise. At Aggressive and Balanced, 1.4.0's own
    /// Name row is listed, and resolving the overlap widens it over both lines,
    /// so the address beside it is held by that row's characters and not
    /// listed again. At Conservative the Name is under the cutoff, 1.4.0 lists
    /// nothing, and the address is listed beside: the second line stays open,
    /// as in 1.4.0.
    @Test("A Name that carries the next line's keeps both lines covered, and the address is listed as well", arguments: [true, false])
    func theNextLineStaysCovered(typed: Bool) async throws {
        let lines = ["Seattle, WA, 98101 Patient, Tacoma", "Virginia Miller"], page = Self.read(lines, typed: typed)
        for setting in CourierPageScan.settings {
            let rows = try await page.rows(at: setting), names = rows.map(CourierPageScan.name)
            let open = try await page.open(rows, at: setting).names
            #expect(open == [], "\(setting): \(names)")
            if !PIIDetector.isNameNERAvailable() && !typed {
                let conservative = setting == .conservative
                #expect(names == [conservative ? "read Address: \(lines[0])" : "read Name: Tacoma / Virginia Miller"], "\(setting): \(names)")
                #expect(page.covers(lines[0], onLine: 0, of: lines, by: rows), "\(setting): \(names)")
                #expect(page.covers(lines[1], onLine: 1, of: lines, by: rows) == !conservative, "\(setting): \(names)")
                continue
            }
            #expect(rows.contains { $0.piiCategory == .address }, "\(setting): \(names)")
            if !typed { for (index, line) in lines.enumerated() { #expect(page.covers(line, onLine: index, of: lines, by: rows), "\(setting): \(names)") } }
        }
    }
}
