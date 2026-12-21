import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// A value printed after its label, on a typed page that Scan reads whole, as
// the app runs it, at its three settings. What is asked is the box: whether
// every letter and digit of the value lies under one. The other lines of the
// page hold nothing Scan lists, so a row or a box here comes from the value's
// own line.

@Suite("Scan and a value after its label", .tags(.search))
struct ScanLabelledValueTests {

    /// Lines set between plain ones, one of them holding a value.
    struct Labelled: Sendable, CustomTestStringConvertible {
        let lines: [String]
        /// The value, whole, as it is printed.
        let value: String
        /// What kind of value it is.
        let kind: PIICategory
        /// The settings that should list it.
        var settings = CourierPageScan.settings

        init(_ lines: String..., value: String, _ kind: PIICategory, at settings: [SettingsPreset] = CourierPageScan.settings) {
            self.lines = lines
            self.value = value
            self.kind = kind
            self.settings = settings
        }

        var testDescription: String { lines.joined(separator: " / ") }
        var page: CourierPageScan { ScanLabelledValueTests.page(lines) }
        /// The value's line on the page.
        var line: Int? { page.typed.firstIndex { $0.contains(value) } }
    }

    static func page(_ lines: [String]) -> CourierPageScan {
        CourierPageScan(typed: [
            "The blue folder stays on the shelf beside the green door.",
            "Please leave the lamp on when the last person goes home at night.",
        ] + lines + [
            "The garden gate is painted every spring before the first warm week.",
            "Tea and bread are set out on the long table in the hall.",
        ])
    }

    /// The page's text holds each of `lines` as it was drawn, so that a miss
    /// is the rule's and not the page's.
    static func requireReadAsDrawn(_ page: CourierPageScan, _ lines: [String]) throws {
        let text = try #require(page.document()?.page(at: 0)?.string)
        for line in lines { try #require(text.contains(line), "the page's text reads \(text.debugDescription)") }
    }

    /// Scans the page at each of the value's settings and asks two things: is
    /// all of the value under a box, and does a row of its kind hold it whole.
    static func expectCoveredWhole(_ labelled: Labelled) async throws {
        let page = labelled.page, line = try #require(labelled.line)
        try requireReadAsDrawn(page, labelled.lines)
        var printed: [String] = [], unlisted: [String] = []
        for setting in labelled.settings {
            let rows = try await page.rows(at: setting), listed = rows.map(CourierPageScan.name)
            let left = try #require(page.leftOpen(labelled.value, onLine: line, of: page.typed, by: rows))
            if !left.isEmpty { printed.append("\(setting): \(left.debugDescription) printed beside the boxes of \(listed)") }
            if !rows.contains(where: { $0.piiCategory == labelled.kind && $0.matchedText.contains(labelled.value) }) {
                unlisted.append("\(setting): \(listed)")
            }
        }
        #expect(printed == [], "\(labelled.value) is not covered whole")
        #expect(unlisted == [], "no \(labelled.kind.rawValue) row holds \(labelled.value) whole")
    }

    // MARK: - A box that stops short

    /// Each value is listed today, but the row and its box end (or, for the
    /// address, start) inside it.
    static let stoppedShort = [
        Labelled("DL: 8205059A", value: "8205059A", .driversLicense),
        Labelled("Passport No: P1234567A", value: "P1234567A", .passport),
        Labelled("Driver's License: V5527-7304-4172-06", value: "V5527-7304-4172-06", .driversLicense),
        Labelled("DL: S1234 56789 01234", value: "S1234 56789 01234", .driversLicense),
        Labelled("DL: 0312345200141", value: "0312345200141", .driversLicense),
        Labelled("o'brien@example.com", value: "o'brien@example.com", .email),
    ]

    @Test("A listed value is covered from its first character to its last", arguments: stoppedShort)
    func coversToTheEnd(labelled: Labelled) async throws {
        try await Self.expectCoveredWhole(labelled)
    }

    // MARK: - In the exported file

    /// A Scan at the balanced setting, every row applied as the app places
    /// it, and a Secure export at 300 dpi filled black: the paint is planned
    /// from the page's own words with Cover Other Words on or off, and the
    /// checks then read the file as they do in the app.
    static func export(_ page: CourierPageScan, coverOtherWords: Bool) async throws
        -> (before: Data, after: Data, rows: [SearchResult], report: VerificationReport) {
        typealias Run = VerificationCorpusRunnerTests
        let data = try #require(page.data()), source = try #require(PDFDocument(data: data))
        defer { withExtendedLifetime(source) {} }
        let sourcePage = try #require(source.page(at: 0))
        let rows = try await page.rows(at: .balanced)
        let regions = rows.filter(\.hasBox).map { row in
            var region = RedactionRegion(placing: row)
            region.normalizedRect = RedactionRegion.grownToEditFloor(region.normalizedRect).clampedToNormalized()
            return region
        }
        let geometry = RunRecord.PageGeometry(cropBox: sourcePage.bounds(for: .cropBox), rotation: sourcePage.rotation)
        let confirmed = RunRecord.Page(
            pageIndex: 0, regions: regions.map(RunRecord.DrawnRegion.init(region:)), geometry: geometry,
            geometryAtStore: geometry, switchOn: coverOtherWords, read: try await RunRecordPageReadTests.read(data))
        let pages = [PDFPageData(
            page: sourcePage, pageIndex: 0, regions: regions, fillColor: .black, targetDPI: 300,
            pipelineMode: .secureRasterization, rotation: sourcePage.rotation,
            cropBoxBounds: geometry.cropBox, cgPage: sourcePage.pageRef, confirmedPage: confirmed)]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("labelled-value-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let outcome = try await Run.runRedaction(pages: pages, outputURL: url)
        let report = try await Run.runVerificationSweep(
            outputURL: url, sourcePageCount: 1, regions: [0: regions],
            sensitiveTerms: rows.map { SensitiveTerm(text: $0.matchedText, requiresTokenBoundary: false) },
            effectiveMode: .secureRasterization, filterDigests: outcome.filterDigests, perPageModes: outcome.perPageModes,
            perPageFallbackReasons: outcome.perPageFallbackReasons,
            appliedSearches: [Run.appliedScanRequest(results: rows, appliedCount: regions.count, appliedPages: [0]), Run.sweepRequest()],
            sourceDocument: SendablePDFDocument(try #require(PDFDocument(data: data))),
            record: Run.record(pages: pages, outcome: outcome))
        return (data, try Data(contentsOf: url), rows, report)
    }

    /// The last character of a value on `line` of `page`, in the two files:
    /// how many pixels its own ink has in the first, and how many pixels
    /// inside that ink's outline the paint left light in the second.
    static func lastCharacter(of value: String, onLine line: Int, of page: CourierPageScan, before: Data, after: Data) throws -> (ink: Int, light: Int) {
        typealias Ink = ContentGlyphExportTests
        let place = (page.typed[line] as NSString).range(of: value)
        try #require(place.location != NSNotFound)
        let cell = CGRect(x: 40 + 6 * Double(NSMaxRange(place) - 1), y: 740 - 22 * Double(line) - 1, width: 6, height: 9)
        let first = try Ink.render(before), second = try Ink.render(after), scale = Ink.dpi / 72
        var dark: [(x: Int, y: Int)] = []
        for y in Int(cell.minY * scale)..<Int(cell.maxY * scale) {
            for x in Int(cell.minX * scale)..<Int(cell.maxX * scale) where Ink.gray(first, x, y) < 128 { dark.append((x, y)) }
        }
        guard let left = dark.map(\.x).min(), let right = dark.map(\.x).max(),
              let bottom = dark.map(\.y).min(), let top = dark.map(\.y).max() else { return (0, 0) }
        var light = 0
        for y in bottom...top { for x in left...right where Ink.gray(second, x, y) > 128 { light += 1 } }
        return (dark.count, light)
    }

    @Test("In the exported file the last letter of a licence number is under the paint, and if it is not, a check says so",
          arguments: [false, true])
    func lastLetterInTheExportedFile(coverOtherWords: Bool) async throws {
        let labelled = Self.stoppedShort[0], page = labelled.page, line = try #require(labelled.line)
        let made = try await Self.export(page, coverOtherWords: coverOtherWords)
        try #require(made.rows.contains { $0.piiCategory == labelled.kind }, "\(made.rows.map(CourierPageScan.name))")
        let letter = try Self.lastCharacter(of: labelled.value, onLine: line, of: page, before: made.before, after: made.after)
        try #require(letter.ink > 100, "the letter's ink on the page: \(letter.ink) pixels")
        #expect(letter.light == 0, "\(letter.light) pixels inside the letter's outline are not painted; rows \(made.rows.map(CourierPageScan.name))")
        if letter.light > 0 {
            let checks = made.report.layers.map { "\($0.name): \($0.status)" }
            let named = made.report.layers.contains { layer in
                switch layer.status {
                case .fail, .attention, .warn: true
                default: false
                }
            }
            #expect(named, "the letter is printed, the report says \(made.report.overallStatus), and no check names it: \(checks)")
        }
    }

    // MARK: - What stays unlisted

    /// Numbers a wider rule for labels could take: a range of blood sugar
    /// after "dL", a loan's number written like a phone's, and ten digits
    /// after "Work", which no phone rule may read as a phone's label.
    static let notPersonal = ["mg/dL 70-99", "Loan Number 312-621-4862", "Work Order 3126214862"]

    @Test("A measured range, a loan number and an order number are on no list", arguments: notPersonal)
    func staysUnlisted(line: String) async throws {
        let page = Self.page([line])
        try Self.requireReadAsDrawn(page, [line])
        for setting in CourierPageScan.settings {
            let rows = try await page.rows(at: setting)
            #expect(rows.isEmpty, "\(setting): \(rows.map(CourierPageScan.name))")
        }
    }
}
