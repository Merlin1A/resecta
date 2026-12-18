import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// The hidden text's alphabet on real exports: each alphabet page is exported
// through the production page loop and read back. A page that stays
// Searchable has only accepted fonts, holds exactly its written runs (folded,
// with nothing the hidden text never holds), carries its count of runs left
// out, and passes Character Count and Character Lineage. A page the alphabet
// rule leaves with no word is a picture with its reason and its count; a page
// whose every word is under a box stays Searchable with an empty hidden text,
// as before; the right-to-left control is a picture, as before. All text is
// invented.

@Suite("The hidden text's alphabet on exports", .serialized)
struct HiddenTextAlphabetExportTests {

    static let pages = TestFixtures.hiddenTextAlphabetPages

    @Test("The alphabet pages are thirteen")
    func pageCount() {
        #expect(Self.pages.count == 13)
    }

    // MARK: - Helpers

    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).map(String.init)
    }

    /// The page's one result from the rasterizer, as the production loop
    /// takes it: its output carries the count of runs left out.
    static func rasterized(_ data: Data, regions: [RedactionRegion]) async throws -> RasterizeResult {
        let doc = try #require(PDFDocument(data: data))
        let page = try #require(doc.page(at: 0))
        let pageData = PDFPageData(
            page: page, pageIndex: 0, regions: regions,
            fillColor: .black, targetDPI: 150, pipelineMode: .searchableRedaction,
            rotation: page.rotation, hasHiddenOCG: false,
            cropBoxBounds: page.bounds(for: .cropBox), cgPage: page.pageRef,
            hasText: true)
        return try await PageRasterizer().rasterize(pageData, dpiCap: 300)
    }

    // MARK: - Break marks, gone from the hidden text itself

    @Test("The object mark between two words is never written, and the words on either side stay two")
    func objectMarkBetweenWords() async throws {
        let data = TestFixtures.joinedGlyphPDF(lines: ["Before\u{FFFC}after", "Report summary"], wordGaps: true)
        let run = try await TestPipeline.productionRun(data, mode: .searchableRedaction, regions: [0: []])
        defer { try? FileManager.default.removeItem(at: run.url) }
        #expect(run.outcome.perPageModes == [.searchableRedaction], "\(run.outcome.perPageFallbackReasons)")
        let written = try #require(try await Self.rasterized(data, regions: []).pageOutput.textLayerEntries)
        #expect(!written.contains { $0.character.unicodeScalars.contains(NeverWrittenCharacters.objectMark) })
        let text = try #require(PDFDocument(url: run.url)?.page(at: 0)?.string)
        #expect(Self.words(text).sorted() == ["Before", "Report", "after", "summary"], "the hidden text reads \(text.debugDescription)")
    }

    // MARK: - A line in more than one face, through the whole export

    @Test("A page written in more than one face passes the metadata rewrite, the file identifier and every check")
    func multiFaceWholeExport() async throws {
        let line = "Report \u{0395}\u{03BB}\u{03BB}\u{03AC}\u{03B4}\u{03B1} \u{041C}\u{043E}\u{0441}\u{043A}\u{0432}\u{0430} na\u{00EF}ve"
        let data = TestFixtures.textPagesPDF([line])
        let run = try await TestPipeline.productionRun(data, mode: .searchableRedaction, regions: [0: []])
        defer { try? FileManager.default.removeItem(at: run.url) }
        #expect(run.outcome.perPageModes == [.searchableRedaction], "\(run.outcome.perPageFallbackReasons)")
        let bytes = try Data(contentsOf: run.url)

        // The line is drawn in more than one face.
        let output = try #require(PDFDocument(url: run.url))
        let page = try #require(output.page(at: 0))
        let faces = Set(HiddenTextFonts.names.filter { name in
            bytes.range(of: Data("+\(name) ".utf8)) != nil || bytes.range(of: Data("+\(name)\n".utf8)) != nil
                || bytes.range(of: Data("+\(name)/".utf8)) != nil
        })
        #expect(faces.count >= 2, "faces written: \(faces.sorted())")

        // The metadata rewrite: the fixed producer and dates.
        let info = try #require(output.documentAttributes)
        #expect((info[PDFDocumentAttribute.producerAttribute] as? String)?
            .trimmingCharacters(in: .whitespaces) == PDFStreamReconstructor.fixedProducerValue, "\(info)")
        #expect(bytes.range(of: Data("(\(PDFStreamReconstructor.fixedDateValue))".utf8)) != nil, "the fixed date")

        // The file identifier, read back from the file's tail by our own reader.
        let tailStart = max(bytes.startIndex, bytes.endIndex - PDFFileIdentifier.tailWindowLength)
        let location = try #require(PDFFileIdentifier.locate(in: bytes[tailStart...]), "/ID is in the tail the reader reads")
        let expected = PDFFileIdentifier.hexPayload(
            for: PDFFileIdentifier.identifier(from: PDFFileIdentifier.digest(of: bytes, zeroing: location)))
        #expect(Data(String(decoding: bytes[location.first], as: UTF8.self).lowercased().utf8) == expected)
        #expect(Data(String(decoding: bytes[location.second], as: UTF8.self).lowercased().utf8) == expected)

        // Every check of a Searchable export.
        let engine = VerificationEngine()
        let source = try #require(PDFDocument(data: data))
        var results: [LayerResult] = []
        for layer in engine.layers(for: .searchableRedaction) {
            results.append(await engine.runLayer(
                layer, outputDocument: SendablePDFDocument(output), sourcePageCount: 1,
                regions: [0: []], sensitiveTerms: [], pipelineMode: .searchableRedaction,
                filterDigests: run.outcome.filterDigests, perPageModes: run.outcome.perPageModes,
                sourceDocument: SendablePDFDocument(source)))
        }
        #expect(!results.isEmpty)
        for result in results {
            #expect(!result.status.isFail, "\(result.name): \(result.status)")
        }
        print("MULTIFACE layers:", results.map { "\($0.name)=\($0.status)" }.joined(separator: "; "))
        #expect(page.string?.contains("Report") == true)
    }

    // MARK: - An emoji draws no image in the hidden text

    /// The image objects of a file that are not another image's soft mask.
    static func imageCount(_ url: URL) throws -> Int {
        let bytes = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        let images = bytes.components(separatedBy: "/Subtype /Image").count - 1
        let masks = bytes.components(separatedBy: "/SMask ").count - 1
        return images - masks
    }

    @Test("A page with emoji draws as many images Searchable as Secure")
    func emojiDrawsNoImage() async throws {
        let page = try #require(Self.pages.first { $0.name.hasPrefix("emoji") })
        let searchable = try await TestPipeline.productionRun(page.data, mode: .searchableRedaction, regions: [0: []])
        defer { try? FileManager.default.removeItem(at: searchable.url) }
        let secure = try await TestPipeline.productionRun(page.data, mode: .secureRasterization, regions: [0: []])
        defer { try? FileManager.default.removeItem(at: secure.url) }
        #expect(searchable.outcome.perPageModes == [.searchableRedaction])
        let counts = (try Self.imageCount(searchable.url), try Self.imageCount(secure.url))
        #expect(counts.1 >= 1, "the Secure page is one image")
        #expect(counts.0 == counts.1, "Searchable \(counts.0) images, Secure \(counts.1)")
    }
}
