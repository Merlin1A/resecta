import Testing
import Foundation
import PDFKit
@testable import ResectaApp
@testable import RedactionEngine

// Schedule-by-phase pins. The coordinator derives its verification schedule
// from `VerificationEngine.layers(for:)` grouped by `VerificationLayer.phase`
// (never index arithmetic); the published progress appends results in
// completion order while the REPORT is assembled in canonical order; the
// Search Re-check and the Detection Sweep run last and, with nothing
// applied, each reports INFO.

@Suite("Verification schedule by phase")
@MainActor
struct VerificationScheduleTests {

    @Test("The phases are the mode's layers grouped by phase; Box Fill is numbered last and runs with the catalog readers",
          arguments: [PipelineMode.secureRasterization, PipelineMode.searchableRedaction])
    func phaseGrouping(mode: PipelineMode) {
        let layers = VerificationEngine().layers(for: mode)
        let parallel = layers.filter { $0.phase == .parallelBase }
        let catalog = layers.filter { $0.phase == .catalogSequential }
        let sandwich = layers.filter { $0.phase == .sandwichSequential }
        let post = layers.filter { $0.phase == .postSequential }
        #expect(parallel.count + catalog.count + sandwich.count + post.count == layers.count)
        #expect(catalog == [.structureCheck, .metadataCheck, .boxFill])
        #expect(post == [.searchRecheck, .detectionSweep])
        #expect(layers.last == .boxFill)
        switch mode {
        case .secureRasterization:
            #expect(layers.count == 8)
            #expect(parallel == [.textExtraction, .ocrCheck, .binaryStringSearch])
            #expect(sandwich.isEmpty)
        case .searchableRedaction:
            #expect(layers.count == 14)
            #expect(parallel == [.textExtraction, .ocrCheck, .binaryStringSearch, .operatorReExtraction])
            #expect(sandwich == [.spatialVerification, .characterCount, .fontVerification, .characterLineage, .hiddenWordInk])
        }
    }

    /// In-process verify-only run on blank pages (the
    /// `VerificationPageCountIntegrityTests` shape) in the given mode.
    private func verifyOnlyReport(mode: PipelineMode, pages: Int = 2) async throws -> VerificationReport {
        let coordinator = makeCoordinator()
        let documentState = coordinator.documentState
        let redactionState = coordinator.redactionState
        documentState.sourceDocument = makeMultiPagePDFDocument(pages: pages)
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("sv_schedule_\(UUID().uuidString).pdf")
        try makeMultiPagePDFData(pages: pages).write(to: outputURL)
        defer { try? FileManager.default.removeItem(at: outputURL) }
        redactionState.outputURL = outputURL
        documentState.lastUsedPipelineMode = mode
        documentState.phase = .verified(report: .skipped)

        coordinator.runVerifyOnly()
        await documentState.activePipelineTask?.value

        guard case .verified(let report) = documentState.phase else {
            Issue.record("Expected .verified after verify-only; phase = \(documentState.phaseKind)")
            throw ScheduleTestError.notVerified
        }
        return report
    }

    private enum ScheduleTestError: Error { case notVerified }

    @Test("Raster verify-only reports eight layers in canonical order, the re-check, the sweep, then Box Fill last — the re-check idle, the sweep run on the output, Box Fill skipped with no record")
    func rasterReportIsCanonical() async throws {
        let report = try await verifyOnlyReport(mode: .secureRasterization)
        let expected = VerificationEngine().layers(for: .secureRasterization)
        #expect(report.layers.count == 8)
        #expect(report.layers.map(\.name) == expected.map(\.name))
        #expect(report.layers.map(\.layer) == expected.map { Optional($0) })
        // This fixture made no run, so there is no record and Box Fill reads Skipped.
        let boxFill = try #require(report.layers.last)
        #expect(boxFill.layer == .boxFill)
        #expect(boxFill.status == .skipped)
        let last = report.layers[6]
        #expect(last.layer == .detectionSweep)
        #expect(last.name == "Detection Sweep")
        // Every run carries the sweep request — the verify-only fallback
        // synthesizes one at the current settings — so the row is never
        // the idle note: on this fixture the detectors read nothing further.
        #expect(last.status == .pass)
        #expect(last.shortDescription == "Ran the detectors on the output — nothing further remains; names and addresses are not swept.")
        let recheck = report.layers[5]
        #expect(recheck.layer == .searchRecheck)
        #expect(recheck.status == .notApplicable(""))
        #expect(recheck.shortDescription == SearchRecheck.infoMessage)
        #expect(!report.layers.dropLast().contains { $0.status.isSkipped },
                "an idle re-check has nothing to check, never a skipped layer")
    }

    @Test("Searchable verify-only reports fourteen layers in canonical order; the parallel-batch layer keeps its ordinal")
    func searchableReportIsCanonical() async throws {
        let report = try await verifyOnlyReport(mode: .searchableRedaction)
        let expected = VerificationEngine().layers(for: .searchableRedaction)
        #expect(report.layers.count == 14)
        #expect(report.layers.map(\.name) == expected.map(\.name))
        #expect(report.layers[13].layer == .boxFill)
        // Operator Re-Extraction completes in the parallel base batch but
        // the report places it at its canonical ordinal (index 9).
        #expect(report.layers[9].layer == .operatorReExtraction)
        #expect(report.layers[11].layer == .searchRecheck)
        #expect(report.layers[11].status == .notApplicable(""))
        #expect(report.layers[12].layer == .detectionSweep)
        #expect(report.layers[12].status == .pass, "the sweep ran on the output — never the idle note")
    }

    @Test("The idle re-check row reads NOT APPLICABLE, never a pass, a note, a warn or an attention row")
    func idleRecheckRowIsNotApplicable() {
        let row = LayerResult(
            name: VerificationLayer.searchRecheck.name,
            symbolName: VerificationLayer.searchRecheck.symbolName,
            status: .notApplicable(SearchRecheck.infoMessage),
            shortDescription: SearchRecheck.infoMessage,
            detailDescription: "",
            pageReferences: nil, durationSeconds: 0, layer: .searchRecheck)
        // The row model reads it as Nothing to check; the aggregate folds
        // it as if absent.
        #expect(row.status.isNotApplicable)
        #expect(VerificationRowModel(layer: row, perPageModes: []).outcome == .nothingToCheck)
        #expect(!row.status.isInfo && !row.status.isWarn && !row.status.isAttention && !row.status.isFail && !row.status.isSkipped)
        #expect(VerificationRowModel(layer: row, perPageModes: []).caption == "No searches to re-run.")
        // Nothing to check: not spoken when it finishes mid-run.
        #expect(row.runningAnnouncement == nil)
    }
}
