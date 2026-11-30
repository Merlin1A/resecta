import CoreGraphics
import Foundation
import PDFKit
import Testing
import RedactionEngine

// The document-runner surface (ENGINEERING.md §9) pinned at compile time.
//
// This file imports the engine WITHOUT `@testable`, so it sees only `public`
// declarations: making any symbol named here `internal` stops the test target
// from compiling. Everything else in the package is reachable by the other
// suites through `@testable import`. The pin covers presence only — it does
// not stop a new declaration from being made public.

@Suite("Engine public surface")
struct EnginePublicSurfaceTests {

    @Test("The document-runner surface resolves through a plain import")
    func documentRunnerSurfaceIsPublic() {
        let types: [Any.Type] = [
            PDFPageData.self,
            PageRasterizer.self,
            PDFStreamReconstructor.self,
            DocumentSearcher.self,
            VerificationEngine.self,
            VerificationOrchestrator.self,
            TempExportDirectory.self,
            TempFileHardening.self,
            AppliedSearchQuery.self,
            AppliedSearchRecord.self,
            SearchRecheckRequest.self,
            ScanRunConfiguration.self,
            VerificationReport.self,
            LayerResult.self,
            VerificationLayer.self,
            SearchMode.self,
            SearchOptions.self,
            SearchResult.self,
            SearchPreviewResult.self,
            TextSpan.self,
            PageSearchCoverage.self,
            RunRecord.self,
            SearchAccount.self,
        ]
        #expect(types.count == 23)
        #expect(DocumentSearcher.maxResults > 0)
        #expect(DocumentSearcher.validateRegexPattern("[a-z]+") != nil)
    }

    /// Never called: the search account's face, public member by member.
    private func accountMembers(coverage: PageSearchCoverage, query: AppliedSearchQuery) {
        var account = SearchAccount(pageCount: 2)
        account.record(coverage)
        account.recordRecognitionOff(page: 0)
        account.recordPatternTimedOut(page: 1, text: "")
        account.recordUnboxedMatch(page: 1, text: "")
        account.end(.stopped(page: 1))
        _ = (account.pageCount, account.ending, account.stopPage, account.qualifiedPages, account.quietPages)
        _ = (account.plainNoMatchAllowed, account.pagesThatStopRedact, SearchAccount.LineReason.order)
        _ = (account.pages(for: .picturesNotRead(.notReported)), account.patternTimedOutTexts, account.unboxedMatchTexts)
        _ = (account.forText(""), SearchAccount.joined([account]))
        let record = AppliedSearchRecord(query: query, foundCount: 0, accountToken: UUID(), account: account)
        _ = (record.accountToken, record.account, SearchAccount.PictureCause.allCases)
    }

    /// Never called: it type-checks only while every member it names is public.
    private func runnerMembers(
        rasterizer: PageRasterizer,
        page: PDFPageData,
        searcher: DocumentSearcher,
        document: SendablePDFDocument,
        pdfPage: PDFPage,
        mode: SearchMode,
        engine: VerificationEngine,
        layers: [LayerResult]
    ) async throws {
        _ = try await rasterizer.rasterize(page)
        _ = searcher.search(document, mode: mode, progress: { _, _ in })
        _ = await searcher.previewMatches(
            mode: mode, scope: .wholeDocument, currentPageIndex: 0,
            totalPageCount: 1, pageTextProvider: { _ in nil }
        )
        _ = searcher.boundingRect(for: NSRange(location: 0, length: 1), page: pdfPage)
        _ = TextSpan.words(fullyInside: .zero, on: pdfPage)
        await searcher.setThresholdVector(nil)
        await searcher.setUserTerms(nil)
        await searcher.setOverlapSink(nil)
        await searcher.setBelowThresholdSink(nil)
        await searcher.setRegexTimeoutSink(nil)
        await searcher.setRegexRejectionSink(nil)
        await searcher.setOCRSkipSink(nil)
        await searcher.setUserTermsTimeoutSink(nil)
        await searcher.setTextLayerStatus([:])
        await searcher.setScannedRegionNotAnalyzedSink(nil)
        await searcher.setPageCoverageSink(nil)
        _ = try DocumentSearcher.validateRegexPatternWithError("x")
        _ = page.confirmedPage
        _ = RedactionRegion.isAdmitted(normalizedRect: .zero)
        _ = RedactionRegion.meetsEditFloor(normalizedRect: .zero)
        _ = RedactionRegion.grownToEditFloor(.zero)
        _ = RedactionRegion.editFloor
        _ = RunRecord.Page(pageIndex: 0, regions: [], cropBox: .zero, rotation: 0, switchOn: false)
        let read = await RunRecord.PageRead.reads(of: document, pages: [0], hasHiddenOCG: false)[0]
        _ = RunRecord.Page(pageIndex: 0, regions: [], cropBox: .zero, rotation: 0, switchOn: false, read: read)
        let geometry = RunRecord.PageGeometry(cropBox: .zero, rotation: 0)
        let drawnRegion = RunRecord.DrawnRegion(region: RedactionRegion(id: UUID(), normalizedRect: .zero, source: .manual))
        _ = drawnRegion.drawnPageRect
        let boxPlacePage = RunRecord.Page(
            pageIndex: 0, regions: [drawnRegion],
            geometry: geometry, geometryAtStore: geometry, switchOn: false)
        _ = boxPlacePage.boxPlacesConfirmed(canvasFailed: false)
        _ = boxPlacePage.displayedShare(ofPagePoint: .zero)
        _ = RunRecord.Confirmed(fillColor: .black, exportDPI: 300, pages: [boxPlacePage])
            .firstPageWithUnconfirmedBoxPlace(canvasFailures: [])
        _ = (geometry.pagePoint(ofDisplayedShare: .zero), geometry.pageRect(ofDisplayedShare: .zero),
             geometry.displayedShare(ofPageRect: .zero), RunRecord.boxPlaceProbeShares, RunRecord.boxPlaceTolerance)
        _ = PipelineError.redactionError(.boxPlaceUnconfirmed(pageIndex: 0))
        _ = DocumentSearcher.sharedLoadDiagnostics
        _ = engine.layers(for: .searchableRedaction)
        _ = engine.aggregateStatus(layers)
        _ = await engine.runLayer(
            .textExtraction, outputDocument: document, sourcePageCount: 1, regions: [:],
            sensitiveTerms: [], pipelineMode: .searchableRedaction,
            filterDigests: [], perPageModes: []
        )
        _ = await engine.runLayer(
            .binaryStringSearch, outputDocument: document, sourcePageCount: 1, regions: [:],
            sensitiveTerms: [], pipelineMode: .searchableRedaction,
            filterDigests: [], perPageModes: [], manualRegionsWithoutText: 1
        )
        _ = await engine.runLayer(
            .detectionSweep, outputDocument: document, sourcePageCount: 1, regions: [:],
            sensitiveTerms: [], pipelineMode: .searchableRedaction,
            filterDigests: [], perPageModes: [],
            appliedSearches: [SearchRecheckRequest(
                record: AppliedSearchRecord(
                    query: AppliedSearchQuery(kind: .piiScan(categories: [.ssn]), options: SearchOptions()),
                    foundCount: 0,
                    scanConfiguration: ScanRunConfiguration(thresholdVector: nil, alwaysFlag: [], neverFlag: [])),
                appliedCount: 0, appliedPages: [], origin: .sweep, deselected: [])]
        )
    }
}
