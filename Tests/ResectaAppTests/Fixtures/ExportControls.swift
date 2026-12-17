import CoreGraphics
import Foundation
import os
import PDFKit
import Testing
import UIKit
@testable import RedactionEngine
@testable import ResectaApp

// What the export controls share: one made document, one way to start a run
// and to ask for the checks again, the result rows as values that compare by
// name, status and words, and a fault that changes one pixel of a page after
// its boxes are filled and before the fills are read back. Every run here
// goes through the coordinator as the Redact button does, so it makes a real
// file with a real run record.

@MainActor
enum ExportControls {

    // MARK: - The document

    static let firstPage = CGSize(width: 612, height: 792)
    static let secondPage = CGSize(width: 500, height: 700)

    /// Where the words to be covered are drawn, from each page's top-left.
    private static let firstWords = CGPoint(x: 72, y: 120)
    private static let secondWords = CGPoint(x: 60, y: 300)

    /// Two pages of different sizes, each with a line no box touches and the
    /// words a box covers.
    static func document() throws -> PDFDocument {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: firstPage))
        let font: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 20)]
        let data = renderer.pdfData { ctx in
            ctx.beginPage(withBounds: CGRect(origin: .zero, size: firstPage), pageInfo: [:])
            ("Statement of services" as NSString).draw(at: CGPoint(x: 72, y: 60), withAttributes: font)
            ("QUILL 70431" as NSString).draw(at: firstWords, withAttributes: font)
            ctx.beginPage(withBounds: CGRect(origin: .zero, size: secondPage), pageInfo: [:])
            ("Second sheet" as NSString).draw(at: CGPoint(x: 60, y: 60), withAttributes: font)
            ("MARROW 88216" as NSString).draw(at: secondWords, withAttributes: font)
        }
        return try #require(PDFDocument(data: data), "the made document opens")
    }

    /// A rectangle measured from the page's top-left, as the share of the
    /// page a box is stored as.
    static func share(_ rect: CGRect, of page: CGSize) -> CGRect {
        CGRect(x: rect.minX / page.width, y: (page.height - rect.maxY) / page.height,
               width: rect.width / page.width, height: rect.height / page.height)
    }

    /// The box over each page's words, and the same box cut to half its width.
    static let firstBox = share(CGRect(x: 66, y: 114, width: 220, height: 36), of: firstPage)
    static let secondBox = share(CGRect(x: 54, y: 294, width: 220, height: 36), of: secondPage)
    static let secondBoxHalved = share(CGRect(x: 54, y: 294, width: 110, height: 36), of: secondPage)

    // MARK: - Runs

    /// A coordinator editing the made document with one box on each page.
    static func loaded(fill: FillColor = .black, dpi: Int = 300, verifies: Bool = true,
                       secondBox: CGRect = ExportControls.secondBox) throws -> PipelineCoordinator {
        let coord = makeLoadedCoordinator(document: try document())
        coord.settingsState.fillColor = fill
        coord.settingsState.exportDPI = dpi
        coord.settingsState.autoVerify = verifies
        placeBoxes(on: coord, second: secondBox)
        return coord
    }

    /// One hand-drawn box over each page's words.
    static func placeBoxes(on coord: PipelineCoordinator, second: CGRect = ExportControls.secondBox) {
        for (page, rect) in [(0, firstBox), (1, second)] {
            coord.redactionState.addRegion(
                RedactionRegion(id: UUID(), normalizedRect: rect, source: .manual), page: page, undoManager: nil)
        }
    }

    /// Redact, to the end of the run. The one place these controls start one,
    /// and the one place that names the mode a document chose.
    static func redact(_ coord: PipelineCoordinator, choosing mode: PipelineMode? = nil) async throws {
        coord.runFullPipeline(documentOverride: mode)
        let run = try #require(coord.documentState.activePipelineTask, "the run started")
        await run.value
    }

    /// The same run with `fault` at work between the fills and their readback.
    static func redact(_ coord: PipelineCoordinator, with fault: PixelFault) async throws {
        try await PageRasterizer.$afterPlanFills.withValue({ fault.apply(to: $0) }) {
            try await redact(coord)
        }
    }

    /// The checks asked for again on the file the run made.
    static func verifyAgain(_ coord: PipelineCoordinator) async throws {
        coord.runVerifyOnly()
        let checks = try #require(coord.documentState.activePipelineTask, "the checks started")
        await checks.value
    }

    /// The kept run inputs with another record in place of their own.
    static func replaceRecord(_ coord: PipelineCoordinator, with record: RunRecord?) throws {
        var inputs = try #require(coord.redactionState.lastRunInputs, "the run keeps its inputs")
        inputs.record = record
        coord.redactionState.recordLastRunInputs(inputs)
    }

    // MARK: - Reading the outcome

    static func report(_ coord: PipelineCoordinator) throws -> VerificationReport {
        guard case .verified(let report) = coord.documentState.phase else {
            throw NotVerified(phase: "\(coord.documentState.phase)")
        }
        return report
    }

    struct NotVerified: Error { let phase: String }

    /// The eight checks of a run, in the order the report lists them.
    static let checks: [VerificationLayer] = [
        .textExtraction, .ocrCheck, .binaryStringSearch, .structureCheck, .metadataCheck,
        .searchRecheck, .detectionSweep, .boxFill,
    ]

    /// Which question Share asks first, nil for none.
    static func shareAsks(_ report: VerificationReport) -> String? {
        let document = DocumentState()
        document.phase = .verified(report: report)
        return DocumentEditorView.shareConfirmKind(report: report, documentState: document, concealedPages: [])?.id
    }

    /// The run's output files still in the session's folder.
    static func filesLeft(_ coord: PipelineCoordinator) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: coord.tempExportDirectory.url.path)) ?? []
        return names.filter { $0.hasPrefix("redacted_") || $0.hasPrefix("recon_") }.sorted()
    }
}

// MARK: - A result row as a value

/// One result row: which check, its name, its status with the status's own
/// words, its two sentences, its pages and what it lists, then the title, the
/// outcome word and the caption the results screen shows for it.
/// `VerificationStatus` compares by case alone, so the status is held as text.
/// The time a check took is left out.
struct ResultRow: Equatable, CustomStringConvertible {
    let check: VerificationLayer?
    let name: String
    let status: String
    let short: String
    let detail: String
    let pages: [Int]
    let couldNotVerify: Bool
    let terms: [String]
    let queries: [String]
    let shownTitle: String
    let shownWord: String
    let shownCaption: String

    init(_ layer: LayerResult, modes: [PipelineMode]) {
        check = layer.layer
        name = layer.name
        status = String(describing: layer.status)
        short = layer.shortDescription
        detail = layer.detailDescription
        pages = layer.pageReferences ?? []
        couldNotVerify = layer.couldNotVerify
        terms = layer.reviewTermTexts ?? []
        queries = (layer.queryLines ?? []).map { String(describing: $0) }
        let shown = VerificationRowModel(layer: layer, perPageModes: modes)
        shownTitle = shown.title
        shownWord = shown.outcome.word
        shownCaption = shown.caption ?? ""
    }

    var description: String {
        "\(shownTitle): \(shownWord) | \(shownCaption) | \(status) | \(short) | pages \(pages.map { $0 + 1 })"
    }
}

extension VerificationReport {
    var rows: [ResultRow] { layers.map { ResultRow($0, modes: perPageModes) } }

    func row(_ check: VerificationLayer) throws -> ResultRow {
        try #require(rows.first { $0.check == check }, "the report has a \(check.name) row")
    }
}

// MARK: - A pixel changed after the fill

/// Changes one pixel of one page after its boxes are filled, on the first
/// `attempts` drawings of that page (every one when nil), and counts them.
/// The page is told by its shape: the made document's two pages differ in it.
nonisolated final class PixelFault: Sendable {
    private let drawings = OSAllocatedUnfairLock(initialState: 0)
    private let shape: CGFloat
    private let share: CGPoint
    private let attempts: Int?

    /// `share` is the pixel's place on the page, from its bottom-left.
    init(page: CGSize, at share: CGPoint, attempts: Int? = nil) {
        shape = page.width / page.height
        self.share = share
        self.attempts = attempts
    }

    /// How many times the page was drawn with the fault asked.
    var drawn: Int { drawings.withLock { $0 } }

    func apply(to ctx: CGContext) {
        guard abs(CGFloat(ctx.width) / CGFloat(ctx.height) - shape) < 0.01 else { return }
        let drawing = drawings.withLock { count in
            count += 1
            return count
        }
        if let attempts, drawing > attempts { return }
        ctx.saveGState()
        // Neither fill colour, so it is wrong under black and under white.
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: (share.x * CGFloat(ctx.width)).rounded(.down),
                        y: (share.y * CGFloat(ctx.height)).rounded(.down), width: 1, height: 1))
        ctx.restoreGState()
    }
}
