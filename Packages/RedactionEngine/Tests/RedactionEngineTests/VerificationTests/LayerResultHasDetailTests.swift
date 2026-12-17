import Testing
import Foundation
import PDFKit
import CoreGraphics
@testable import RedactionEngine

// `LayerResult.hasDetail` — the consumer's seam for the expanded row — and
// the layer template's detail line: a check that has nothing to add to
// its short line emits an EMPTY detail (pass / warn / info / attention /
// fail, and the Layer 7 boundary promotion, whose short line carries the
// count); the skipped arm keeps its sentence (it adds the why); a PASS
// whose check read something and reports nothing (Layer 5's fixed writer
// fields, Layer 2's outside-region text) carries one detail sentence
// behind the generic short line. The app never string-sniffs engine copy.

@Suite("LayerResult.hasDetail and the template's detail line")
struct LayerResultHasDetailTests {

    private enum TestError: Error { case failed }

    private func run(
        _ index: Int, _ doc: PDFDocument, mode: PipelineMode,
        modes: [PipelineMode]? = nil, digests: [PageFilterDigest?]? = nil,
        terms: [String] = [], manualRegionsWithoutText: Int = 0
    ) async -> LayerResult {
        let n = doc.pageCount
        let engine = VerificationEngine()
        return await engine.runLayer(
            engine.layers(for: mode)[index], outputDocument: SendablePDFDocument(doc),
            sourcePageCount: n, regions: [:],
            sensitiveTerms: terms.map { SensitiveTerm(text: $0) },
            pipelineMode: mode,
            filterDigests: digests ?? Array(repeating: nil, count: n),
            perPageModes: modes ?? Array(repeating: mode, count: n),
            manualRegionsWithoutText: manualRegionsWithoutText)
    }

    /// `pageCount` empty pages (CGContext-written, no text layer).
    private func blankPDF(pageCount: Int) throws -> (PDFDocument, URL) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("has_detail_blank_\(UUID().uuidString).pdf")
        var box = CGRect(x: 0, y: 0, width: 200, height: 300)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw TestError.failed
        }
        for _ in 0..<pageCount {
            ctx.beginPDFPage(nil)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        guard let doc = PDFDocument(url: url) else { throw TestError.failed }
        return (doc, url)
    }

    @Test("hasDetail mirrors the detail's emptiness", arguments: ["", " ", "x"])
    func hasDetailMirrorsDetailDescriptionEmptiness(detail: String) {
        let r = LayerResult(name: "L", symbolName: "s", status: .pass,
                            shortDescription: "", detailDescription: detail,
                            pageReferences: nil, durationSeconds: 0)
        #expect(r.hasDetail == !detail.isEmpty)
    }

    @Test("PASS: no detail beyond the short line")
    func passDetailIsEmpty() async throws {
        let (doc, url) = try TestFixtures.writeTempPDF(TestFixtures.blankPage(), prefix: "hd_pass_")
        defer { try? FileManager.default.removeItem(at: url) }
        let r = await run(0, doc, mode: .secureRasterization)
        #expect(r.status == .pass, "got \(r.status)")
        #expect(r.shortDescription == "No issues found.")
        #expect(r.detailDescription == "", "got: \(r.detailDescription)")
        #expect(r.hasDetail == false)
    }

    @Test("WARN: the short line is the note; no restating detail")
    func warnDetailIsEmpty() async throws {
        let (doc, url) = try TestFixtures.writeTempPDF(TestFixtures.withCatalogKey("URI"), prefix: "hd_warn_")
        defer { try? FileManager.default.removeItem(at: url) }
        let r = await run(3, doc, mode: .secureRasterization)
        #expect(r.status.isWarn, "got \(r.status)")
        #expect(r.detailDescription == "", "got: \(r.detailDescription)")
        #expect(r.hasDetail == false)
    }

    @Test("NOT APPLICABLE: the short line is the reason; no restating detail")
    func notApplicableDetailIsEmpty() async throws {
        let (doc, url) = try TestFixtures.writeTempPDF(TestFixtures.blankPage(), prefix: "hd_info_")
        defer { try? FileManager.default.removeItem(at: url) }
        // Layer 3 with no sensitive terms → NOT APPLICABLE.
        let r = await run(2, doc, mode: .secureRasterization, terms: [])
        #expect(r.status.isNotApplicable, "got \(r.status)")
        #expect(r.detailDescription == "", "got: \(r.detailDescription)")
        #expect(r.hasDetail == false)
    }

    @Test("ATTENTION: the short line names the text that remains; no restating detail")
    func attentionDetailIsEmpty() async throws {
        let (doc, url) = try TestFixtures.writeTempPDF(
            TestFixtures.withSensitiveTermInTextStream(term: "Acme"), prefix: "hd_attention_")
        defer { try? FileManager.default.removeItem(at: url) }
        let r = await run(2, doc, mode: .secureRasterization, terms: ["acme"])
        #expect(r.status.isAttention, "got \(r.status)")
        #expect(r.detailDescription == "", "got: \(r.detailDescription)")
        #expect(r.hasDetail == false)
    }

    @Test("FAIL: the short line names the issue; no restating detail")
    func failDetailIsEmpty() async throws {
        // A text layer on a rasterized page: Layer 1 fails the selectable text.
        let (doc, url) = try TestFixtures.writeTempPDF(
            TestFixtures.textLayerPDF(text: "Hello World"), prefix: "hd_fail_")
        defer { try? FileManager.default.removeItem(at: url) }
        let r = await run(0, doc, mode: .secureRasterization)
        #expect(r.status.isFail, "got \(r.status)")
        #expect(r.detailDescription == "", "got: \(r.detailDescription)")
        #expect(r.hasDetail == false)
    }

    @Test("PASS with detail: Layer 5's fixed writer fields keep the generic short line and add one sentence")
    func layer5FixedFieldsPassCarriesDetail() async throws {
        let (doc, url) = try TestFixtures.writeTempPDF(
            TestFixtures.writerShapedMetadata(
                infoDictBody: "/Producer (\(PDFStreamReconstructor.fixedProducerValue))"),
            prefix: "hd_pass_detail_")
        defer { try? FileManager.default.removeItem(at: url) }
        let r = await run(4, doc, mode: .secureRasterization)
        #expect(r.status == .pass, "got \(r.status)")
        #expect(r.shortDescription == "No issues found.")
        #expect(r.detailDescription == VerificationEngine.layer5FixedFieldsDetail,
                "got: \(r.detailDescription)")
        #expect(r.hasDetail == true)
        #expect(r.pageReferences == nil)
    }

    @Test("SKIPPED keeps its generic sentence — it adds the why")
    func skippedKeepsItsGenericDetailSentence() async throws {
        let (doc, url) = try blankPDF(pageCount: 2)
        defer { try? FileManager.default.removeItem(at: url) }
        // Box Fill with no record of the run → skipped.
        let boxFill = try #require(VerificationEngine().layers(for: .secureRasterization).firstIndex(of: .boxFill))
        let r = await run(boxFill, doc, mode: .secureRasterization)
        #expect(r.layer == .boxFill)
        #expect(r.status == .skipped, "got \(r.status)")
        #expect(r.shortDescription == "Skipped.")
        #expect(r.detailDescription == "Box Fill was not applicable for this pipeline mode.",
                "got: \(r.detailDescription)")
        #expect(r.hasDetail == true)
    }

    @Test("Layer 7's boundary promotion: the short line carries the count; no detail")
    func layer7BoundaryCharacterPromotionDetailIsEmpty() async throws {
        let (doc, url) = try blankPDF(pageCount: 1)
        defer { try? FileManager.default.removeItem(at: url) }
        // A digest whose counts match the empty output page and that
        // records one character near a redaction boundary: the count check
        // passes and is promoted to INFO.
        let digest = PageFilterDigest(
            pageIndex: 0, extractedCount: 0, excludedCount: 0, survivingCount: 0,
            boundaryCharacters: [BoundaryCharacterInfo()])
        let r = await run(6, doc, mode: .searchableRedaction, digests: [digest])
        #expect(r.status.isInfo, "got \(r.status)")
        #expect(r.shortDescription == "1 character near redaction boundaries.",
                "got: \(r.shortDescription)")
        #expect(r.detailDescription == "", "got: \(r.detailDescription)")
        #expect(r.hasDetail == false)
    }

    // MARK: - Layer 3: manual regions on pages with no text layer

    static let oneManualRegionDetail = "No term was captured from 1 manual region: it covers the whole page, or its page has no text layer."
    static let manyManualRegionsDetail = "No term was captured from 3 manual regions: each covers the whole page, or its page has no text layer."

    @Test("Layer 3 NOT APPLICABLE (no terms) with manual regions on pages with no text layer carries the one detail sentence")
    func layer3InfoCarriesManualRegionsDetail() async throws {
        let (doc, url) = try TestFixtures.writeTempPDF(TestFixtures.blankPage(), prefix: "hd_l3_manual_info_")
        defer { try? FileManager.default.removeItem(at: url) }
        let r = await run(2, doc, mode: .secureRasterization, terms: [], manualRegionsWithoutText: 3)
        #expect(r.status.isNotApplicable, "got \(r.status)")
        #expect(r.shortDescription == "No sensitive terms were provided — string search did not run.")
        #expect(r.detailDescription == Self.manyManualRegionsDetail, "got: \(r.detailDescription)")
        #expect(r.hasDetail)
    }

    @Test("Layer 3 PASS with a manual region on a page with no text layer keeps the generic short line and adds the sentence")
    func layer3PassCarriesManualRegionsDetail() async throws {
        let (doc, url) = try TestFixtures.writeTempPDF(TestFixtures.blankPage(), prefix: "hd_l3_manual_pass_")
        defer { try? FileManager.default.removeItem(at: url) }
        let r = await run(2, doc, mode: .secureRasterization, terms: ["Delia Hartwell"], manualRegionsWithoutText: 1)
        #expect(r.status == .pass, "got \(r.status)")
        #expect(r.shortDescription == "No issues found.")
        #expect(r.detailDescription == Self.oneManualRegionDetail, "got: \(r.detailDescription)")
        #expect(r.hasDetail)
    }

    @Test("Layer 3 ATTENTION never carries the manual-region sentence; a count of zero adds nothing")
    func layer3AttentionAndZeroCountCarryNoManualDetail() async throws {
        let (doc, url) = try TestFixtures.writeTempPDF(
            TestFixtures.withSensitiveTermInTextStream(term: "Acme"), prefix: "hd_l3_manual_attention_")
        defer { try? FileManager.default.removeItem(at: url) }
        let attention = await run(2, doc, mode: .secureRasterization, terms: ["acme"], manualRegionsWithoutText: 2)
        #expect(attention.status.isAttention, "got \(attention.status)")
        #expect(attention.detailDescription == "", "got: \(attention.detailDescription)")
        let (blank, blankURL) = try TestFixtures.writeTempPDF(TestFixtures.blankPage(), prefix: "hd_l3_manual_zero_")
        defer { try? FileManager.default.removeItem(at: blankURL) }
        let zero = await run(2, blank, mode: .secureRasterization, terms: ["Delia Hartwell"], manualRegionsWithoutText: 0)
        #expect(zero.status == .pass, "got \(zero.status)")
        #expect(zero.detailDescription == "", "got: \(zero.detailDescription)")
    }

    @Test("The orchestrator threads the manual-region count to Layer 3's row and nowhere else")
    func orchestratorThreadsTheManualRegionCount() async throws {
        let (doc, url) = try TestFixtures.writeTempPDF(TestFixtures.blankPage(), prefix: "hd_l3_manual_orch_")
        defer { try? FileManager.default.removeItem(at: url) }
        let report = try await VerificationOrchestrator().run(
            outputDocument: SendablePDFDocument(doc), sourcePageCount: 1, regions: [:],
            sensitiveTerms: [], pipelineMode: .secureRasterization,
            filterDigests: [nil], perPageModes: [.secureRasterization], perPageFallbackReasons: [nil],
            appliedSearches: [], manualRegionsWithoutText: 1,
            provisionLayerDocuments: { _ in nil }, events: { _ in })
        let l3 = try #require(report.layers.first { $0.layer == .binaryStringSearch })
        #expect(l3.detailDescription == Self.oneManualRegionDetail, "got: \(l3.detailDescription)")
        for row in report.layers where row.layer != .binaryStringSearch {
            #expect(!row.detailDescription.contains("manual region"), "\(row.name): \(row.detailDescription)")
        }
    }
}
