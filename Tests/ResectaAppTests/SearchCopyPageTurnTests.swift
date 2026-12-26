import Foundation
import PDFKit
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// A page whose turn the file writes with a decimal point is shown unturned. The
// app's search copy shows it the same way. The engine's own cases are in
// `ShownPageCopyTests` and `DecimalPageTurnCopyTests`. On iOS 26.4.1 PDFKit's
// write keeps the page unturned, so there this test holds with or without the
// step that sets the page right.
@Suite("The app's search copy keeps the turn a page is shown with", .tags(.importFlow))
struct SearchCopyPageTurnTests {

    @Test("The copy's page is turned as the open document's", arguments: ["0", "90", "90.0", "180.0", "270.0", "-90.0"])
    func copyIsTurnedAsShown(turn: String) throws {
        let content = "BT /F1 16 Tf 72 700 Td (Reviewed by Marisol Vance) Tj ET"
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

        let document = try #require(PDFDocument(data: Data(body.utf8)))
        let shown = try #require(document.page(at: 0)).rotation
        let source = SendablePDFDocument(document)
        for copy in [DocumentState.makeSearchCopy(of: source), SearchCopy.make(of: source, unlockingWith: DocumentPasswordHolder())] {
            let made = try #require(copy)
            #expect(made.pagesNotRead.isEmpty)
            #expect(made.page(at: 0)?.rotation == shown, "written \(turn), shown \(shown)")
        }
    }
}
