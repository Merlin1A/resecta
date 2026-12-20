import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

/// The search copy is read from the bytes the open document was read from
/// (`SearchCopySource.bytes`), never written from the open document, and is
/// refused when those bytes do not open as the open document's pages.
@Suite("The search copy is read from the open document's bytes", .tags(.search))
struct SearchCopyMakerTests {

    static func pdf(_ lines: [String]) -> Data {
        let data = NSMutableData()
        var box = BoxedTextAndInkGrowthTests.mediaBox
        let ctx = CGContext(consumer: CGDataConsumer(data: data as CFMutableData)!, mediaBox: &box, nil)!
        for line in lines {
            ctx.beginPDFPage(nil)
            BoxedTextAndInkGrowthTests.drawText(ctx, line, at: CGPoint(x: 72, y: 700))
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }

    static func source(document lines: [String], bytes: Data) throws -> SearchCopySource {
        let document = try #require(PDFDocument(data: pdf(lines)))
        return SearchCopySource(document: SendablePDFDocument(document), bytes: bytes)
    }

    @Test("The copy holds the text of the bytes it is given, not a write of the open document")
    func copyIsReadFromTheBytes() throws {
        let source = try Self.source(document: ["ALPHA ROW ON THE OPEN DOCUMENT"], bytes: Self.pdf(["BRAVO ROW IN THE BYTES"]))
        let copy = try #require(SearchCopyMaker.copy(of: source))
        let text = copy.page(at: 0)?.string ?? ""
        #expect(text.contains("BRAVO"), "the copy reads: \(text)")
        #expect(!text.contains("ALPHA"))
        #expect(copy !== source.document.document)
    }

    @Test("Bytes with another page count give no copy")
    func otherPageCountGivesNoCopy() throws {
        let source = try Self.source(document: ["ONE PAGE"], bytes: Self.pdf(["FIRST OF TWO", "SECOND OF TWO"]))
        #expect(source.pageCount == 1)
        #expect(SearchCopyMaker.copy(of: source) == nil)
    }

    @Test("Bytes that do not open give no copy")
    func unreadableBytesGiveNoCopy() throws {
        let source = try Self.source(document: ["ONE PAGE"], bytes: Data("not a PDF".utf8))
        #expect(SearchCopyMaker.copy(of: source) == nil)
    }
}
