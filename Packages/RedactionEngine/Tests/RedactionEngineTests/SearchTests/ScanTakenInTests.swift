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

    // MARK: - Which matches

    private static let text = "61 Munjoy St, Portland, ME 04101 jane@example.com"

    private static func match(_ words: String, _ kind: RedactionRegion.PIIKind, _ confidence: Double = 0.99) -> Match {
        Match(text: words, range: (text as NSString).range(of: words), kind: kind, confidence: confidence)
    }

    private static func taken(_ matches: [Match], by row: Match) async throws -> [String] {
        let searcher = DocumentSearcher()
        await searcher.setThresholdVector(try #require(PresetThresholdBundle.loadFromEngineBundle().presets[.balanced]))
        return await searcher.matchesTakenIn(by: row, among: matches, pageText: text).map(\.text)
    }

    @Test("Taken in is what lies inside the row, clears its own cutoff and has other words than the row's")
    func whatIsTakenIn() async throws {
        let row = Self.match(Self.text, .address), short = Self.match("61 Munjoy St, Portland, ME 04101", .address)
        #expect(try await Self.taken([row, Self.match("jane@example.com", .email)], by: row) == ["jane@example.com"])
        #expect(try await Self.taken([Self.match("jane@example.com", .email, 0.01)], by: row).isEmpty, "under its cutoff")
        #expect(try await Self.taken([Self.match("jane@example.com", .email)], by: short).isEmpty, "outside the row")
        #expect(try await Self.taken([Self.match("ME", .email)], by: row).isEmpty, "too short to be searched for")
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
