import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// `DecimalPageTurnCopyTests` on pages that are pictures: a scan with no text of
// its own, read by recognition, and a scan under another app's hidden text,
// whose words are fitted to the print on a further copy of the page. The print
// stands upright on the page as it is shown.
@Suite("Search's copy of a scanned page whose turn is written as a decimal", .serialized, .tags(.search))
struct DecimalPageTurnPictureTests {
    typealias Typed = DecimalPageTurnCopyTests

    enum Words: String, CaseIterable, Sendable { case none, hidden }

    /// A one-page file of `pictureUnderHiddenLayer` with its page's turn
    /// written as `turn`, and with its hidden words left out for `.none`: both
    /// as an update at the end of the file.
    static func turned(_ file: Data, turn: String, words: Words) throws -> Data {
        func object(_ number: Int) throws -> String {
            let head = Data("\n\(number) 0 obj\n".utf8), tail = Data("\nendobj\n".utf8)
            let start = try #require(file.range(of: head)).upperBound
            let end = try #require(file.range(of: tail, in: start..<file.endIndex)).lowerBound
            return String(decoding: file[start..<end], as: UTF8.self)
        }
        let page = try object(4)
        try #require(page.hasPrefix("<< /Type /Page ") && !page.contains("/Rotate"))
        var updated: [(number: Int, body: String)] = [(4, "<< /Rotate \(turn) \(page.dropFirst(3))")]
        if words == .none {
            let content = "q 612 0 0 792 0 0 cm /Im0 Do Q"
            updated.append((5, "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream"))
        }
        let ending = String(decoding: file.suffix(80), as: UTF8.self).components(separatedBy: "startxref\n")
        let digits = (ending.last ?? "").prefix { $0.isNumber }
        let previous = try #require(Int(digits), "the file ends with its table's place")
        var out = file, table = "xref\n0 1\n0000000000 65535 f \n"
        for (number, body) in updated {
            table += "\(number) 1\n" + String(format: "%010d 00000 n \n", out.count)
            out.append(Data("\(number) 0 obj\n\(body)\nendobj\n".utf8))
        }
        let start = out.count
        out.append(Data((table + "trailer\n<< /Size 7 /Root 1 0 R /Prev \(previous) >>\nstartxref\n\(start)\n%%EOF\n").utf8))
        return out
    }

    @Test("A Scan box on a scanned page covers its address in the exported picture, and an address left bare is not passed by the checks",
          .timeLimit(.minutes(5)), arguments: ["0", "90.0", "180.0", "270.0"], Words.allCases)
    func scannedAddressIsUnderTheFill(turn: String, words: Words) async throws {
        try await Self.addressIsUnderTheFill(turn: turn, words: words, recognition: true)
    }

    // With recognition on, the row read off the picture has a box of its own,
    // which can cover the print where the fitted one does not.
    @Test("With recognition off, the box fitted to a scan under hidden text covers its address in the exported picture",
          .timeLimit(.minutes(5)), arguments: ["0", "90.0", "180.0", "270.0"])
    func fittedAddressIsUnderTheFill(turn: String) async throws {
        try await Self.addressIsUnderTheFill(turn: turn, words: .hidden, recognition: false)
    }

    private static func addressIsUnderTheFill(turn: String, words: Words, recognition: Bool) async throws {
        DocumentSearcher.startNewInkFitSession()
        let label = "TURN picture, words \(words)\(recognition ? "" : ", recognition off"), turn \(turn)"
        let listed = Typed.Listed.address
        let typed = Typed.Sheet(turn: "0", laid: false).file(listed.line)
        let bytes = try turned(try TestFixtures.pictureUnderHiddenLayer(typed), turn: turn, words: words)
        let source = try #require(PDFDocument(data: bytes)), page = try #require(source.page(at: 0))
        try #require((page.string ?? "").contains("Springfield") == (words == .hidden), "\(page.string ?? "no text")")
        let copy = try Typed.searchCopy(of: source)
        let copyTurn = copy.document.page(at: 0)?.rotation ?? -1

        // The picture is the typed page as drawn, so its print lies where that page's does.
        let typedSource = try #require(PDFDocument(data: typed)), typedPage = try #require(typedSource.page(at: 0))
        let place = try #require(typedSource.findString(listed.rawValue, withOptions: []).first).bounds(for: typedPage)
        let before = try Typed.Shown(bytes)
        let ink = before.ink(in: place.applying(before.transform))
        try #require(!ink.isNull, "the address is printed at \(place)")
        let printed = before.black(in: ink)
        try #require(printed > 0.05 && printed < 0.7, "the paper shows between its letters: \(printed)")

        let query = AppliedSearchQuery(
            kind: .piiScan(categories: Set(PIICategory.allCases)), options: SearchOptions(includeOCR: recognition))
        // Counted from here: a document an earlier test freed may have had this one's address.
        let copiesBefore = PrivatePDFCopies.shared.madeCount(of: copy.document)
        let searcher = DocumentSearcher()
        await searcher.setThresholdVector(Typed.balanced.thresholdVector)
        var rows: [SearchResult] = []
        for await row in searcher.search(copy, mode: query.searchMode, progress: { _, _ in }) { rows.append(row) }
        let kinds = rows.map { "\($0.piiCategory?.rawValue ?? "none"): \($0.matchedText)" }
        print("\(label) | shown \(page.rotation), copy \(copyTurn) | listed \(kinds)")
        try #require(rows.contains { $0.piiCategory == .address }, "the address is listed: \(kinds)")
        if !recognition {
            #expect(PrivatePDFCopies.shared.madeCount(of: copy.document) - copiesBefore == 1, "the box was fitted on a further copy of the page")
        }

        let boxes = rows.filter(\.hasBox).map {
            RedactionRegion(id: UUID(), normalizedRect: $0.normalizedRect, source: .searchMatch(term: $0.term))
        }
        let (file, results) = try await Typed.exportAndCheck(
            bytes, boxes: boxes, terms: rows.map { SensitiveTerm(text: $0.matchedText, requiresTokenBoundary: false) },
            applied: AppliedSearchRecord(query: query, foundCount: rows.count, scanConfiguration: Typed.balanced), copy: copy)
        let covered = try Typed.Shown(file).black(in: ink)
        let title = Typed.title(results)
        print("\(label) | black \(covered), printed \(printed) | \(title)")
        for result in results {
            print("\(label) |   \(result.name): \(result.status), names \(result.reviewTermTexts ?? [])")
        }
        #expect(covered > 0.95, "\(covered) of the address's place is black; copy turned \(copyTurn), page \(page.rotation)")
        #expect(covered > 0.95 || title != "Checks Passed", "the address is bare and the title is \(title)")
    }
}
