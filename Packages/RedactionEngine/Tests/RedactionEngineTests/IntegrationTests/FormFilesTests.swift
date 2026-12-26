import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// What the export carries of a form today: the page's own content, and
// nothing a form field, an annotation or the document's data holds. Each made
// file says where its page prints nothing and a mark is drawn, and where its
// page prints under a mark, so the file the export writes is held to both.

@Suite("Forms and annotations, as the export carries them", .tags(.security))
struct FormFilesTests {

    @Test("The table names every file, and each file is the one the script made")
    func theTableAndTheFiles() throws {
        #expect(FormFile.all.count == 31)
        for form in FormFile.all {
            let data = try form.data()
            #expect(FormFile.hash(data) == form.sha256, "\(form.file) is not the file the table describes")
        }
    }

    /// PDFKit's answer, not ours: Search reads this text, so a change here is
    /// a change of what Search can list on a typed page.
    @Test("PDFKit's text for the page holds what the page prints and no field's or note's words", arguments: FormFile.all)
    func pageTextHoldsNoFieldValue(_ form: FormFile) throws {
        let document = try #require(PDFDocument(data: try form.data()))
        let text = Self.bare((0..<document.pageCount).compactMap { document.page(at: $0)?.string }.joined())
        for words in form.prints { #expect(text.contains(Self.bare(words)), "\(words) is printed on the page") }
        for words in form.carried { #expect(!text.contains(Self.bare(words)), "\(words) is in the page's text") }
    }

    @Test("The export prints what lies under a mark and nothing the mark draws, and its file holds none of the marks' words",
          arguments: FormFile.all)
    func exportCarriesThePageAlone(_ form: FormFile) async throws {
        let source = try form.data()
        let corner = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.1, y: 0.02, width: 0.2, height: 0.02), source: .manual)
        let made = try #require(PDFDocument(data: source))
        let url = try await TestPipeline.processAndExport(
            source, regions: Dictionary(uniqueKeysWithValues: (0..<made.pageCount).map { ($0, [corner]) }))
        defer { try? FileManager.default.removeItem(at: url) }
        let written = try Data(contentsOf: url), output = try #require(PDFDocument(data: written))
        try #require(output.pageCount == made.pageCount)

        for place in form.clear {
            let dark = try Self.dark(place, of: made, in: output)
            #expect(dark == 0, "\(form.file), page \(place.page + 1): \(dark) dark pixels where the page prints nothing")
        }
        for place in form.inked {
            let dark = try Self.dark(place, of: made, in: output)
            #expect(dark > 0, "\(form.file), page \(place.page + 1): the page's own print is not in the export")
        }

        let text = Self.bare((0..<output.pageCount).compactMap { output.page(at: $0)?.string }.joined())
        for words in form.carried {
            #expect(!text.contains(Self.bare(words)), "\(words) is in the export's text")
            for encoding in [String.Encoding.utf8, .utf16BigEndian, .utf16LittleEndian] {
                let bytes = try #require(words.data(using: encoding))
                #expect(written.range(of: bytes) == nil, "\(words) is in the export's bytes")
            }
        }
        for index in 0..<output.pageCount {
            #expect(output.page(at: index)?.annotations.isEmpty == true, "page \(index + 1) of the export has an annotation")
        }
        let catalog = try #require(output.documentRef?.catalog)
        for key in ["AcroForm", "Names", "OCProperties"] {
            var object: CGPDFObjectRef?
            #expect(!CGPDFDictionaryGetObject(catalog, key, &object), "the export's catalog has \(key)")
        }
    }

    /// The import refuses a script on a field's parent and lets one on the
    /// field's place through, though the two forms look the same.
    @Test("A format script is reported on a parent field and not on a widget", arguments: FormFile.all)
    func scriptOnAParentIsReported(_ form: FormFile) throws {
        let provider = try #require(CGDataProvider(data: try form.data() as CFData))
        let found = ActiveContentScan.firstLocation(in: try #require(CGPDFDocument(provider)))
        #expect(found == (form.refusedAtImport ? .fieldAdditionalAction : nil), "\(form.file)")
    }

    // MARK: - Reading a page

    private static func bare(_ words: String) -> String { words.uppercased().filter { !$0.isWhitespace } }

    /// How many pixels are dark in the export where the source's page has
    /// `place`, two points in from its edges, at one pixel a point.
    private static func dark(_ place: FormFile.Place, of source: PDFDocument, in output: PDFDocument) throws -> Int {
        let from = try #require(source.page(at: place.page)?.pageRef), to = try #require(output.page(at: place.page))
        let size = to.bounds(for: .cropBox).size, wide = Int(size.width.rounded()), high = Int(size.height.rounded())
        var pixels = [UInt8](repeating: 255, count: wide * high)
        try pixels.withUnsafeMutableBytes { raw in
            let ctx = try #require(CGContext(data: raw.baseAddress, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide,
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            ctx.drawPDFPage(try #require(to.pageRef))
        }
        let shown = CGRect(x: 0, y: 0, width: wide, height: high)
        let box = place.box.insetBy(dx: 2, dy: 2)
            .applying(from.getDrawingTransform(.cropBox, rect: shown, rotate: 0, preserveAspectRatio: true))
        try #require(shown.contains(box), "\(place.rect) is on the page")
        var count = 0
        for y in Int(box.minY)..<Int(box.maxY) {
            for x in Int(box.minX)..<Int(box.maxX) where pixels[(high - 1 - y) * wide + x] < 128 { count += 1 }
        }
        return count
    }
}
