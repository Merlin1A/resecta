import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// A word the person typed that Search listed no match for, while the page
// prints it: the page's stored text spells the word another way than its
// print does. Search reads the stored text and lists nothing; the export is
// a picture of the page and still shows the word. Each run here is the app's
// own Redact, and the finished file is read by the checks.

@Suite("A typed search that listed nothing, and the export", .serialized, .tags(.coordination))
@MainActor
struct SearchThatListedNothingRunTests {

    typealias Controls = ExportControls

    /// The word printed on the page, and how the page's text spells it.
    static let printed = "Dunmore"
    static let stored = "Dunnore"
    /// A word on no page, printed or stored.
    static let absent = "Quillfeather"

    /// One page of plain print in Helvetica. The second line's name is drawn
    /// from a font whose text map reads the letter m as n; every other
    /// letter reads as itself.
    static func page() throws -> PDFDocument {
        let content = """
        BT /F1 20 Tf 72 680 Td (Statement prepared for the review board) Tj ET
        BT /F2 26 Tf 72 620 Td (\(printed)) Tj ET
        BT /F1 20 Tf 72 560 Td (Account holder Marisol, second quarter) Tj ET
        BT /F1 20 Tf 72 500 Td (All amounts are given in whole dollars) Tj ET
        """
        let map = """
        /CIDInit /ProcSet findresource begin 12 dict begin begincmap
        /CMapName /Shifted def /CMapType 2 def
        1 begincodespacerange <00> <FF> endcodespacerange
        2 beginbfrange <20> <6C> <0020> <6E> <7E> <006E> endbfrange
        1 beginbfchar <6D> <006E> endbfchar
        endcmap CMapName currentdict /CMap defineresource pop end end
        """
        let font = "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R "
                + "/Resources << /Font << /F1 5 0 R /F2 6 0 R >> >> >>",
            "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream",
            "\(font) >>",
            "\(font) /ToUnicode 7 0 R >>",
            "<< /Length \(map.utf8.count) >>\nstream\n\(map)\nendstream",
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
        try #require(text.contains(Self.stored) && !text.contains(Self.printed),
                     "the page's text spells the word another way: \(text)")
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
