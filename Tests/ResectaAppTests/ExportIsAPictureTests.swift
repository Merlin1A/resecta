import Testing
import Foundation
import PDFKit
@testable import ResectaApp
import RedactionEngine

// The finished file, read as a person's other apps would read it: every page
// is a picture, and no page holds text. The run is the app's own, from an
// opened document to the file it registers, with every setting as it comes.
// Nothing here names a mode or asks the run what it did.

@Suite("Every export is a picture with no text", .serialized)
@MainActor
struct ExportIsAPictureTests {

    @Test("The finished file of a run over a page with text is a picture on every page",
          .timeLimit(.minutes(3)))
    func finishedFileIsAPicture() async throws {
        let coord = try DriftedScanPage.coordinator()
        let region = DriftedScanPage.hand(
            DriftedScanPage.inkRect(line: 5, phrase: "Marisol", through: "Vance-Oduya"))
        coord.redactionState.addRegion(region, page: 0, undoManager: nil)
        coord.runFullPipeline(documentOverride: nil)
        let run = try #require(coord.documentState.activePipelineTask, "the run started")
        await run.value
        guard case .verified = coord.documentState.phase else {
            Issue.record("the run did not end verified: \(coord.documentState.phaseKind)")
            return
        }
        let source = try #require(coord.documentState.sourceDocument)
        #expect(source.page(at: 0)?.string?.contains("Marisol") == true, "the source page holds text")
        let url = try #require(coord.redactionState.outputURL, "the run registered its output")
        let output = try #require(PDFDocument(url: url), "the output opens")
        try Self.expectPictureOnly(output, source: source)
    }

    /// A written file against its source: as many pages, and each has no text
    /// to select, no Tj, TJ, ' or " in its own content, no Font resource, and
    /// only image XObjects, at least one.
    static func expectPictureOnly(_ output: PDFDocument, source: PDFDocument) throws {
        #expect(output.pageCount == source.pageCount)
        for index in 0..<output.pageCount {
            let page = try #require(output.page(at: index))
            #expect(page.string?.isEmpty ?? true, "page \(index + 1) has text to select")
            let cgPage = try #require(page.pageRef)
            #expect(try Self.textShowingOperators(cgPage) == 0, "page \(index + 1) shows text")
            let resources = Self.resources(cgPage)
            #expect(resources.fonts == 0, "page \(index + 1) carries a font")
            #expect(resources.nonImageXObjects == 0, "page \(index + 1) draws something other than a picture")
            #expect(resources.imageXObjects >= 1, "page \(index + 1) draws its picture")
        }
    }

    /// The text-showing operators (Tj, TJ, ' and ") in a page's own content.
    private static func textShowingOperators(_ page: CGPDFPage) throws -> Int {
        let table = try #require(CGPDFOperatorTableCreate())
        defer { CGPDFOperatorTableRelease(table) }
        let bump: CGPDFOperatorCallback = { _, info in
            info?.assumingMemoryBound(to: Int.self).pointee += 1
        }
        for name in ["Tj", "TJ", "'", "\""] { CGPDFOperatorTableSetCallback(table, name, bump) }
        let stream = CGPDFContentStreamCreateWithPage(page)
        defer { CGPDFContentStreamRelease(stream) }
        var count = 0
        let scanned = withUnsafeMutablePointer(to: &count) { pointer -> Bool in
            let scanner = CGPDFScannerCreate(stream, table, pointer)
            defer { CGPDFScannerRelease(scanner) }
            return CGPDFScannerScan(scanner)
        }
        try #require(scanned, "the page's content scans")
        return count
    }

    /// Counts in a page's resources: font entries, and XObjects by subtype.
    private static func resources(_ page: CGPDFPage) -> (fonts: Int, imageXObjects: Int, nonImageXObjects: Int) {
        var fonts = 0, images = 0, others = 0
        guard let pageDict = page.dictionary else { return (0, 0, 0) }
        var resources: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(pageDict, "Resources", &resources), let resources else { return (0, 0, 0) }
        var fontDict: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(resources, "Font", &fontDict), let fontDict {
            fonts = CGPDFDictionaryGetCount(fontDict)
        }
        var xObjects: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(resources, "XObject", &xObjects), let xObjects {
            CGPDFDictionaryApplyBlock(xObjects, { _, object, _ in
                var stream: CGPDFStreamRef?
                var subtype: UnsafePointer<CChar>?
                if CGPDFObjectGetValue(object, .stream, &stream), let stream,
                   let dict = CGPDFStreamGetDictionary(stream),
                   CGPDFDictionaryGetName(dict, "Subtype", &subtype), let subtype,
                   String(cString: subtype) == "Image" {
                    images += 1
                } else {
                    others += 1
                }
                return true
            }, nil)
        }
        return (fonts, images, others)
    }
}
