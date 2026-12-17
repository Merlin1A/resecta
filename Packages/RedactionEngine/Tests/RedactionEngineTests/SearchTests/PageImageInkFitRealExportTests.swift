import Testing
import Foundation
import PDFKit
import CryptoKit
@testable import RedactionEngine

// The ink fit on a real export. The resource is the first page of the sample
// statement with "Sample" redacted, as the Searchable mode wrote it before the
// app withdrew that mode (150 dpi, run on a Mac host): a picture under an
// invisible fixed-pitch text layer whose selection boxes sit low and to the
// left of the printed words (about 2 pt each way) and miss part of their ink.
// A search on it must box every word's ink, on both legs. The first test pins
// that shape, so the second cannot pass on the selection boxes alone.
//
// Privacy rule (audit-lint M-1): locate/read/report vocabulary.

@Suite("Page-image ink fit on a real export", .tags(.search))
struct PageImageInkFitRealExportTests {

    /// The kept file's SHA-256: a changed file is a different fixture.
    static let keptExportSHA256 = "423a071bbe3732c5f3192f5e44d7d5933b4a0de96a6def4d920cc741df47bc41"

    static func keptExport() throws -> PDFDocument {
        let url = try #require(Bundle.module.url(
            forResource: "sample-statement-searchable-export", withExtension: "pdf", subdirectory: "TestResources"))
        let data = try Data(contentsOf: url)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        try #require(digest == keptExportSHA256, "the kept export is not the file of record: \(digest)")
        return try #require(PDFDocument(data: data))
    }

    /// The statement's first page, whose text is its ink, and its "delia" boxes.
    static func truth() async throws -> (source: PDFDocument, words: [SearchResult]) {
        let statement = try #require(PDFDocument(data: try TestFixtures.sampleStatementPDF()))
        let source = PDFDocument()
        source.insert(try #require(statement.page(at: 0)?.copy() as? PDFPage), at: 0)
        return (source, await PageImageInkFitTests.hits(source, "delia", includeOCR: false))
    }

    @Test("The kept export is a picture under a hidden text layer whose selection boxes sit low and to the left and miss part of each word's ink")
    func keptExportHasTheShape() async throws {
        let export = try Self.keptExport()
        let (_, words) = try await Self.truth()
        #expect(export.pageCount == 1)
        let page = try #require(export.page(at: 0))
        let cgPage = try #require(page.pageRef)
        #expect(DocumentSearcher.carriesHiddenTextOverImage(page, cgPage: cgPage))
        let size = page.bounds(for: .cropBox).size
        let layer = export.findString("delia", withOptions: .caseInsensitive)
            .compactMap { DocumentSearcher().clampedNormalizedRect(for: $0, page: page) }
            .map { PageImageInkFitTests.points($0, size) }
        #expect(words.count == 3, "the first page names Delia three times; got \(words.count)")
        #expect(layer.count == words.count)
        for (index, word) in words.enumerated() {
            let box = PageImageInkFitTests.points(word.normalizedRect, size)
            let outside = try PageImageInkFitTests.inkOutside(page, word: box, boxes: layer)
            let nearest = try #require(layer.min { abs($0.midY - box.midY) + abs($0.midX - box.midX) < abs($1.midY - box.midY) + abs($1.midX - box.midX) })
            #expect(nearest.minY < box.minY - 0.5 && nearest.minX < box.minX - 0.5,
                    "hit \(index + 1): selection box \(nearest) is not low and to the left of the word \(box)")
            #expect(outside.share > 0, "hit \(index + 1): its selection box already holds its ink")
        }
    }

    @Test("Every match on the kept export covers its word's ink, on both legs", arguments: [false, true])
    func everyMatchCoversItsInk(includeOCR: Bool) async throws {
        let export = try Self.keptExport()
        let (_, words) = try await Self.truth()
        let found = await PageImageInkFitTests.hits(export, "delia", includeOCR: includeOCR)
        #expect(words.count == 3, "the first page names Delia three times; got \(words.count)")
        #expect(found.count == words.count, "every word is found on the export; got \(found.count) of \(words.count)")
        let page = try #require(export.page(at: 0))
        let size = page.bounds(for: .cropBox).size
        let boxes = found.map { PageImageInkFitTests.points($0.normalizedRect, size) }
        for (index, word) in words.enumerated() {
            let outside = try PageImageInkFitTests.inkOutside(page, word: PageImageInkFitTests.points(word.normalizedRect, size), boxes: boxes)
            #expect(outside.share == 0,
                    "hit \(index + 1): \(String(format: "%.1f", outside.share * 100))% of its ink lies outside the box, up to \(String(format: "%.2f", outside.reach)) pt")
        }
    }
}
