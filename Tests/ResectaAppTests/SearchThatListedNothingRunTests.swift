import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// A word the person typed that Search listed no match for, while the page
// prints it: the word is drawn as shapes, with no character behind it, as a
// logo or a heading can be. Search reads a typed page by its characters and
// lists nothing; the export is a picture of the page and still shows the word.
// Each run here is the app's own Redact, and the finished file is read by the
// checks.
//
// The page is not one whose font reads a letter as another: Search reads a
// copy of the document that PDFKit has written, and on iOS 26 a font's text
// map does not always outlive that, so Search can list the word there.

@Suite("A typed search that listed nothing, and the export", .serialized, .tags(.coordination))
@MainActor
struct SearchThatListedNothingRunTests {

    typealias Controls = ExportControls

    /// The word printed on the page and held by none of its characters.
    static let printed = "Dunmore"
    /// A word on no page, printed or stored.
    static let absent = "Quillfeather"

    /// `word` in Helvetica as filled shapes, its first letter at `origin`: the
    /// letters' outlines as a page's content writes them.
    private static func shapes(of word: String, size: CGFloat, at origin: CGPoint) throws -> String {
        let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let characters = Array(word.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        let isDrawn = CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count)
        try #require(isDrawn, "the font has every letter of the word")
        var advances = [CGSize](repeating: .zero, count: glyphs.count)
        CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &advances, glyphs.count)
        let letters = CGMutablePath()
        var x = origin.x
        for (glyph, advance) in zip(glyphs, advances) {
            var place = CGAffineTransform(translationX: x, y: origin.y)
            if let letter = CTFontCreatePathForGlyph(font, glyph, &place) { letters.addPath(letter) }
            x += advance.width
        }
        var content = "", here = CGPoint.zero
        func add(_ points: [CGPoint], _ sign: String) {
            content += points.map { String(format: "%.3f %.3f ", Double($0.x), Double($0.y)) }.joined() + sign + "\n"
            here = points.last ?? here
        }
        letters.applyWithBlock { element in
            let points = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint: add([points[0]], "m")
            case .addLineToPoint: add([points[0]], "l")
            case .addQuadCurveToPoint:
                // Content has cubic curves only.
                let (middle, end) = (points[0], points[1])
                add([CGPoint(x: here.x + (middle.x - here.x) * 2 / 3, y: here.y + (middle.y - here.y) * 2 / 3),
                     CGPoint(x: end.x + (middle.x - end.x) * 2 / 3, y: end.y + (middle.y - end.y) * 2 / 3), end], "c")
            case .addCurveToPoint: add([points[0], points[1], points[2]], "c")
            case .closeSubpath: add([], "h")
            @unknown default: break
            }
        }
        return content + "f"
    }

    /// One page of plain print in Helvetica, its second line a word drawn as shapes.
    static func page() throws -> PDFDocument {
        let word = try shapes(of: printed, size: 26, at: CGPoint(x: 72, y: 620))
        let content = """
        BT /F1 20 Tf 72 680 Td (Statement prepared for the review board) Tj ET
        \(word)
        BT /F1 20 Tf 72 560 Td (Account holder Marisol, second quarter) Tj ET
        BT /F1 20 Tf 72 500 Td (All amounts are given in whole dollars) Tj ET
        """
        let font = "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R "
                + "/Resources << /Font << /F1 5 0 R >> >> >>",
            "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream",
            font,
        ]
        var file = Data("%PDF-1.4\n".utf8)
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(file.count)
            file.append(Data("\(index + 1) 0 obj\n\(object)\nendobj\n".utf8))
        }
        let table = file.count
        var tail = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets { tail += String(format: "%010d 00000 n \n", offset) }
        tail += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(table)\n%%EOF\n"
        file.append(Data(tail.utf8))
        return try #require(PDFDocument(data: file), "the made page opens")
    }

    /// The document in the editor, with one box drawn by hand over a word
    /// that neither search is about.
    static func editor() throws -> PipelineCoordinator {
        let document = try page()
        let coord = makeLoadedCoordinator(document: document)
        let first = try #require(document.page(at: 0))
        let status = TextLayerDetector.detectTextLayer(first)
        try #require(status == .rich && !TextLayerDetector.unreadableForSearch(first),
                     "Search reads the page by its stored text")
        coord.documentState.textLayerStatus[0] = status
        let range = ((first.string ?? "") as NSString).range(of: "Marisol")
        try #require(range.location != NSNotFound, "the page's text holds the boxed word")
        let rect = try #require(DocumentSearcher().boundingRect(for: range, page: first))
        coord.redactionState.addRegion(
            RedactionRegion(id: UUID(), normalizedRect: rect, source: .manual), page: 0, undoManager: nil)
        return coord
    }

    /// A Text search run to its end over the document as the sheet runs it,
    /// and its account kept as the sheet keeps it. Returns the matches listed.
    @discardableResult
    static func search(_ word: String, on coord: PipelineCoordinator) async throws -> Int {
        let options = SearchOptions()
        let query = AppliedSearchQuery(kind: .text(word), options: options)
        let token = UUID()
        let state = coord.redactionState
        state.recordSearchRunOpened(token: token, query: query)
        let source = try #require(coord.documentState.sourceDocument)
        let copy = try #require(SearchCopy.make(
            of: SendablePDFDocument(source), unlockingWith: coord.documentState.documentPassword))
        let searcher = DocumentSearcher(textLayerStatusByPage: coord.documentState.textLayerStatus)
        var account = SearchAccount(pageCount: source.pageCount)
        var listed = 0
        for await result in searcher.search(copy, mode: query.searchMode, progress: { _, _ in }) {
            listed += 1
            account.recordListed(page: result.pageIndex)
        }
        for index in 0..<source.pageCount {
            account.record(PageSearchCoverage(pageIndex: index, route: .textLayer))
        }
        account.end(.completed)
        state.recordSearchAccount(account, token: token)
        return listed
    }

    @Test("Search lists no match for a word the page prints: the export's checks name its page", .timeLimit(.minutes(5)))
    func printedWordIsNamed() async throws {
        let coord = try Self.editor()
        let text = coord.documentState.sourceDocument?.page(at: 0)?.string ?? ""
        try #require(text.contains("Marisol") && !text.contains(Self.printed), "the page's text does not hold the word: \(text)")
        try #require(try await Self.search(Self.printed, on: coord) == 0, "Search lists nothing for the printed word")

        try await Controls.redact(coord)
        let report = try Controls.report(coord)
        let row = try #require(report.layers.first { $0.layer == .searchRecheck })
        #expect(row.status.isAttention, "the word is printed on the export: \(row.status), \(row.shortDescription)")
        #expect(row.pageReferences == [0], "\(row.pageReferences ?? [])")
        #expect(row.queryLines?.map(\.remainingCount) == [1], "\(row.queryLines ?? [])")
        #expect(report.overallStatus.isAttention, "\(report.overallStatus)")

        // Run Verification on the same file asks for the word again.
        try await Controls.verifyAgain(coord)
        let again = try #require(try Controls.report(coord).layers.first { $0.layer == .searchRecheck })
        #expect(again.status.isAttention && again.pageReferences == [0], "\(again.status), \(again.shortDescription)")
    }

    @Test("Search lists no match for a word that is nowhere on the page: the checks report nothing about it",
          .timeLimit(.minutes(5)))
    func absentWordIsNotReported() async throws {
        let coord = try Self.editor()
        try #require(try await Self.search(Self.absent, on: coord) == 0)
        try await Controls.redact(coord)
        let report = try Controls.report(coord)
        let row = try #require(report.layers.first { $0.layer == .searchRecheck })
        #expect(!row.status.isAttention && !row.status.isWarn && !row.status.isFail, "\(row.status), \(row.shortDescription)")
        #expect(!row.couldNotVerify, "\(row.shortDescription)")
    }
}
