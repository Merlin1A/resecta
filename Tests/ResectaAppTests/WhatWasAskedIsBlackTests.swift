import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// What a person asked to redact is black in the file. Each case makes a page,
// so where a value is printed is known from the drawing alone; asks for the
// value as a person does, by typed Search or by Scan; applies what was listed;
// redacts; and looks at the value's place in the file. No case reads a
// result's place, a box or a page map: only the maker says where a value is.
// So a case fails when a value was not listed, was listed short, or was
// listed whole and painted short.

@Suite("What was asked for is black in the file", .serialized, .tags(.coordination, .critical))
@MainActor
struct WhatWasAskedIsBlackTests {

    private typealias Controls = ExportControls

    /// How the value is asked for, and which rows of the list are applied.
    nonisolated enum Act: Sendable {
        /// Typed Search, then every row.
        case search(String)
        /// Typed Search, then the first row alone, ticked as a tap ticks it.
        case searchFirstRow(String)
        /// Scan for these kinds with these terms on the Always Flag list, then
        /// every row.
        case scan(Set<PIICategory>, alwaysFlag: [String] = [])
    }

    nonisolated struct Case: CustomTestStringConvertible, Sendable {
        let name: String
        var print = ScannedPage.Print.typed
        let lines: [String]
        let act: Act
        /// The value the person means, as printed.
        let asked: String
        /// How many places it is printed in, a broken value once for each line.
        var places = 1
        /// The fault that leaves part of the value printed today, if one does.
        /// The case then has to fail, so the change that mends it takes this out.
        var open: String?
        /// Whether that fault shows on a scan with hidden text too, where the
        /// print is read by recognition as well.
        var openOnScans = true

        var testDescription: String { "\(name), \(print.rawValue)" }

        func stored(as print: ScannedPage.Print) -> Case {
            var copy = self
            copy.print = print
            if !openOnScans { copy.open = nil }
            return copy
        }
    }

    /// A word on every page that nobody asks for. A page painted whole fails on it.
    nonisolated static let kept = "closed"
    nonisolated static let last = "The file is closed after one year"

    /// Values that recognition reads from the print.
    nonisolated static let pictures = [
        Case(name: "A unit number", print: .picture, lines: ["Deliver to Suite 100 by noon", last],
             act: .search("100"), asked: "100"),
        Case(name: "A phone of digits that look like letters", print: .picture,
             lines: ["Call 515-555-0181 before noon", last], act: .scan([.phone]), asked: "515-555-0181"),
    ]

    /// Values that stand in the page's text, on a typed page and under a scan.
    nonisolated static let texts = [
        Case(name: "A name over two lines, one row ticked",
             lines: ["This statement was signed by Marisol", "Vance on Tuesday", last],
             act: .searchFirstRow("Marisol Vance"), asked: "Marisol Vance", places: 2),
        Case(name: "An address in capitals, its city starting like a state",
             lines: ["4120 ALBANY ST", "LA MESA CA 91942", last],
             act: .scan([.address]), asked: "4120 ALBANY ST LA MESA CA 91942", places: 2),
        Case(name: "A term with a vowel sign after it",
             lines: ["\u{0930}\u{093E}\u{092E}\u{093E}\u{0932}\u{093E}", last],
             act: .search("\u{0930}\u{093E}\u{092E}"), asked: "\u{0930}\u{093E}\u{092E}\u{093E}"),
        Case(name: "A flagged term over two lines", lines: ["Seen again at Blue", "Heron on Tuesday", last],
             act: .scan([.email], alwaysFlag: ["Blue Heron"]), asked: "Blue Heron", places: 2,
             open: "KI-68, a term over two lines"),
        Case(name: "A flagged term printed with a curly apostrophe", lines: ["Seen again at Kid\u{2019}s Place", last],
             act: .scan([.email], alwaysFlag: ["Kid's Place"]), asked: "Kid\u{2019}s Place",
             // Recognition returns the printed apostrophe as a straight one.
             open: "KI-68, the other apostrophe", openOnScans: false),
        Case(name: "A licence number that ends in a letter", lines: ["DL: 8205059A", last],
             act: .scan([.driversLicense]), asked: "8205059A",
             open: "Scan lists a licence number without its last letter"),
    ]

    nonisolated static let cases = pictures + texts + texts.map { $0.stored(as: .pictureWithHiddenText) }

    @Test("Every place the value is printed is painted, and a word nobody asked for is not", .timeLimit(.minutes(3)),
          arguments: cases)
    func askedIsBlack(_ row: Case) async throws {
        let page = ScannedPage(print: row.print, lines: row.lines)
        let areas = try page.areas(of: row.asked)
        try #require(areas.count == row.places, "the places \(row.asked) is printed in: \(areas)")
        let printed = try page.picture()
        for area in areas {
            let ink = printed.black(in: area)
            try #require(ink > 0.02 && ink < 0.8, "before the run the place at \(area) shows print, not paint: \(ink)")
        }

        let file = try await Self.file(of: page, after: row.act)
        let beside = file.black(in: try page.pixels(of: Self.kept))
        #expect(beside > 0.02 && beside < 0.8, "\(Self.kept) is still print: \(beside)")
        let left = areas.map { 1 - file.black(in: $0) }
        guard let open = row.open else {
            #expect(left.allSatisfy { $0 == 0 }, "\(row.asked): the share of each place left unpainted is \(left)")
            return
        }
        withKnownIssue("\(open)") {
            #expect(left.allSatisfy { $0 == 0 }, "\(row.asked): the share of each place left unpainted is \(left)")
        }
    }

    /// The file a run makes after `act`. A page on which nothing was listed is
    /// exported as it is: the value was asked for all the same.
    private static func file(of page: ScannedPage, after act: Act) async throws -> GrayPage {
        let coord = try page.loaded(coverOtherWords: false)
        coord.settingsState.autoVerify = false
        let session = SearchState()
        switch act {
        case .search(let term), .searchFirstRow(let term):
            session.searchModeType = .text
            session.queryText = term
            try await Controls.run(session, on: coord)
        case .scan(let kinds, let terms):
            session.searchModeType = .piiScan
            session.enabledPIICategories = kinds
            try await Controls.run(session, on: coord, alwaysFlag: terms)
        }
        if case .searchFirstRow = act, let first = session.results.first {
            session.setSelection { _ in false }
            session.toggleSelection(for: first.id)
        } else {
            session.setSelection { _ in true }
        }
        guard session.results.contains(where: \.isSelected) else { return try page.picture() }
        try await Controls.apply(session, on: coord) { $0.isSelected }
        coord.redactionState.activeSearch = nil
        try await Controls.redact(coord)
        return try GrayPage(output: try #require(coord.redactionState.outputURL, "the run made a file"))
    }
}
