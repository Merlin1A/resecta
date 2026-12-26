import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// A page whose turn is written with a decimal point, "/Rotate 90.0". PDFKit
// and CoreGraphics leave such a turn out and show the page upright. Search
// must place its boxes on the page as it is shown and exported: a copy that
// turned the page would put each box beside its word.

@Suite("A page turn written as a decimal: a box of Search or Scan is on its print, in the editor's page and in the file",
       .serialized, .tags(.coordination))
@MainActor
struct DecimalPageTurnTests {

    nonisolated static let name = "Marisol"
    private nonisolated static let baseline = 700

    /// One letter page with a typed line and `turn` in its dictionary, the
    /// cross-reference offsets counted in bytes. The line is upright unless
    /// `content` says otherwise.
    private nonisolated static func file(turn: String, content: String? = nil) -> Data {
        let content = content ?? "BT /F1 16 Tf 72 \(baseline) Td (Reviewed by Marisol Vance on Tuesday) Tj ET"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Rotate \(turn) /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
            "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
        ]
        var body = "%PDF-1.4\n", offsets: [Int] = []
        for (i, object) in objects.enumerated() {
            offsets.append(body.utf8.count)
            body += "\(i + 1) 0 obj\n\(object)\nendobj\n"
        }
        let start = body.utf8.count
        body += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        body += offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
        body += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n"
        return Data(body.utf8)
    }

    @Test("Search for the name, apply and redact: the name is covered",
          .timeLimit(.minutes(5)), arguments: ["0", "90.0", "180.0", "270.0", "-90.0"])
    func nameIsCovered(turn: String) async throws {
        let coord = makeLoadedCoordinator()
        await ImportService.importDocument(
            data: Self.file(turn: turn), suggestedType: "pdf", documentState: coord.documentState, redactionState: coord.redactionState)
        try #require(coord.documentState.phaseKind == .editing, "the page is opened: \(coord.documentState.phaseKind)")
        let document = try #require(coord.documentState.sourceDocument)
        let page = try #require(document.page(at: 0))
        try #require(page.rotation == 0 && page.string?.contains(Self.name) == true,
                     "the page is read upright with its text: turn \(page.rotation), \(page.string ?? "no text")")
        let word = try #require(document.findString(Self.name, withOptions: []).first).bounds(for: page)

        let session = SearchState()
        session.searchModeType = .text
        session.queryText = Self.name
        try await ExportControls.run(session, on: coord)
        try #require(session.results.count == 1, "one row: \(session.results.map(\.matchedText))")
        let rect = session.results[0].normalizedRect
        let box = CGRect(x: rect.minX * 612, y: rect.minY * 792, width: rect.width * 612, height: rect.height * 792)
        #expect(box.contains(CGPoint(x: word.midX, y: word.midY)), "the name is shown at \(word), its box is at \(box)")

        try await ExportControls.apply(session, on: coord) { _ in true }
        let report = try await ExportControls.rowsAfterRedacting(coord)
        let file = try GrayPage(output: try #require(coord.redactionState.outputURL, "the run made a file"))
        let scale = CGFloat(GrayPage.wide) / 612
        let area = PixelArea(minX: Int((word.minX * scale).rounded(.up)) + 2, maxX: Int((word.maxX * scale).rounded(.down)) - 2,
                             minRow: Int((CGFloat(792 - Self.baseline - 8) * scale).rounded(.up)),
                             maxRow: Int((CGFloat(792 - Self.baseline) * scale).rounded(.down)))
        let covered = file.black(in: area)
        let recheck = try report.row(.searchRecheck)
        #expect(covered == 1, "\(covered) of the name's place is black in the file; \(recheck)")
        #expect(covered == 1 || report.rows.contains { $0.shownWord != "Passed" },
                "the name is bare and every row reads Passed: \(report.rows)")
    }

    // MARK: - Scan

    nonisolated static let address = "1234 Main Street, Springfield, IL 62704"

    /// The print laid so that the turn, were it a whole number, would stand it
    /// up. The page is shown unturned, so it runs sideways or upside down.
    private nonisolated static func laid(for turn: String) -> String {
        switch turn {
        case "90.0": "0 1 -1 0 500 100"
        case "180.0": "-1 0 0 -1 500 600"
        case "270.0", "-90.0": "0 -1 1 0 100 700"
        default: "1 0 0 1 72 700"
        }
    }

    /// The smallest area around the ink inside `rect` of a letter page, points from the bottom-left.
    private static func ink(of page: GrayPage, in rect: CGRect) throws -> PixelArea {
        let scale = CGFloat(GrayPage.wide) / 612
        var area: PixelArea? = nil
        for row in max(0, Int((792 - rect.maxY) * scale))..<min(GrayPage.high, Int((792 - rect.minY) * scale)) {
            for x in max(0, Int(rect.minX * scale))..<min(GrayPage.wide, Int(rect.maxX * scale))
            where page.pixels[row * GrayPage.wide + x] < 128 {
                let known = area ?? PixelArea(minX: x, maxX: x + 1, minRow: row, maxRow: row + 1)
                area = PixelArea(minX: min(known.minX, x), maxX: max(known.maxX, x + 1),
                                 minRow: min(known.minRow, row), maxRow: max(known.maxRow, row + 1))
            }
        }
        return try #require(area, "the address is printed at \(rect)")
    }

    @Test("Scan with every kind on, apply every row and redact: the address is covered, or the title does not say Checks Passed",
          .timeLimit(.minutes(5)), arguments: ["0", "90.0", "180.0", "270.0", "-90.0"])
    func scannedAddressIsCovered(turn: String) async throws {
        let coord = makeLoadedCoordinator()
        let bytes = Self.file(turn: turn, content: "BT /F1 16 Tf \(Self.laid(for: turn)) Tm (Mail to \(Self.address)) Tj ET")
        await ImportService.importDocument(
            data: bytes, suggestedType: "pdf", documentState: coord.documentState, redactionState: coord.redactionState)
        try #require(coord.documentState.phaseKind == .editing, "the page is opened: \(coord.documentState.phaseKind)")
        let document = try #require(coord.documentState.sourceDocument)
        let page = try #require(document.page(at: 0))
        try #require(page.rotation == 0, "the page is shown unturned: \(page.rotation)")
        let copyTurn = DocumentState.makeSearchCopy(of: SendablePDFDocument(document))?.document.page(at: 0)?.rotation ?? -1

        let place = try #require(document.findString(Self.address, withOptions: []).first).bounds(for: page)
        let shown = try GrayPage { ctx in
            ctx.scaleBy(x: CGFloat(GrayPage.wide) / 612, y: CGFloat(GrayPage.high) / 792)
            page.draw(with: .cropBox, to: ctx)
        }
        let area = try Self.ink(of: shown, in: place)
        let printed = shown.black(in: area)
        try #require(printed > 0.02 && printed < 0.7, "the paper shows between its letters: \(printed)")

        let session = SearchState()
        session.searchModeType = .piiScan
        session.enabledPIICategories = Set(PIICategory.allCases)
        try await ExportControls.run(session, on: coord)
        let listed = session.results.map { "\($0.piiCategory?.rawValue ?? "none"): \($0.matchedText)" }
        try #require(session.results.contains { $0.piiCategory == .address }, "the address is listed: \(listed)")
        try await ExportControls.apply(session, on: coord) { _ in true }

        let report = try await ExportControls.rowsAfterRedacting(coord)
        let file = try GrayPage(output: try #require(coord.redactionState.outputURL, "the run made a file"))
        let covered = file.black(in: area), title = report.overallStatus.title
        print("TURN app scan, turn \(turn) | shown 0, copy \(copyTurn) | listed \(listed) | black \(covered), printed \(printed) | \(title)")
        // Two rows over one address may leave the paper between them bare.
        #expect(covered > 0.95, "\(covered) of the address's place is black in the file; the copy is turned \(copyTurn); \(title)")
        #expect(covered > 0.95 || title != "Checks Passed",
                "the address is bare and the title is \(title): \(report.rows)")
    }
}
