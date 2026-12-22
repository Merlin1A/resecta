import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// A scan with another app's hidden text over its picture, where one name
// stands under two headings side by side and the hidden text is written one
// column after the other. Search for the name, apply every row and redact:
// each printed copy must be covered in the file, or the result rows must not
// all read as passed. A pen stroke through one copy is the case where text
// recognition can misread it, so no row of its own is added for it.

@Suite("A name printed twice side by side on a scan with hidden text, searched, applied and exported",
       .serialized, .tags(.coordination))
@MainActor
struct RepeatedNameOnAScanExportTests {

    nonisolated static let name = "Jensen"
    nonisolated static let columns: [(x: CGFloat, lines: [String])] = [
        (72, ["Bill To", "Maria Jensen", "12 Main Street"]),
        (340, ["Ship To", "Maria Jensen", "12 Main Street"]),
    ]
    private nonisolated static let fontSize: CGFloat = 11

    nonisolated enum Pen: String, CaseIterable, CustomTestStringConvertible, Sendable {
        case none = "no pen mark", left = "a pen stroke through the left copy", right = "a pen stroke through the right copy"
        var testDescription: String { rawValue }
    }

    private nonisolated static func baseline(_ line: Int) -> CGFloat { 680 - 15 * CGFloat(line) }

    private nonisolated static func typeset(_ text: String) -> CTLine {
        let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        return CTLineCreateWithAttributedString(CFAttributedStringCreate(
            nil, text as CFString, [kCTFontAttributeName as String: font] as CFDictionary)!)
    }

    private nonisolated static func drawText(in ctx: CGContext) {
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.textMatrix = .identity
        for column in columns {
            for (i, text) in column.lines.enumerated() {
                ctx.textPosition = CGPoint(x: column.x, y: baseline(i))
                CTLineDraw(typeset(text), ctx)
            }
        }
    }

    /// Where the searched name is printed in `column`, in the page's points.
    private nonisolated static func span(_ column: Int) -> (x0: CGFloat, x1: CGFloat) {
        let text = columns[column].lines[1] as NSString, range = text.range(of: name), set = typeset(columns[column].lines[1])
        return (columns[column].x + CTLineGetOffsetForStringIndex(set, range.location, nil),
                columns[column].x + CTLineGetOffsetForStringIndex(set, NSMaxRange(range), nil))
    }

    /// The same in the page's pixels, from its baseline to a small letter's height.
    private static func pixels(_ column: Int) -> PixelArea {
        let at = span(column), scale = CGFloat(GrayPage.wide) / ScannedPage.size.width
        return PixelArea(minX: Int((at.x0 * scale).rounded(.up)), maxX: Int((at.x1 * scale).rounded(.down)),
                         minRow: Int(((ScannedPage.size.height - baseline(1) - 6) * scale).rounded(.up)),
                         maxRow: Int(((ScannedPage.size.height - baseline(1)) * scale).rounded(.down)))
    }

    /// Each is a document of its own: the app starts a new session at each one
    /// it opens, and nothing kept for one page may answer for another.
    private static func document(_ pen: Pen) throws -> PDFDocument {
        DocumentSearcher.startNewInkFitSession()
        let picture = try GrayPage { ctx in
            ctx.scaleBy(x: CGFloat(GrayPage.wide) / ScannedPage.size.width, y: CGFloat(GrayPage.high) / ScannedPage.size.height)
            drawText(in: ctx)
            guard pen != .none else { return }
            let at = span(pen == .left ? 0 : 1)
            ctx.setStrokeColor(gray: 0, alpha: 1)
            ctx.setLineWidth(1)
            ctx.move(to: CGPoint(x: at.x0 + 10, y: baseline(1) - 3))
            ctx.addLine(to: CGPoint(x: at.x0 + 22, y: baseline(1) + 11))
            ctx.strokePath()
        }
        let data = NSMutableData()
        var media = CGRect(origin: .zero, size: ScannedPage.size)
        let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
        let ctx = try #require(CGContext(consumer: consumer, mediaBox: &media, nil))
        ctx.beginPDFPage(nil)
        ctx.draw(try picture.image(), in: media)
        ctx.setTextDrawingMode(.invisible)
        drawText(in: ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        return try #require(PDFDocument(data: data as Data), "the made page opens")
    }

    @Test("Each printed copy is covered in the file, or a check says one is not", .timeLimit(.minutes(5)),
          arguments: Pen.allCases, [true, false])
    func eachCopyIsCovered(pen: Pen, includeOCR: Bool) async throws {
        let document = try Self.document(pen)
        let page = try #require(document.page(at: 0))
        try #require((page.string ?? "").components(separatedBy: Self.name).count == 3, "the hidden text holds both: \(page.string ?? "")")
        let coord = makeLoadedCoordinator(document: document)
        coord.documentState.textLayerStatus = [0: TextLayerDetector.detectTextLayer(page)]
        let session = SearchState()
        session.searchModeType = .text
        session.queryText = Self.name
        session.options = SearchOptions(includeOCR: includeOCR)
        let key = InkTokenCache.key(page: page, cgPage: try #require(page.pageRef), visual: page.bounds(for: .cropBox).size)
        let before = InkTokenCache.shared.value(for: key) != nil
        try await ExportControls.run(session, on: coord)
        let after = InkTokenCache.shared.value(for: key) != nil
        print("KEPT session \(InkFitSession.shared.salt), \(pen), recognition \(includeOCR): before its search \(before ? "yes" : "no"), after it \(after ? "yes" : "no")")
        #expect(!before, "words are kept for this page before its first search")
        #expect(after, "the search keeps the page's words under the key looked up")
        let listed = session.results.map { "\($0.matchedText) [\($0.source)] x \(Int($0.normalizedRect.minX * 612))-\(Int($0.normalizedRect.maxX * 612))" }
        try await ExportControls.apply(session, on: coord) { _ in true }
        // With recognition off, Redact stops and names the page as one Search
        // read only by its hidden text; the person says to go on.
        let state = coord.redactionState
        let asked = RedactStop.namedPages(runs: state.closedSearchRuns, answered: state.redactStopAnswered)
        #expect(asked.isEmpty == includeOCR, "Redact asks first, naming \(asked)")
        state.answerRedactStop(asked)
        let report = try await ExportControls.rowsAfterRedacting(coord)
        let file = try GrayPage(output: try #require(coord.redactionState.outputURL, "the run made a file"))
        let covered = [0, 1].map { file.black(in: Self.pixels($0)) }
        let recheck = try report.row(.searchRecheck)
        #expect(covered == [1, 1], "black over the left and the right copy: \(covered); listed \(listed); \(recheck)")
        #expect(covered == [1, 1] || report.rows.contains { $0.shownWord != "Passed" },
                "a copy is bare and every row reads Passed: \(report.rows)")
    }
}
