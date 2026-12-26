import Testing
import Foundation
import PDFKit
import CoreGraphics
@testable import RedactionEngine

// A page with more than one picture: where recognition read a text on a
// picture does not say where it is on the page. With a box on the page the
// check says so, as a warning. With no box there is nothing the text could be
// inside of, so a picture page reads clean, and the row gains no sentence
// about text outside the boxes: the check did not place that text.

@Suite("OCR Check: a page with no box and untrusted coordinates")
struct OCRCheckPageWithoutABoxTests {

    private static let box = RedactionRegion(
        id: UUID(), normalizedRect: CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9), source: .manual)

    private func ocrCheck(_ doc: PDFDocument, regions: [Int: [RedactionRegion]]) async -> LayerResult {
        await VerificationEngine().runLayer(
            .ocrCheck, outputDocument: SendablePDFDocument(doc),
            sourcePageCount: doc.pageCount, regions: regions, sensitiveTerms: [],
            pipelineMode: .secureRasterization, filterDigests: [],
            perPageModes: Array(repeating: .secureRasterization, count: doc.pageCount))
    }

    /// The control: with a box on page 1 the same file warns that the text
    /// it read there could not be placed. So recognition did read the text.
    private func expectTextIsRead(_ doc: PDFDocument, regions: [Int: [RedactionRegion]]) async {
        let result = await ocrCheck(doc, regions: regions)
        guard case .warn(let message) = result.status else {
            Issue.record("with a box on page 1 the check warns; got \(result.status)")
            return
        }
        #expect(message.hasPrefix("OCR coordinates could not be mapped to page space on page 1"), "got \(message)")
        #expect(result.pageReferences == [0], "got \(String(describing: result.pageReferences))")
    }

    /// Page 1 holds two pictures of a word each, page 2 one blank picture
    /// that fills it: the page of `twoImageJPEGPagePDF` with a page of the
    /// production writer inserted after it. The picture counts are asserted
    /// on the file as it is read back.
    private func twoPicturesThenABlankPicture() async throws -> (PDFDocument, URL) {
        let size = CGSize(width: 612, height: 792)
        let helpers = VerificationEngineTests()
        let (blank, blankURL) = try await helpers.makeImagePDF(
            helpers.renderTextPageImage([], size: size), size: size)
        defer { try? FileManager.default.removeItem(at: blankURL) }
        let joined = try #require(PDFDocument(data: TestFixtures.twoImageJPEGPagePDF(textA: "ALPHA", textB: "BRAVO")))
        joined.insert(try #require(blank.page(at: 0)), at: 1)
        let (doc, url) = try TestFixtures.writeTempPDF(
            try #require(joined.dataRepresentation()), prefix: "no_box_two_pages_")
        try #require(doc.pageCount == 2)
        for (index, count) in [2, 1].enumerated() {
            let page = VerificationEngine.extractPageImages(from: try #require(doc.page(at: index)?.pageRef))
            try #require(page.images.count == count && page.failedDecodeCount == 0,
                         "page \(index + 1) holds \(count); got \(page.images.count)")
        }
        return (doc, url)
    }

    @Test("A page of two pictures with text and no box reads clean")
    func noBoxPageReadsClean() async throws {
        let (doc, url) = try TestFixtures.writeTempPDF(
            TestFixtures.twoImageJPEGPagePDF(textA: "ALPHA", textB: "BRAVO"), prefix: "no_box_")
        defer { try? FileManager.default.removeItem(at: url) }
        await expectTextIsRead(doc, regions: [0: [Self.box]])

        let result = await ocrCheck(doc, regions: [:])
        #expect(result.status == .pass, "got \(result.status)")
        #expect(result.detailDescription.isEmpty, "got \(result.detailDescription)")
    }

    @Test("A page of two pictures with text and no box adds no sentence to a file with a box on another page")
    func noBoxPageBesideABoxedPageAddsNoDetail() async throws {
        let (doc, url) = try await twoPicturesThenABlankPicture()
        defer { try? FileManager.default.removeItem(at: url) }
        await expectTextIsRead(doc, regions: [0: [Self.box], 1: [Self.box]])

        let result = await ocrCheck(doc, regions: [1: [Self.box]])
        #expect(result.status == .pass, "got \(result.status)")
        #expect(result.detailDescription != VerificationEngine.layer2OutsideTextDetail,
                "the text of page 1 was not placed, so nothing is said about where it is")
        #expect(result.detailDescription.isEmpty, "got \(result.detailDescription)")
    }
}
