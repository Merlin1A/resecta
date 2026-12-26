import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// Of several matches that share characters Scan lists one, in a box around
// them all. The row carries the words of the others, so that the checks after
// the export can look for each by itself.

@Suite("A listed match carries the words of the matches it took in")
struct ScanTakenInTests {

    typealias Match = PIIDetector.PIIMatch

    private static let page = CourierPageScan(typed: ["61 Munjoy St, Apt 2  Home 207-555-0161", "Portland, ME 04101-3317"])

    private static func said(_ rows: [SearchResult]) -> String {
        "\(rows.map { "\($0.isAddedBeside ? "beside: " : "")\(CourierPageScan.name($0)) carries \($0.takenIn.map(\.text))" })"
    }

    /// A row that runs over the number in the page's text carries it. An
    /// address put together from two lines, as the scanned page lists one, has
    /// no place of its own there: the overlap step gave it nothing, so the
    /// number stands on another listed row, its own or one that carries it.
    @Test("A phone number that an address runs over comes with a listed row, on a typed and on a scanned page", arguments: [false, true])
    func theAddressCarriesTheNumber(scanned: Bool) async throws {
        let page = scanned ? CourierPageScan(read: Self.page.typed) : Self.page, number = "207-555-0161"
        let rows = try await page.rows(at: .balanced), listed = rows.filter { !$0.isAddedBeside }
        let holding = listed.filter { $0.matchedText.contains(number) && $0.matchedText != number }
        try #require(!holding.isEmpty, "\(Self.said(rows))")
        func carries(_ row: SearchResult) -> Bool { row.takenIn.contains(TakenInMatch(text: number, category: .phone)) }
        #expect(listed.contains { $0.matchedText == number || carries($0) }, "\(Self.said(rows))")
        if !scanned { #expect(holding.allSatisfy(carries), "\(Self.said(rows))") }
    }

    /// The address pattern starts on up to five digits, so here it starts on
    /// the year: neither match holds the other, and of the date the row's own
    /// words have the year alone.
    @Test("A date that an address overlaps only in part comes with the address's row, on a typed and on a scanned page", arguments: [false, true])
    func theAddressCarriesADateItOverlapsInPart(scanned: Bool) async throws {
        let lines = ["DOB 03/14/1980", "Elm Street, Dallas, TX 75201"], date = "03/14/1980"
        let rows = try await (scanned ? CourierPageScan(read: lines) : CourierPageScan(typed: lines)).rows(at: .balanced)
        try #require(!rows.contains { $0.matchedText == date }, "it has a row of its own: \(Self.said(rows))")
        let row = try #require(rows.first { !$0.isAddedBeside && $0.matchedText.hasPrefix("1980") }, "\(Self.said(rows))")
        #expect(row.takenIn.contains(TakenInMatch(text: date, category: .dateOfBirth)), "\(Self.said(rows))")
    }

    /// The address stands on one line, so the row listed beside the rest has
    /// its place in the text, and the number lies inside it.
    @Test("A row listed beside the rest does not carry a number that has a row of its own")
    func aRowBesideLeavesAListedNumber() async throws {
        let line = "500 Oak Street, Kansas City, MO 64108 Phone 555-201-0147", number = "555-201-0147"
        let rows = try await CourierPageScan(read: [line]).rows(at: .balanced)
        try #require(rows.contains { !$0.isAddedBeside && $0.matchedText == number }, "\(Self.said(rows))")
        let wide = try #require(rows.first { $0.isAddedBeside && $0.matchedText.contains(number) }, "\(Self.said(rows))")
        #expect(!wide.takenIn.contains { $0.text.contains(number) }, "\(Self.said(rows))")
    }

    /// At Conservative the number's reading as a Social Security number wins
    /// its group and is then dropped by its own cutoff. The address is put
    /// together from its lines and has no place of its own in the text, yet
    /// its lines count as held, so the reading as an account gets no row.
    @Test("A number that no row names comes with the address over its line; one with a row of its own does not", arguments: [
        (["Tacoma, WA 98402, Acct 123456789"], false), (["12 Main St", "Tacoma, WA 98402, Acct 123456789"], true),
    ])
    func anAddressWithNoPlaceCarriesTheNumber(lines: [String], scanned: Bool) async throws {
        let page = scanned ? CourierPageScan(read: lines) : CourierPageScan(typed: lines), number = "123456789"
        func carries(_ row: SearchResult) -> Bool { row.takenIn.contains(TakenInMatch(text: number, category: .account)) }
        let alone = try await page.rows(at: .conservative)
        try #require(!alone.contains { $0.matchedText == number }, "it has a row of its own: \(Self.said(alone))")
        try #require(alone.contains { !$0.isAddedBeside && $0.matchedText.contains(number) }, "\(Self.said(alone))")
        #expect(alone.contains { !$0.isAddedBeside && carries($0) }, "\(Self.said(alone))")

        let both = try await page.rows(at: .balanced)
        try #require(both.contains { $0.matchedText == number }, "\(Self.said(both))")
        #expect(!both.contains { $0.takenIn.contains { $0.text == number } }, "\(Self.said(both))")
    }

    /// A second copy of the number can be printed another way ("V5527 7304
    /// 4172 06"): the whole value does not match it, its first part does.
    @Test("A row widened to the end of the printed value carries the part its pattern reads too", arguments: [
        ("Driver's License: V5527-7304-4172-06", "V5527-7304-4172-06", "V5527"),
        ("DL: 8205059A", "8205059A", "8205059"),
        ("Passport No: P1234567A", "P1234567A", "P1234567"),
        ("Email: o'brien@example.com", "o'brien@example.com", "brien@example.com"),
    ])
    func aWidenedValueCarriesItsShortText(line: String, whole: String, short: String) async throws {
        let rows = try await CourierPageScan(typed: [line]).rows(at: .balanced), names = rows.map(CourierPageScan.name)
        let row = try #require(rows.first { $0.matchedText == whole }, "\(names)")
        #expect(row.takenIn.map(\.text) == [short], "\(names) carries \(row.takenIn)")
    }

    @Test("A value its pattern reads whole carries nothing more")
    func aValueReadWholeCarriesNothing() async throws {
        let rows = try await CourierPageScan(typed: ["Email: jane@example.com"]).rows(at: .balanced)
        let row = try #require(rows.first { $0.matchedText == "jane@example.com" }, "\(rows.map(CourierPageScan.name))")
        #expect(row.takenIn.isEmpty, "\(row.takenIn)")
    }

    // MARK: - Which matches

    /// The characters of a typed line are those of its words: the space
    /// inside "(608) 555-0192" is in none of them.
    @Test("An address with no place in the text takes in what lies on its lines and no listed row holds")
    func whatLiesOnItsLines() async throws {
        let lines = ["12 Main St", "Tacoma, WA 98402, (608) 555-0192", "Office (312) 555-0143"]
        let pageText = lines.joined(separator: "\n"), text = pageText as NSString
        let given = lines.enumerated().map { index, line in
            OCREngine.TextLine(text: line, normalizedRect: CGRect(x: 0.1, y: 0.8 - 0.05 * Double(index), width: 0.6, height: 0.02), confidence: 1)
        }
        let words = lines.map { line in
            let start = text.range(of: line).location
            return line.split(separator: " ").map { word in
                let place = (line as NSString).range(of: String(word))
                return NSRange(location: start + place.location, length: place.length)
            }
        }
        let searcher = DocumentSearcher()
        let assembly = await searcher.assembledAddressMatches(lines: given, lineRanges: words, haystack: pageText as NSString) { _ in nil }
        let address = try #require(assembly.matches.first)
        try #require(address.range.length == 0 && address.text == "12 Main St, Tacoma, WA 98402, (608) 555-0192", "\(address.text)")
        let numbers = ["(608) 555-0192", "(312) 555-0143"].map { Match(text: $0, range: text.range(of: $0), kind: .phone, confidence: 0.99) }
        func taken(_ unlisted: [Match], isAdded: Bool = false) async -> [String] {
            await searcher.matchesTakenIn(by: address, isAdded: isAdded, of: numbers, unlisted: unlisted, assembly: assembly,
                                          pageText: pageText).map(\.text)
        }
        #expect(await taken(numbers) == ["(608) 555-0192"], "the other is on a line below")
        #expect(await taken([numbers[1]]).isEmpty, "the number has a row of its own")
        #expect(await taken(numbers, isAdded: true).isEmpty, "beside, such a number has a row of its own")
    }

    /// A typed page's lines are read word by word, without the signs between
    /// the words, so the address of this one says "555 201 0147". A check that
    /// looked for that would pass over the number as the page prints it.
    @Test("A number that an address with no place takes in is written as the page prints it, not as the address writes it")
    func asThePagePrintsIt() async throws {
        let printed = "555-201-0147"
        let document = try #require(CourierPageScan(typed: ["Tacoma, WA 98402, Phone \(printed)"]).document())
        defer { withExtendedLifetime(document) {} }
        let page = try #require(document.page(at: 0)), pageText = page.string ?? ""
        let searcher = DocumentSearcher(), lines = try #require(searcher.addressLinesWithRanges(on: page))
        let assembly = await searcher.assembledAddressMatches(
            lines: lines.lines, lineRanges: lines.ranges, haystack: pageText as NSString) { _ in nil }
        let address = try #require(assembly.matches.first { $0.text.contains("555 201 0147") }, "\(assembly.matches.map(\.text))")
        try #require(address.range.length == 0)
        let number = Match(text: printed, range: (pageText as NSString).range(of: printed), kind: .phone, confidence: 0.99)
        let taken = await searcher.matchesTakenIn(by: address, isAdded: false, of: [number], unlisted: [number], assembly: assembly,
                                                  pageText: pageText)
        #expect(DocumentSearcher.takenIn(taken, tails: []).map(\.text) == [printed])
    }

    private static let text = "61 Munjoy St, Portland, ME 04101 jane@example.com"

    private static func match(_ words: String, _ kind: RedactionRegion.PIIKind, _ confidence: Double = 0.99) -> Match {
        Match(text: words, range: (text as NSString).range(of: words), kind: kind, confidence: confidence)
    }

    private static func taken(_ matches: [Match], by row: Match, in pageText: String = text) async throws -> [String] {
        let searcher = DocumentSearcher()
        let balanced = try #require(PresetThresholdBundle.loadFromEngineBundle().presets[.balanced])
        await searcher.setThresholdVector(balanced)
        return await searcher.matchesTakenIn(by: row, among: matches, pageText: pageText).map(\.text)
    }

    @Test("Taken in is what lies inside the row, clears its own cutoff and has other words than the row's")
    func whatIsTakenIn() async throws {
        let row = Self.match(Self.text, .address), short = Self.match("61 Munjoy St, Portland, ME 04101", .address)
        #expect(try await Self.taken([row, Self.match("jane@example.com", .email)], by: row) == ["jane@example.com"])
        #expect(try await Self.taken([Self.match("jane@example.com", .email, 0.01)], by: row).isEmpty, "under its cutoff")
        #expect(try await Self.taken([Self.match("jane@example.com", .email)], by: short).isEmpty, "outside the row")
        #expect(try await Self.taken([Self.match("ME", .email)], by: row).isEmpty, "too short to be searched for")
    }

    /// The address starts on the last four digits of what stands before it.
    /// The overlap step keeps the one that scores higher and widens its range
    /// over both; its words stay its own.
    @Test("Of two matches that overlap only in part, the one kept takes in the other, whichever of the two it is", arguments: [
        ("DOB 03/14/1980\nElm Street, Dallas, TX 75201", "03/14/1980", RedactionRegion.PIIKind.dateOfBirth, 0.35),
        ("Call 207-555-0161 Elm Street, Dallas, TX 75201", "207-555-0161", RedactionRegion.PIIKind.phone, 0.80),
    ])
    func whatOverlapsInPart(text: String, words: String, kind: RedactionRegion.PIIKind, confidence: Double) async throws {
        let place = (text as NSString).range(of: words), start = NSMaxRange(place) - 4
        let from = NSRange(location: start, length: (text as NSString).length - start)
        let before = Match(text: words, range: place, kind: kind, confidence: confidence)
        let address = Match(text: (text as NSString).substring(with: from), range: from, kind: .address, confidence: 0.70)
        let kept = DetectionOrchestrator.resolveOverlaps([before, address]).surviving
        let row = try #require(kept.first), other = row.kind == .address ? before : address
        try #require(kept.count == 1 && row.range == NSUnionRange(place, from) && !row.text.contains(other.text), "\(kept)")
        try #require((row.kind == .address) == (confidence < 0.70), "\(kept)")
        #expect(try await Self.taken([before, address], by: row, in: text) == [other.text])
    }

    @Test("A name of one word that the row holds, a town or a street, is not taken in")
    func aTownReadAsAName() async throws {
        let row = Self.match(Self.text, .address)
        #expect(try await Self.taken([Self.match("Portland", .name)], by: row).isEmpty)
    }

    @Test("A match goes with the part of the row that holds it whole, else with the row's own box")
    func partsOfARow() {
        let number = Match(text: "207-555-0161", range: NSRange(location: 27, length: 12), kind: .phone, confidence: 0.9)
        let across = Match(text: "2  Home 207", range: NSRange(location: 19, length: 11), kind: .account, confidence: 0.9)
        let tail = NSRange(location: 22, length: 20)
        #expect(DocumentSearcher.takenIn([number, across, number], tails: [tail]).map(\.text) == ["2  Home 207"])
        #expect(DocumentSearcher.takenIn([number, across, number], tails: [tail], tail: tail).map(\.text) == ["207-555-0161"])
    }
}
