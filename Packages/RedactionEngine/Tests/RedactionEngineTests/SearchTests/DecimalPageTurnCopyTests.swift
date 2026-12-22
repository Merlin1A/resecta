import CoreGraphics
import Foundation
import PDFKit
import PDFKitGuard
import Testing
@testable import RedactionEngine

// A page whose turn is written with a decimal point, "/Rotate 90.0". The PDF
// standard asks for a whole number, and PDFKit and CoreGraphics show such a
// page unturned. Search reads its own copy of the open document. Where PDFKit
// writes the copy with a whole number, the copy is a turned page, and a box
// placed on it lies beside its word on the page that is shown and exported.
//
// `DocumentState.makeSearchCopy` is in the app, out of this target's reach, so
// `searchCopy` below repeats its two steps:
//     guard let data = RSGuardedDataRepresentation(source.document),
//           let copy = PDFDocument(data: data) else { return nil }
// Where that function changes, this one must be changed with it. Search and
// Scan read the one copy, and so does the check of the boxes after export.
// Lines that begin with TURN say what each page gave, the rows of the checks
// after export included.
@Suite("Search's copy of a page whose turn is written as a decimal", .serialized, .tags(.search))
struct DecimalPageTurnCopyTests {

    static let word = "Marisol"
    static let line = "Reviewed by Marisol Vance on Tuesday"

    struct Sheet: Sendable, CustomTestStringConvertible {
        /// The turn as the file writes it.
        let turn: String
        /// Whether the print lies on its side, so that the turn would stand
        /// it up; upright on the sheet otherwise.
        let laid: Bool
        var testDescription: String { "turn \(turn), print \(laid ? "laid for the turn" : "upright on the sheet")" }

        /// Where the line starts and which way it runs. Each place is far
        /// from the one a turn of the page would move it to.
        private var matrix: String {
            guard laid else { return "1 0 0 1 72 700" }
            switch turn {
            case "90", "90.0": return "0 1 -1 0 500 100"
            case "180.0": return "-1 0 0 -1 500 600"
            case "270.0", "-90.0": return "0 -1 1 0 100 700"
            default: return "1 0 0 1 72 700"
            }
        }

        func file(_ line: String = DecimalPageTurnCopyTests.line) -> Data {
            let content = "BT /F1 16 Tf \(matrix) Tm (\(line)) Tj ET"
            let objects = [
                "<< /Type /Catalog /Pages 2 0 R >>",
                "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
                "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Rotate \(turn) /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
                "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream",
                "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
            ]
            var body = "%PDF-1.4\n", offsets: [Int] = []
            for (index, object) in objects.enumerated() {
                offsets.append(body.utf8.count)
                body += "\(index + 1) 0 obj\n\(object)\nendobj\n"
            }
            let start = body.utf8.count
            body += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
            body += offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
            body += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n"
            return Data(body.utf8)
        }
    }

    /// The whole numbers are the controls: they are right with either copy.
    static let turns = ["0", "90", "90.0", "180.0", "270.0", "-90.0"]
    static let sheets = turns.map { Sheet(turn: $0, laid: false) } + turns.dropFirst().map { Sheet(turn: $0, laid: true) }

    /// Search's copy of the open document, as the app makes it.
    static func searchCopy(of source: PDFDocument) throws -> SendablePDFDocument {
        let written = try #require(RSGuardedDataRepresentation(source))
        return SendablePDFDocument(try #require(PDFDocument(data: written)))
    }

    /// The first page as it is shown, in gray, 2 pixels to the point.
    struct Shown {
        static let scale: CGFloat = 2
        let context: CGContext
        let transform: CGAffineTransform

        init(_ data: Data) throws {
            let provider = try #require(CGDataProvider(data: data as CFData))
            let page = try #require(CGPDFDocument(provider)?.page(at: 1))
            let box = page.getBoxRect(.cropBox)
            let size = page.rotationAngle % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
            let wide = Int((size.width * Self.scale).rounded()), high = Int((size.height * Self.scale).rounded())
            context = try #require(CGContext(
                data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: wide, height: high))
            transform = page.getDrawingTransform(
                .cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true)
                .concatenating(CGAffineTransform(scaleX: Self.scale, y: Self.scale))
            context.concatenate(transform)
            context.drawPDFPage(page)
        }

        private func gray(_ x: Int, _ y: Int) -> UInt8 {
            guard let data = context.data, x >= 0, y >= 0, x < context.width, y < context.height else { return 255 }
            return data.assumingMemoryBound(to: UInt8.self)[(context.height - 1 - y) * context.bytesPerRow + x]
        }

        /// The smallest rectangle around the ink inside an area, in pixels.
        func ink(in area: CGRect) -> CGRect {
            var found = CGRect.null
            for y in Int(area.minY)..<Int(area.maxY) {
                for x in Int(area.minX)..<Int(area.maxX) where gray(x, y) < 128 {
                    found = found.union(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
            return found
        }

        /// The share of an area's pixels that are black.
        func black(in area: CGRect) -> Double {
            var hits = 0, all = 0
            for y in Int(area.minY)..<Int(area.maxY) {
                for x in Int(area.minX)..<Int(area.maxX) {
                    all += 1
                    if gray(x, y) < 40 { hits += 1 }
                }
            }
            return all == 0 ? 0 : Double(hits) / Double(all)
        }
    }

    /// The title over the results, by the app's rule for these statuses.
    static func title(_ rows: [LayerResult]) -> String {
        let status = VerificationEngine().aggregateStatus(rows)
        switch status {
        case .pass, .info: return "Checks Passed"
        case .attention: return "Needs Review"
        case .fail: return "Checks Failed"
        case .warn where rows.contains(where: { $0.couldNotVerify || $0.status == .skipped }): return "Some Checks Incomplete"
        case .warn: return "Completed with Warnings"
        default: return "\(status)"
        }
    }

    /// Balanced, the preset the app scans with unless another is chosen.
    static let balanced = ScanRunConfiguration(
        thresholdVector: PresetThresholdBundle.loadFromEngineBundle().presets[.balanced])

    /// The page through the production page loop with these boxes, and every
    /// check of Secure Rasterization over the file. The run's own record goes
    /// with it, so Box Fill runs; so does the sweep the app adds to each run.
    /// The paint plan is given the page's words as the app reads them, from the
    /// copy.
    static func exportAndCheck(
        _ bytes: Data, boxes: [RedactionRegion], terms: [SensitiveTerm],
        applied: AppliedSearchRecord?, copy: SendablePDFDocument
    ) async throws -> (file: Data, results: [LayerResult]) {
        let source = try #require(PDFDocument(data: bytes)), page = try #require(source.page(at: 0))
        let confirmed = RunRecord.Page(
            pageIndex: 0, regions: boxes.map { RunRecord.DrawnRegion(region: $0) },
            cropBox: page.bounds(for: .cropBox).size, rotation: page.rotation, switchOn: false,
            read: await RunRecord.PageRead.reads(of: copy, pages: [0], hasHiddenOCG: false)[0])
        let data = PDFPageData(
            page: page, pageIndex: 0, regions: boxes, fillColor: .black, targetDPI: 300,
            pipelineMode: .secureRasterization, rotation: page.rotation,
            cropBoxBounds: page.bounds(for: .cropBox), cgPage: page.pageRef,
            hasText: !(page.string ?? "").isEmpty, confirmedPage: confirmed)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("page-turn-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let outcome = try await ProductionPageLoop.runRedaction(pages: [data], outputURL: url)
        let record = RunRecord(
            confirmed: .init(fillColor: .black, exportDPI: 300, pages: [confirmed]), produced: outcome.produced)

        let everything = AppliedSearchQuery(kind: .piiScan(categories: Set(PIICategory.allCases)), options: SearchOptions())
        let sweep = SearchRecheckRequest(
            record: AppliedSearchRecord(query: everything, foundCount: 0, scanConfiguration: balanced),
            appliedCount: 0, appliedPages: [], origin: .sweep)
        let requests = (applied.map {
            [SearchRecheckRequest(record: $0, appliedCount: boxes.count, appliedPages: [0])]
        } ?? []) + [sweep]
        let output = SendablePDFDocument(try #require(PDFDocument(url: url)))
        var results: [LayerResult] = []
        for check in VerificationEngine().layers(for: .secureRasterization) {
            results.append(await VerificationEngine().runLayer(
                check, outputDocument: output, sourcePageCount: 1, regions: [0: boxes],
                sensitiveTerms: terms, pipelineMode: .secureRasterization,
                filterDigests: [nil], perPageModes: [.secureRasterization], appliedSearches: requests,
                sourceDocument: copy, record: record))
        }
        return (try Data(contentsOf: url), results)
    }

    @Test("The copy Search reads has the turn the page is shown with", arguments: turns)
    func copyKeepsTheTurn(turn: String) throws {
        let bytes = Sheet(turn: turn, laid: false).file()
        let source = try #require(PDFDocument(data: bytes)), page = try #require(source.page(at: 0))
        let copy = try Self.searchCopy(of: source), copied = try #require(copy.document.page(at: 0))
        #expect(copied.string == page.string, "the copy has the page's text")
        #expect(copied.rotation == page.rotation,
                "written \(turn): the page is shown turned \(page.rotation), the copy is turned \(copied.rotation)")
    }

    @Test("A Search box covers its word in the exported picture, and a word left bare is not passed by the checks",
          .timeLimit(.minutes(5)), arguments: sheets)
    func wordIsUnderTheFill(sheet: Sheet) async throws {
        DocumentSearcher.startNewInkFitSession()
        let bytes = sheet.file()
        let source = try #require(PDFDocument(data: bytes)), page = try #require(source.page(at: 0))
        let copy = try Self.searchCopy(of: source)
        let copyTurn = copy.document.page(at: 0)?.rotation ?? -1

        // Where the word is printed, read off the page as it is shown.
        let place = try #require(source.findString(Self.word, withOptions: []).first).bounds(for: page)
        let before = try Shown(bytes)
        let ink = before.ink(in: place.applying(before.transform))
        try #require(!ink.isNull, "the word is printed at \(place)")
        let printed = before.black(in: ink)
        try #require(printed > 0.05 && printed < 0.7, "the paper shows between its letters: \(printed)")

        let query = AppliedSearchQuery(kind: .text(Self.word), options: SearchOptions())
        var rows: [SearchResult] = []
        for await row in DocumentSearcher().search(copy, mode: query.searchMode, progress: { _, _ in }) { rows.append(row) }
        try #require(!rows.isEmpty, "the word is listed")
        let boxes = rows.filter(\.hasBox).map {
            RedactionRegion(id: UUID(), normalizedRect: $0.normalizedRect, source: .searchMatch(term: Self.word))
        }
        let (file, results) = try await Self.exportAndCheck(
            bytes, boxes: boxes, terms: [SensitiveTerm(text: Self.word, requiresTokenBoundary: false)],
            applied: AppliedSearchRecord(query: query, foundCount: rows.count), copy: copy)
        let after = try Shown(file)
        try #require(after.context.width == before.context.width && after.context.height == before.context.height,
                     "the page and its export are shown at one size")
        let covered = after.black(in: ink)
        let title = Self.title(results)
        print("TURN \(sheet) | shown \(page.rotation), copy \(copyTurn) | rows \(rows.count) | black \(covered), printed \(printed) | \(title)")
        for result in results {
            print("TURN \(sheet) |   \(result.name): \(result.status), names \(result.reviewTermTexts ?? [])")
        }

        #expect(covered == 1, "\(sheet): \(covered) of the word's place is black; copy turned \(copyTurn), page \(page.rotation)")
        #expect(covered == 1 || title != "Checks Passed", "\(sheet): the word is bare and the title is \(title)")
    }

    /// A value Scan lists. The sweep after export reads numbers again; names
    /// and addresses it leaves out.
    enum Listed: String, CaseIterable, Sendable {
        case number = "123-45-6789"
        case address = "1234 Main Street, Springfield, IL 62704"
        case name = "Delia Hartwell"
        var category: PIICategory {
            switch self {
            case .number: .ssn
            case .address: .address
            case .name: .name
            }
        }
        var line: String {
            switch self {
            case .number: "Social Security Number \(rawValue)"
            case .address: "Mail to \(rawValue)"
            case .name: "Patient Name: \(rawValue)"
            }
        }
    }

    /// The whole-number turn is the control.
    static let scanned = ["90", "90.0", "180.0", "270.0", "-90.0"].map { Sheet(turn: $0, laid: true) }

    @Test("A Scan box covers its value in the exported picture, and a value left bare is not passed by the checks",
          .timeLimit(.minutes(5)), arguments: scanned, Listed.allCases)
    func scannedValueIsUnderTheFill(sheet: Sheet, listed: Listed) async throws {
        DocumentSearcher.startNewInkFitSession()
        let bytes = sheet.file(listed.line)
        let source = try #require(PDFDocument(data: bytes)), page = try #require(source.page(at: 0))
        let copy = try Self.searchCopy(of: source)
        let copyTurn = copy.document.page(at: 0)?.rotation ?? -1
        print("TURN scan, \(listed), \(sheet.testDescription) | text \((page.string ?? "").debugDescription)")

        let place = try #require(source.findString(listed.rawValue, withOptions: []).first).bounds(for: page)
        let before = try Shown(bytes)
        let ink = before.ink(in: place.applying(before.transform))
        try #require(!ink.isNull, "the value is printed at \(place)")
        let printed = before.black(in: ink)
        try #require(printed > 0.05 && printed < 0.7, "the paper shows between its letters: \(printed)")

        try #require(Self.balanced.thresholdVector != nil, "the engine's bundle holds the Balanced preset")
        let query = AppliedSearchQuery(kind: .piiScan(categories: Set(PIICategory.allCases)), options: SearchOptions())
        let searcher = DocumentSearcher()
        await searcher.setThresholdVector(Self.balanced.thresholdVector)
        var rows: [SearchResult] = []
        for await row in searcher.search(copy, mode: query.searchMode, progress: { _, _ in }) { rows.append(row) }
        let kinds = rows.map { "\($0.piiCategory?.rawValue ?? "none"): \($0.matchedText)" }
        print("TURN scan, \(listed), \(sheet.testDescription) | listed \(kinds)")
        try #require(rows.contains { $0.piiCategory == listed.category }, "the value is listed: \(kinds)")

        // Every row applied, and its text handed to the checks, as the app does.
        let boxes = rows.filter(\.hasBox).map {
            RedactionRegion(id: UUID(), normalizedRect: $0.normalizedRect, source: .searchMatch(term: $0.term))
        }
        let terms = rows.map {
            SensitiveTerm(text: $0.matchedText,
                          requiresTokenBoundary: $0.piiCategory == .name && !$0.matchedText.contains(" "))
        }
        let (file, results) = try await Self.exportAndCheck(
            bytes, boxes: boxes, terms: terms,
            applied: AppliedSearchRecord(query: query, foundCount: rows.count, scanConfiguration: Self.balanced), copy: copy)
        let after = try Shown(file)
        try #require(after.context.width == before.context.width && after.context.height == before.context.height,
                     "the page and its export are shown at one size")
        let covered = after.black(in: ink)
        let title = Self.title(results)
        print("TURN scan, \(listed), \(sheet.testDescription) | shown \(page.rotation), copy \(copyTurn) | rows \(rows.count) | black \(covered), printed \(printed) | \(title)")
        for result in results {
            print("TURN scan, \(listed), \(sheet.testDescription) |   \(result.name): \(result.status), names \(result.reviewTermTexts ?? [])")
        }

        // Two rows over one address may leave the paper between them bare.
        #expect(covered > 0.95, "\(covered) of the value's place is black; copy turned \(copyTurn), page \(page.rotation)")
        #expect(covered > 0.95 || title != "Checks Passed", "the value is bare and the title is \(title)")
    }

    @Test("A box drawn over the value where the page shows it covers it, and the checks pass",
          .timeLimit(.minutes(5)), arguments: scanned)
    func drawnBoxCoversTheValue(sheet: Sheet) async throws {
        // The editor draws on the open document's page, and the export draws
        // that page: the copy has no part in where such a box lies. Placed
        // here by its share of the page as shown, not by a finger.
        let listed = Listed.address, bytes = sheet.file(listed.line)
        let source = try #require(PDFDocument(data: bytes)), page = try #require(source.page(at: 0))
        let copy = try Self.searchCopy(of: source)
        let place = try #require(source.findString(listed.rawValue, withOptions: []).first).bounds(for: page)
        let before = try Shown(bytes)
        let ink = before.ink(in: place.applying(before.transform))
        try #require(!ink.isNull, "the value is printed at \(place)")
        let printed = before.black(in: ink)
        try #require(printed > 0.05 && printed < 0.7, "the paper shows between its letters: \(printed)")

        let wide = CGFloat(before.context.width), high = CGFloat(before.context.height)
        let drawn = ink.insetBy(dx: -6, dy: -6)
        let box = RedactionRegion(
            id: UUID(), normalizedRect: CGRect(x: drawn.minX / wide, y: drawn.minY / high,
                                               width: drawn.width / wide, height: drawn.height / high),
            source: .manual)
        let (file, results) = try await Self.exportAndCheck(
            bytes, boxes: [box], terms: [SensitiveTerm(text: listed.rawValue, requiresTokenBoundary: false)],
            applied: nil, copy: copy)
        let covered = try Shown(file).black(in: ink)
        let title = Self.title(results)
        print("TURN drawn, \(listed), \(sheet.testDescription) | shown \(page.rotation) | black \(covered), printed \(printed) | \(title)")
        for result in results {
            print("TURN drawn, \(listed), \(sheet.testDescription) |   \(result.name): \(result.status), names \(result.reviewTermTexts ?? [])")
        }
        #expect(covered > 0.95, "\(covered) of the value's place is black")
        #expect(title == "Checks Passed", "the value is covered and the title is \(title)")
    }
}
