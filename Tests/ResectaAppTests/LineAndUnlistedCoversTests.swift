import Testing
import Foundation
import PDFKit
import RedactionEngine
@testable import ResectaApp

// A cover of a kind the share confirm used to pass over: a thick line or a
// polyline drawn across a word, or an annotation of a kind no list names.
// The viewer draws it; the export is rebuilt from the page content, which
// draws no annotation, so the word prints. Every kind but the few that
// hide nothing goes through the drawing test, so a 12 pt black line over
// a 12 pt word names its page and a hairline across it does not.

@Suite("Lines and unlisted covers at share")
@MainActor
struct LineAndUnlistedCoversTests {

    /// The cover's rect: over "123-45-6789", which the content stream
    /// prints in 12 pt Helvetica from x 100 to about 168 on the line at 720.
    private static let coverRect = "[94 716 174 732]"

    /// A Form XObject the size of the cover (80 x 16), as an appearance stream.
    private static func appearance(_ ops: String) -> String {
        "<< /Type /XObject /Subtype /Form /BBox [0 0 80 16] /Length \(ops.utf8.count) >>\nstream\n\(ops)\nendstream"
    }

    /// A black stroke `width` points wide along the cover's middle, through
    /// `points` (x in the cover, from 0 to 80).
    private static func stroke(width: Int, through points: [Int] = [0, 80]) -> String {
        let path = points.enumerated().map { "\($1) 8 \($0 == 0 ? "m" : "l")" }.joined(separator: " ")
        return appearance("0 G \(width) w \(path) S")
    }

    /// One page that prints "SSN 123-45-6789" under `annotation` (objects
    /// 1-5; object 6 is `sixth`, the appearance stream).
    private static func coveredPDF(_ annotation: String, sixth: String) -> Data {
        let text = "BT /F1 12 Tf 72 720 Td (SSN 123-45-6789) Tj ET"
        return rawPDF([
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R "
                + "/Resources << /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >> >> "
                + "/Annots [5 0 R] >>",
            "<< /Length \(text.utf8.count) >>\nstream\n\(text)\nendstream",
            annotation,
            sixth,
        ])
    }

    /// A Line across the number, drawn `width` points wide.
    private static func line(width: Int) -> Data {
        coveredPDF("<< /Type /Annot /Subtype /Line /Rect \(coverRect) /L [94 724 174 724] "
                   + "/BS << /W \(width) >> /C [0 0 0] /F 4 /AP << /N 6 0 R >> /P 3 0 R >>",
                   sixth: stroke(width: width))
    }

    /// A PolyLine across the number, drawn 12 points wide through three points.
    static let thickPolyLine = coveredPDF(
        "<< /Type /Annot /Subtype /PolyLine /Rect \(coverRect) /Vertices [94 724 134 724 174 724] "
        + "/BS << /W 12 >> /C [0 0 0] /F 4 /AP << /N 6 0 R >> /P 3 0 R >>",
        sixth: stroke(width: 12, through: [0, 40, 80]))

    /// An annotation of a kind no list names, whose appearance paints black
    /// over the number.
    static let unlistedKind = coveredPDF(
        "<< /Type /Annot /Subtype /Scribble /Rect \(coverRect) /F 4 /AP << /N 6 0 R >> /P 3 0 R >>",
        sixth: appearance("0 g 0 0 80 16 re f"))

    /// A link over the number, with no border.
    static let link = coveredPDF(
        "<< /Type /Annot /Subtype /Link /Rect \(coverRect) /Border [0 0 0] "
        + "/A << /S /URI /URI (https://example.com) >> /P 3 0 R >>",
        sixth: "<< >>")

    private func document(_ data: Data, subtype: String) throws -> PDFDocument {
        let document = try #require(PDFDocument(data: data))
        let page = try #require(document.page(at: 0))
        // Guard against a vacuous pass: the text must read and the
        // annotation must be there, of the kind the case names.
        try #require((page.string ?? "").contains("123-45-6789"), "the fixture's text layer")
        try #require(page.annotations.count == 1, "the fixture's annotation")
        try #require(page.annotations.first?.type == subtype, "the fixture's annotation kind")
        return document
    }

    @Test("A 12 pt black line drawn across a word names its page at share; a hairline across it does not")
    func thickLineNamedHairlineNot() throws {
        #expect(ConcealingAnnotations.pages(in: try document(Self.line(width: 12), subtype: "Line"), regions: [:]) == [0],
                "a 12 pt line hides the word")
        #expect(ConcealingAnnotations.pages(in: try document(Self.line(width: 1), subtype: "Line"), regions: [:]).isEmpty,
                "a hairline leaves the word readable")
    }

    @Test("A 12 pt black polyline drawn across a word names its page at share")
    func thickPolyLineNamed() throws {
        #expect(ConcealingAnnotations.pages(in: try document(Self.thickPolyLine, subtype: "PolyLine"), regions: [:]) == [0])
    }

    @Test("An annotation of a kind no list names, drawn opaque over a word, names its page at share")
    func unlistedKindDrawnOpaqueNamed() throws {
        #expect(ConcealingAnnotations.pages(in: try document(Self.unlistedKind, subtype: "Scribble"), regions: [:]) == [0])
    }

    @Test("A link over a word does not name its page at share")
    func linkNotNamed() throws {
        #expect(ConcealingAnnotations.pages(in: try document(Self.link, subtype: "Link"), regions: [:]).isEmpty)
    }

    @Test("A redaction box over the line's word leaves the page unnamed")
    func lineUnderABoxNotNamed() throws {
        let document = try document(Self.line(width: 12), subtype: "Line")
        // The cover's rect on the 612 x 792 page, with a margin.
        let box = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 90.0 / 612, y: 712.0 / 792,
                                                                     width: 90.0 / 612, height: 24.0 / 792),
                                  source: .manual)
        #expect(ConcealingAnnotations.pages(in: document, regions: [0: [box]]).isEmpty)
    }

    // MARK: - Helpers

    /// Objects numbered from 1 in order, a valid cross-reference table.
    private static func rawPDF(_ objects: [String]) -> Data {
        var body = "%PDF-1.7\n"
        var offsets: [Int] = []
        for (index, content) in objects.enumerated() {
            offsets.append(body.utf8.count)
            body += "\(index + 1) 0 obj\n\(content)\nendobj\n"
        }
        let xrefOffset = body.utf8.count
        body += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets {
            body += String(format: "%010d 00000 n \n", offset)
        }
        body += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xrefOffset)\n%%EOF\n"
        return Data(body.utf8)
    }
}
