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

    /// On a scanned page Scan boxes the recognised line, so a row that ends
    /// inside its value leaves nothing of it open.
    @Test("On a scanned page the box takes the whole of each of these values", arguments: stoppedShort)
    func coversOnAScannedPage(labelled: Labelled) async throws {
        let page = CourierPageScan(read: labelled.page.typed), line = try #require(labelled.line)
        for setting in labelled.settings {
            let rows = try await page.rows(at: setting)
            #expect(page.leftOpen(labelled.value, onLine: line, of: page.read, by: rows) == "", "\(setting): \(rows.map(CourierPageScan.name))")
        }
    }

    // MARK: - In the exported file

    /// What a run made of a page's file, and what the checks say of it.
    struct Exported {
        let before: Data, after: Data
        let rows: [SearchResult]
        let report: VerificationReport
        var checks: [String] { report.layers.map { "\($0.name): \($0.status)" } }
        /// Whether a check reports something, rather than all of them passing.
        var isNamedByACheck: Bool {
            report.layers.contains { layer in
                switch layer.status {
                case .fail, .attention, .warn: true
                default: false
                }
            }
        }
    }

    /// A Scan at the balanced setting, every row applied as the app places
    /// it, and a Secure export at 300 dpi filled black: the paint is planned
    /// from the page's own words with Cover Other Words on or off, and the
    /// checks then read the file as they do in the app.
    static func export(_ data: Data, coverOtherWords: Bool) async throws -> Exported {
        typealias Run = VerificationCorpusRunnerTests
        let source = try #require(PDFDocument(data: data))
        defer { withExtendedLifetime(source) {} }
        let page = try #require(source.page(at: 0))
        let rows = await Run.scanSource(try #require(PDFDocument(data: data)))
        let regions = rows.filter(\.hasBox).map { row in
            var region = RedactionRegion(placing: row)
            region.normalizedRect = RedactionRegion.grownToEditFloor(region.normalizedRect).clampedToNormalized()
            return region
        }
        let geometry = RunRecord.PageGeometry(cropBox: page.bounds(for: .cropBox), rotation: page.rotation)
        let confirmed = RunRecord.Page(
            pageIndex: 0, regions: regions.map(RunRecord.DrawnRegion.init(region:)), geometry: geometry,
            geometryAtStore: geometry, switchOn: coverOtherWords, read: try await RunRecordPageReadTests.read(data))
        let pages = [PDFPageData(
            page: page, pageIndex: 0, regions: regions, fillColor: .black, targetDPI: 300,
            pipelineMode: .secureRasterization, rotation: page.rotation,
            cropBoxBounds: geometry.cropBox, cgPage: page.pageRef, confirmedPage: confirmed)]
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
        return Exported(before: data, after: try Data(contentsOf: url), rows: rows, report: report)
    }

    /// The letters and digits of `value`, on `line` of `page`, that the paint
    /// does not cover in the exported file: inside the outline of the
    /// character's own ink some pixel is still light. The page is drawn, or
    /// photographed, with each character in a cell of its own.
    static func leftPrinted(of value: String, onLine line: Int, of page: CourierPageScan, in made: Exported) throws -> String {
        typealias Ink = ContentGlyphExportTests
        let text = page.typed[line] as NSString, place = text.range(of: value)
        try #require(place.location != NSNotFound)
        let first = try Ink.render(made.before), second = try Ink.render(made.after), scale = Ink.dpi / 72
        var left = ""
        for index in place.location..<NSMaxRange(place) {
            let character = text.substring(with: NSRange(location: index, length: 1))
            guard character.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
            let cell = CGRect(x: 40 + 6 * Double(index), y: 740 - 22 * Double(line) - 1, width: 6, height: 9)
            var dark: [(x: Int, y: Int)] = []
            for y in Int(cell.minY * scale)..<Int(cell.maxY * scale) {
                for x in Int(cell.minX * scale)..<Int(cell.maxX * scale) where Ink.gray(first, x, y) < 128 { dark.append((x, y)) }
            }
            try #require(dark.count > 60, "\(character) shows \(dark.count) pixels of ink on the page")
            let columns = dark.map(\.x), rows = dark.map(\.y)
            let isPainted = (rows.min()!...rows.max()!).allSatisfy { y in
                (columns.min()!...columns.max()!).allSatisfy { x in Ink.gray(second, x, y) <= 128 }
            }
            if !isPainted { left += character }
        }
        return left
    }

    /// Two are a letter short, one loses all but its first group, and one its
    /// first letter.
    static let exported = [stoppedShort[0], stoppedShort[1], stoppedShort[2], stoppedShort[5]]

    @Test("In the exported file all of a listed value is under the paint, and if some of it is not, a check says so",
          arguments: exported, [false, true])
    func valueInTheExportedFile(labelled: Labelled, coverOtherWords: Bool) async throws {
        let page = labelled.page, line = try #require(labelled.line)
        let made = try await Self.export(try #require(page.data()), coverOtherWords: coverOtherWords)
        let listed = made.rows.map(CourierPageScan.name)
        try #require(made.rows.contains { $0.piiCategory == labelled.kind }, "\(listed)")
        let left = try Self.leftPrinted(of: labelled.value, onLine: line, of: page, in: made)
        #expect(left == "", "printed beside the paint; rows \(listed)")
        #expect(left == "" || made.isNamedByACheck, "the report says \(made.report.overallStatus): \(made.checks)")
    }

    /// The same page as a picture alone, read by text recognition.
    @Test("In the exported file of a scanned page all of the value is under the paint")
    func valueInTheExportedFileOfAScannedPage() async throws {
        let labelled = Self.stoppedShort[0], page = labelled.page, line = try #require(labelled.line)
        let typed = try #require(page.data())
        let drawn = try ContentGlyphExportTests.render(typed)
        let picture = try #require(drawn.makeImage())
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = try #require(CGDataConsumer(data: data).flatMap { CGContext(consumer: $0, mediaBox: &box, nil) })
        context.beginPDFPage(nil)
        context.draw(picture, in: box)
        context.endPDFPage()
        context.closePDF()
        let made = try await Self.export(data as Data, coverOtherWords: false)
        let listed = made.rows.map(CourierPageScan.name)
        try #require(made.rows.contains { $0.piiCategory == labelled.kind }, "\(listed)")
        let left = try Self.leftPrinted(of: labelled.value, onLine: line, of: page, in: made)
        #expect(left == "", "printed beside the paint; rows \(listed)")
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
