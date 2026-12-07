import Testing
import Foundation
import PDFKit
import UIKit
@testable import ResectaApp
@testable import RedactionEngine

// The app keeps an export only when the writer wrote every page: the
// coordinator's gate before the atomic rename compares the pages written
// with the pages appended. A page the writer drops (its picture does not
// decode) leaves the output unpromoted and the run failed.

@Suite("The export is kept only when every page was written", .serialized, .tags(.coordination))
@MainActor
struct PageCountGateTests {

    /// Two blank pages, so a run can write one fewer than it appended.
    private func twoPages() -> PDFDocument {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        let data = renderer.pdfData { ctx in
            ctx.beginPage()
            ctx.beginPage()
        }
        return PDFDocument(data: data)!
    }

    private func run(dropping page: Int?) async throws -> PipelineCoordinator {
        let coord = makeLoadedCoordinator(document: twoPages())
        coord.redactionState.addRegion(RunRecordTests.region(CGRect(x: 0.1, y: 0.8, width: 0.6, height: 0.05)),
                                       page: 0, undoManager: nil)
        try await PDFStreamReconstructor.$appendDropsPage.withValue(page) {
            coord.runFullPipeline(documentOverride: .secureRasterization)
            let run = try #require(coord.documentState.activePipelineTask, "the run started")
            await run.value
        }
        return coord
    }

    @Test("With every page written, the output is promoted", .timeLimit(.minutes(3)))
    func everyPageWrittenPromotesTheOutput() async throws {
        let coord = try await run(dropping: nil)
        #expect(coord.redactionState.outputURL != nil, "no output was promoted")
        #expect(coord.documentState.phaseKind != .failed, "the run failed")
    }

    @Test("A writer that writes one page fewer promotes no output, and the run fails", .timeLimit(.minutes(3)))
    func onePageFewerPromotesNoOutput() async throws {
        let coord = try await run(dropping: 1)
        #expect(coord.redactionState.outputURL == nil, "an output was promoted")
        #expect(coord.documentState.phaseKind == .failed, "the run ended \(coord.documentState.phaseKind)")
    }
}
