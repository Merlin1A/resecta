import Testing
import Foundation
import CoreGraphics
import PDFKit
@testable import ResectaApp
@testable import RedactionEngine

// A run says how many pages it has in a figure of its own: on the report its
// checks make and on the inputs kept beside the output. Three lines of the
// results screen read it: where the EXIF search stopped, the long image-only
// PDF, and what the checks ran on. Every route to a report is run on three
// pages: a full run, Run Verification after it, and Run Verification on an
// output with no kept inputs. (The seeded reports: `DebugSeedOptionsTests`.)

@Suite("The page count a run records", .serialized, .tags(.coordination))
@MainActor
struct RunPageCountTests {

    typealias Results = VerificationResultsView

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    /// The report of the run in progress, once it has ended verified.
    static func report(of coord: PipelineCoordinator, _ name: String) async throws -> VerificationReport {
        let task = try #require(coord.documentState.activePipelineTask, "\(name) started")
        await task.value
        guard case .verified(let report) = coord.documentState.phase else {
            throw Failure("\(name) did not end verified: \(coord.documentState.phaseKind)")
        }
        return report
    }

    @Test("A run of three pages says three: its report, its kept inputs, the file it wrote, and Run Verification after it",
          .timeLimit(.minutes(3)))
    func fullRunThenRunVerification() async throws {
        let coord = makeLoadedCoordinator(document: makeMultiPagePDFDocument(pages: 3))
        coord.redactionState.addRegion(
            RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.1, y: 0.8, width: 0.8, height: 0.05), source: .manual),
            page: 0, undoManager: nil)

        coord.runFullPipeline(documentOverride: nil)
        let onRun = try await Self.report(of: coord, "the run")
        let kept = try #require(coord.redactionState.lastRunInputs, "the run keeps its inputs")
        let written = try #require(coord.redactionState.outputURL.flatMap { PDFDocument(url: $0) }, "the output opens")
        #expect(onRun.pageCount == 3)
        #expect(onRun.pageCount == written.pageCount)
        #expect(onRun.pageCount == onRun.perPageModes.count)
        #expect(kept.pageCount == 3)
        #expect(kept.pageCount == kept.perPageModes.count)
        #expect(Results.RunFacts.derive(inputs: kept).pageCount == 3)

        coord.runVerifyOnly()
        let onRecheck = try await Self.report(of: coord, "Run Verification")
        #expect(onRecheck.pageCount == 3)
        #expect(onRecheck.pageCount == onRecheck.perPageModes.count)
        #expect(coord.redactionState.lastRunInputs?.pageCount == 3, "the kept inputs are the run's own")
    }

    @Test("Run Verification on an output with no kept inputs: the report counts the open document's pages",
          .timeLimit(.minutes(2)))
    func runVerificationWithNoKeptInputs() async throws {
        let coord = makeCoordinator()
        coord.documentState.sourceDocument = makeMultiPagePDFDocument(pages: 3)
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("page_count_\(UUID().uuidString).pdf")
        try makeMultiPagePDFData(pages: 3).write(to: outputURL)
        defer { try? FileManager.default.removeItem(at: outputURL) }
        coord.redactionState.outputURL = outputURL
        coord.documentState.lastUsedPipelineMode = .secureRasterization
        coord.documentState.phase = .verified(report: .skipped)

        coord.runVerifyOnly()
        let report = try await Self.report(of: coord, "Run Verification")
        #expect(report.pageCount == 3)
        #expect(report.pageCount == coord.documentState.pageCount)
        #expect(report.pageCount == report.perPageModes.count)
        #expect(coord.redactionState.lastRunInputs == nil, "nothing was kept, and Run Verification keeps nothing")
    }

    @Test("The two lines that give the run's page count read the recorded figure, not the list of page modes")
    func linesReadTheRecordedCount() {
        let passed = VerificationReport(
            layers: [LayerResult(name: "Check", symbolName: "checkmark", status: .pass, shortDescription: "",
                                 detailDescription: "", pageReferences: nil, durationSeconds: 0)],
            overallStatus: .pass, durationSeconds: 0)
        func lines(pageCount: Int) -> [String] {
            var inputs = RedactionState.LastRunInputs.fixture(pageCount: pageCount, perPageModes: [.secureRasterization])
            inputs.pagesNotSearchedInFull = [0]
            return Results.RunFactsStrip.lines(for: .derive(inputs: inputs), report: passed, outputExists: true)
        }
        #expect(lines(pageCount: 3) == [
            "Before Redact, 1 page was not searched in full.",
            "The checks then ran on all 3 pages, looking for your boxed text.",
        ])
        #expect(lines(pageCount: 81).first == Results.RunFactsStrip.longImageOnlyLine(pages: 81))
    }
}
