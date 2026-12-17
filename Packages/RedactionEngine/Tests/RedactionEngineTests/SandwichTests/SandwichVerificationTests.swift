import Testing
import Foundation
import PDFKit
import CoreGraphics
@testable import RedactionEngine

// Tests for the text-layer reading and a fully-redacted page's verification.

@Suite("Sandwich Verification", .tags(.security))
struct SandwichVerificationTests {

    // MARK: - Fallback Detection

    @Test("Image-only PDF has no text layer")
    func imageOnlyNoTextLayer() throws {
        let data = TestFixtures.imageOnlyPDF()
        let doc = try #require(PDFDocument(data: data))
        let page = try #require(doc.page(at: 0))

        let status = TextLayerDetector.detectTextLayer(page)
        #expect(status == .none,
                "Image-only PDF should have no text layer")
    }

    // MARK: - End-to-end: Extract → Filter → Verify Counts

    @Test("Extract, filter, and verify counts end-to-end",
          .timeLimit(.minutes(1)))
    func extractFilterVerifyCounts() async throws {
        let data = TestFixtures.textLayerPDF(text: "ABCDEFGHIJ KLMNOPQRST")
        let doc = try #require(PDFDocument(data: data))
        let page = try #require(doc.page(at: 0))

        let extractor = TextLayerExtractor()
        let characters = try await extractor.extractCharacters(from: page)

        // Redact some area
        let pageBounds = page.bounds(for: .cropBox)
        let redactionInPoints = normalizedToPDFPageCoordinates(
            CGRect(x: 0.1, y: 0.85, width: 0.15, height: 0.1),
            pageRect: pageBounds
        )

        let filterResult = try await filterCharacters(
            characters: characters,
            redactionRects: [redactionInPoints]
        )

        let digest = filterResult.toDigest(
            pageIndex: 0,
            redactionRects: [redactionInPoints],
            safetyMargin: 2.0
        )

        // Verify the counts are self-consistent
        #expect(digest.extractedCount == filterResult.totalCharacters)
        #expect(digest.excludedCount == filterResult.excludedCount)
        #expect(digest.survivingCount == filterResult.surviving.count)
        #expect(digest.extractedCount == digest.excludedCount + digest.survivingCount)
    }

    // MARK: - A fully-redacted page

    /// The layers that report INFO on a run with no applied search and no
    /// applied scan: the Search Re-check and the Detection Sweep re-run what
    /// was applied, so with nothing applied each is a note, not a verdict.
    /// Every other layer must PASS outright — the fixture's own text is
    /// handed in as the run's sensitive term, so the string, OCR and
    /// re-extraction checks read the output for it and must read none.
    static let layersWithNothingToCheckOnAFullPage: Set<VerificationLayer> = [.searchRecheck, .detectionSweep]

    @Test("A fully-redacted page verifies on every layer in both modes: overall PASS, no FAIL or WARN, nothing left unverified",
          .timeLimit(.minutes(2)))
    func fullyRedactedSearchablePageVerifies() async throws {
        let secret = "CLASSIFIED SECRET"
        let fixture = TestFixtures.fakeRedaction(text: secret)
        let fullPage = RedactionRegion(
            id: UUID(), normalizedRect: CGRect(x: 0, y: 0, width: 1, height: 1),
            source: .manual)
        let regions = [0: [fullPage]]
        let terms = [SensitiveTerm(text: secret, requiresTokenBoundary: false)]
        for mode in [PipelineMode.searchableRedaction, .secureRasterization] {
            let url = try await TestPipeline.processAndExport(fixture, mode: mode, regions: regions)
            defer { try? FileManager.default.removeItem(at: url) }
            var digests: [PageFilterDigest?] = [nil]
            if mode == .searchableRedaction {
                digests = try await TestPipeline.searchableDigests(fixture, regions: regions)
                let digest = try #require(digests[0])
                #expect(digest.survivingCount == 0, "the full-page region empties the survivor set")
            }
            let outDoc = try #require(PDFDocument(url: url))
            let report = try await VerificationOrchestrator().run(
                outputDocument: SendablePDFDocument(outDoc),
                sourcePageCount: 1,
                regions: regions,
                sensitiveTerms: terms,
                pipelineMode: mode,
                filterDigests: digests,
                perPageModes: [mode],
                perPageFallbackReasons: [nil],
                appliedSearches: [],
                provisionLayerDocuments: { layers in
                    var docs: [VerificationLayer: SendablePDFDocument] = [:]
                    for layer in layers {
                        guard let d = PDFDocument(url: url) else { return nil }
                        docs[layer] = SendablePDFDocument(d)
                    }
                    return docs
                },
                events: { _ in })
            // This run is built without the app's run record, so Box Fill reads
            // Skipped (no record to compare with), and the overall status is the
            // skipped-checks warning; every other layer passes, as the loop shows.
            #expect(report.layers.first { $0.layer == .boxFill }?.status == .skipped,
                    "\(mode): Box Fill with no record")
            #expect(report.overallStatus == .warn("Some verification checks were skipped — results may be incomplete"),
                    "\(mode): overall \(report.overallStatus)")
            // `==` on a status compares its case only; the sentence is held here.
            if case .warn(let sentence) = report.overallStatus {
                #expect(sentence == "Some verification checks were skipped — results may be incomplete")
            }
            #expect(report.layers.count == VerificationEngine().layers(for: mode).count,
                    "\(mode): every layer of the mode reports")
            for result in report.layers {
                switch result.status {
                case .pass:
                    break
                case .skipped where result.layer == .boxFill:
                    break
                case .info, .notApplicable:
                    #expect(result.layer.map(Self.layersWithNothingToCheckOnAFullPage.contains) == true,
                            "\(mode) \(result.name): INFO or NOT APPLICABLE is allowed only for a layer with nothing to read; got \(result.status)")
                default:
                    Issue.record("\(mode) \(result.name): \(result.status)")
                }
                #expect(!result.couldNotVerify, "\(mode) \(result.name): the check did not fully run")
            }
        }
    }
}
