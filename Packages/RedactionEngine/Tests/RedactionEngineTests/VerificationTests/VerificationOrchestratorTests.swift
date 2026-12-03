import Testing
import Foundation
import CoreGraphics
import PDFKit
@testable import RedactionEngine

// The verification schedule as the product and the corpus harness run it:
// the event order the app's progress UI relies on (one `.layerStarted`
// for the parallel batch, its results published in canonical order, then
// each sequential layer started → finished; the two post-sequential checks
// share one output pass and publish in canonical order), the report's
// canonical layer order, and the page-count gate short-circuit.

@Suite("VerificationOrchestrator — the schedule and its events")
struct VerificationOrchestratorTests {

    private enum FixtureError: Error { case context, image, open }

    /// A small secure-raster-style output: solid gray pages, no text layer.
    private func makeGrayOutput(pages: Int) async throws -> (PDFDocument, URL) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("orchestrator_\(UUID().uuidString).pdf")
        let recon = PDFStreamReconstructor(tempURL: url)
        let size = CGSize(width: 200, height: 300)
        try await recon.begin(firstPageSize: size)
        for _ in 0..<pages {
            guard let ctx = createBitmapContext(width: 200, height: 300) else {
                throw FixtureError.context
            }
            ctx.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 300))
            guard let image = ctx.makeImage() else { throw FixtureError.image }
            try await recon.appendPage(
                PageOutput(image: image, size: size, textLayerEntries: nil))
        }
        await recon.finalize()
        guard let doc = PDFDocument(url: url) else { throw FixtureError.open }
        return (doc, url)
    }

    private func shape(_ event: VerificationRunEvent) -> String {
        switch event {
        case .layerStarted(let layer, let ordinal, let total, let completed):
            return "S\(ordinal)/\(total) \(layer.rawValue) after:\(completed.count)"
        case .layerFinished(let layer, let ordinal, _):
            return "F\(ordinal) \(layer.rawValue)"
        }
    }

    @Test("Secure mode: the batch starts once, publishes in canonical order, then each sequential layer starts and finishes; the report is in layers(for:) order")
    func eventsFollowTheSchedule() async throws {
        let (doc, url) = try await makeGrayOutput(pages: 2)
        defer { try? FileManager.default.removeItem(at: url) }
        let modes: [PipelineMode] = [.secureRasterization, .secureRasterization]
        var events: [VerificationRunEvent] = []
        let report = try await VerificationOrchestrator().run(
            outputDocument: SendablePDFDocument(doc),
            sourcePageCount: 2,
            regions: [:],
            sensitiveTerms: [],
            pipelineMode: .secureRasterization,
            filterDigests: [nil, nil],
            perPageModes: modes,
            perPageFallbackReasons: [nil, nil],
            appliedSearches: [],
            provisionLayerDocuments: { layers in
                var docs: [VerificationLayer: SendablePDFDocument] = [:]
                for layer in layers {
                    guard let d = PDFDocument(url: url) else { return nil }
                    docs[layer] = SendablePDFDocument(d)
                }
                return docs
            },
            events: { events.append($0) }
        )

        let layers = VerificationEngine().layers(for: .secureRasterization)
        #expect(report.layers.map(\.name) == layers.map(\.name),
                "the report lists every layer in canonical order")
        #expect(events.map(shape) == [
            "S1/8 textExtraction after:0",
            "F1 textExtraction", "F2 ocrCheck", "F3 binaryStringSearch",
            "S4/8 structureCheck after:3", "F4 structureCheck",
            "S5/8 metadataCheck after:4", "F5 metadataCheck",
            "S8/8 boxFill after:5", "F8 boxFill",
            "S6/8 searchRecheck after:6", "F6 searchRecheck",
            "S7/8 detectionSweep after:7", "F7 detectionSweep",
        ], "Box Fill runs with the catalog readers though it is numbered last; the post batch publishes the re-check then the sweep")
        // The results a `.layerStarted` carries are exactly the ones
        // published before it, in publication order.
        var published: [String] = []
        for event in events {
            switch event {
            case .layerStarted(_, _, _, let completed):
                #expect(completed.map(\.name) == published)
            case .layerFinished(_, _, let result):
                published.append(result.name)
            }
        }
    }

    @Test("Searchable mode: the four-layer batch starts once and publishes in canonical order, Operator Re-Extraction last; then each sequential layer starts and finishes in order")
    func searchableEventsFollowTheSchedule() async throws {
        let (doc, url) = try await makeGrayOutput(pages: 2)
        defer { try? FileManager.default.removeItem(at: url) }
        let modes: [PipelineMode] = [.searchableRedaction, .searchableRedaction]
        var events: [VerificationRunEvent] = []
        let report = try await VerificationOrchestrator().run(
            outputDocument: SendablePDFDocument(doc),
            sourcePageCount: 2,
            regions: [:],
            sensitiveTerms: [],
            pipelineMode: .searchableRedaction,
            filterDigests: [nil, nil],
            perPageModes: modes,
            perPageFallbackReasons: [nil, nil],
            appliedSearches: [],
            provisionLayerDocuments: { layers in
                var docs: [VerificationLayer: SendablePDFDocument] = [:]
                for layer in layers {
                    guard let d = PDFDocument(url: url) else { return nil }
                    docs[layer] = SendablePDFDocument(d)
                }
                return docs
            },
            events: { events.append($0) }
        )

        let layers = VerificationEngine().layers(for: .searchableRedaction)
        #expect(layers.count == 14)
        #expect(report.layers.map(\.name) == layers.map(\.name),
                "the report lists every layer in canonical order")
        #expect(events.map(shape) == [
            "S1/14 textExtraction after:0",
            "F1 textExtraction", "F2 ocrCheck", "F3 binaryStringSearch", "F10 operatorReExtraction",
            "S4/14 structureCheck after:4", "F4 structureCheck",
            "S5/14 metadataCheck after:5", "F5 metadataCheck",
            "S14/14 boxFill after:6", "F14 boxFill",
            "S6/14 spatialVerification after:7", "F6 spatialVerification",
            "S7/14 characterCount after:8", "F7 characterCount",
            "S8/14 fontVerification after:9", "F8 fontVerification",
            "S9/14 characterLineage after:10", "F9 characterLineage",
            "S11/14 hiddenWordInk after:11", "F11 hiddenWordInk",
            "S12/14 searchRecheck after:12", "F12 searchRecheck",
            "S13/14 detectionSweep after:13", "F13 detectionSweep",
        ], "the batch publishes in canonical order, then the catalog readers, the sandwich checks and the post batch each start and finish in order")
        // The results a `.layerStarted` carries are exactly the ones
        // published before it, in publication order.
        var published: [String] = []
        for event in events {
            switch event {
            case .layerStarted(_, _, _, let completed):
                #expect(completed.map(\.name) == published)
            case .layerFinished(_, _, let result):
                published.append(result.name)
            }
        }
    }

    @Test("Page-count mismatch: one FAIL layer, an overall FAIL, and no layer events")
    func pageCountGateShortCircuits() async throws {
        let (doc, url) = try await makeGrayOutput(pages: 2)
        defer { try? FileManager.default.removeItem(at: url) }
        var events: [VerificationRunEvent] = []
        let report = try await VerificationOrchestrator().run(
            outputDocument: SendablePDFDocument(doc),
            sourcePageCount: 3,
            regions: [:],
            sensitiveTerms: [],
            pipelineMode: .secureRasterization,
            filterDigests: [nil, nil, nil],
            perPageModes: Array(repeating: .secureRasterization, count: 3),
            perPageFallbackReasons: [nil, nil, nil],
            appliedSearches: [],
            provisionLayerDocuments: { _ in nil },
            events: { events.append($0) }
        )
        #expect(report.layers.count == 1)
        #expect(report.layers.first?.name == "Page Count Check")
        #expect(report.overallStatus.isFail)
        #expect(events.isEmpty)
    }

    @Test("Provisioning failure: the batch runs sequentially on the shared instance and the schedule is unchanged")
    func sequentialFallbackKeepsTheSchedule() async throws {
        let (doc, url) = try await makeGrayOutput(pages: 1)
        defer { try? FileManager.default.removeItem(at: url) }
        var events: [VerificationRunEvent] = []
        let report = try await VerificationOrchestrator().run(
            outputDocument: SendablePDFDocument(doc),
            sourcePageCount: 1,
            regions: [:],
            sensitiveTerms: [],
            pipelineMode: .secureRasterization,
            filterDigests: [nil],
            perPageModes: [.secureRasterization],
            perPageFallbackReasons: [nil],
            appliedSearches: [],
            provisionLayerDocuments: { _ in nil },
            events: { events.append($0) }
        )
        let layers = VerificationEngine().layers(for: .secureRasterization)
        #expect(report.layers.map(\.name) == layers.map(\.name))
        #expect(events.count == 14)
    }

    // MARK: - The shared output pass, announced under and timed to the check it serves

    /// The runs the pass's cases cover; five, pinned in the test.
    enum PassRun: String, CaseIterable, Sendable {
        case noTypedSearch, typedSearchWithSweep, typedSearchOnly, nothingRequested, passCancelled
    }

    /// The events and the pass's two marks, in the order they happened.
    private final class RunLog: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        func add(_ line: String) { lock.withLock { lines.append(line) } }
        var all: [String] { lock.withLock { lines } }
    }

    private static let typedSearch = SearchRecheckRequest(
        record: AppliedSearchRecord(
            query: AppliedSearchQuery(kind: .text("Wednesday"), options: SearchOptions()), foundCount: 1),
        appliedCount: 1, appliedPages: [0])

    /// The run's own sweep request, as the app hands it on every run.
    private static let sweep = SearchRecheckRequest(
        record: AppliedSearchRecord(
            query: AppliedSearchQuery(kind: .piiScan(categories: [.ssn]), options: SearchOptions()),
            foundCount: 0,
            scanConfiguration: ScanRunConfiguration(thresholdVector: nil, alwaysFlag: [], neverFlag: [])),
        appliedCount: 0, appliedPages: [], origin: .sweep)

    /// The stand-in pass's seconds: far above any check's own wall-clock on
    /// two small pages, so the row that carries them stands out.
    private static let passSeconds = 1_000.0

    private func searches(for run: PassRun) -> [SearchRecheckRequest] {
        switch run {
        case .noTypedSearch: [Self.sweep]
        case .typedSearchWithSweep, .passCancelled: [Self.typedSearch, Self.sweep]
        case .typedSearchOnly: [Self.typedSearch]
        case .nothingRequested: []
        }
    }

    private func runChecks(
        _ orchestrator: VerificationOrchestrator, mode: PipelineMode, url: URL,
        searches: [SearchRecheckRequest], log: RunLog?
    ) async throws -> VerificationReport {
        guard let doc = PDFDocument(url: url) else { throw FixtureError.open }
        return try await orchestrator.run(
            outputDocument: SendablePDFDocument(doc),
            sourcePageCount: 2,
            regions: [:],
            sensitiveTerms: [],
            pipelineMode: mode,
            filterDigests: [nil, nil],
            perPageModes: [mode, mode],
            perPageFallbackReasons: [nil, nil],
            appliedSearches: searches,
            provisionLayerDocuments: { layers in
                var docs: [VerificationLayer: SendablePDFDocument] = [:]
                for layer in layers {
                    guard let d = PDFDocument(url: url) else { return nil }
                    docs[layer] = SendablePDFDocument(d)
                }
                return docs
            },
            events: { log?.add(self.shape($0)) }
        )
    }

    /// Each mode's post-sequential lines: the finish they follow, then the
    /// re-check's and the sweep's start and finish.
    private struct PostLines {
        let after: String, reCheckStarts: String, reCheckEnds: String, sweepStarts: String, sweepEnds: String
    }

    private static func postLines(_ mode: PipelineMode) -> PostLines {
        switch mode {
        case .secureRasterization:
            // Eight checks; Box Fill (catalog-sequential) finishes before
            // the two post checks start.
            PostLines(after: "F8 boxFill", reCheckStarts: "S6/8 searchRecheck after:6", reCheckEnds: "F6 searchRecheck",
                      sweepStarts: "S7/8 detectionSweep after:7", sweepEnds: "F7 detectionSweep")
        case .searchableRedaction:
            // Fourteen checks; the sandwich checks end with Hidden Words
            // Under Boxes, then the two post checks start.
            PostLines(after: "F11 hiddenWordInk", reCheckStarts: "S12/14 searchRecheck after:12",
                      reCheckEnds: "F12 searchRecheck", sweepStarts: "S13/14 detectionSweep after:13",
                      sweepEnds: "F13 detectionSweep")
        }
    }

    @Test("The shared output pass runs once, after the start of the first check that reads it; its seconds ride that check's row, and no result changes", arguments: PassRun.allCases)
    func sharedPassIsAnnouncedUnderTheCheckItServes(_ run: PassRun) async throws {
        try await checkSharedPass(run, in: .secureRasterization)
    }

    @Test("Searchable mode: the shared output pass runs once, after the start of the first check that reads it; its seconds ride that check's row, and no result changes", arguments: PassRun.allCases)
    func searchableSharedPassIsAnnouncedUnderTheCheckItServes(_ run: PassRun) async throws {
        try await checkSharedPass(run, in: .searchableRedaction)
    }

    private func checkSharedPass(_ run: PassRun, in mode: PipelineMode) async throws {
        #expect(PassRun.allCases.count == 5)
        let (_, url) = try await makeGrayOutput(pages: 2)
        defer { try? FileManager.default.removeItem(at: url) }
        let log = RunLog()
        let seconds = Self.passSeconds
        let cancelled = run == .passCancelled
        // The stand-in wraps the real pass: it marks the pass's start and
        // end in the same log as the events and fixes its seconds.
        let orchestrator = VerificationOrchestrator(outputPassStandIn: { document, requests in
            log.add("pass began")
            if cancelled { throw CancellationError() }
            let real = try await VerificationOrchestrator.observeOutput(document, requests: requests)
            log.add("pass ended")
            return real.map { PostSequentialBatch(observations: $0.observations, seconds: seconds) }
        })
        let lines = Self.postLines(mode)
        let reCheckStarts = lines.reCheckStarts

        if cancelled {
            // A typed search whose pass is cancelled: the run throws inside
            // the pass, after the start of the check it serves, and gives no
            // report. A pass turned into a missing batch would let it finish.
            await #expect(throws: CancellationError.self) {
                _ = try await self.runChecks(orchestrator, mode: mode, url: url, searches: self.searches(for: run), log: log)
            }
            #expect(Array(log.all.suffix(2)) == [reCheckStarts, "pass began"])
            return
        }

        let report = try await runChecks(orchestrator, mode: mode, url: url, searches: searches(for: run), log: log)
        let post = Array(log.all.drop(while: { $0 != lines.after }).dropFirst())
        let expected: [String] = switch run {
        case .noTypedSearch:
            [reCheckStarts, lines.reCheckEnds,
             lines.sweepStarts, "pass began", "pass ended", lines.sweepEnds]
        case .typedSearchWithSweep, .typedSearchOnly:
            [reCheckStarts, "pass began", "pass ended", lines.reCheckEnds,
             lines.sweepStarts, lines.sweepEnds]
        case .nothingRequested, .passCancelled:
            [reCheckStarts, lines.reCheckEnds, lines.sweepStarts, lines.sweepEnds]
        }
        #expect(post == expected, "the pass begins after the start of the check it serves and ends before that check's finish")
        #expect(log.all.filter { $0 == "pass began" }.count == (run == .nothingRequested ? 0 : 1),
                "the pass runs once, and not at all when nothing was requested")
        let starts = log.all.filter { $0.hasPrefix("S") }
        #expect(Set(starts).count == starts.count, "each check's start is announced once")

        let reCheck = try #require(report.layers.first { $0.layer == .searchRecheck })
        let sweepRow = try #require(report.layers.first { $0.layer == .detectionSweep })
        switch run {
        case .noTypedSearch:
            #expect(sweepRow.durationSeconds >= seconds, "the sweep read the pass: its seconds are the sweep's")
            #expect(reCheck.durationSeconds < seconds)
        case .typedSearchWithSweep, .typedSearchOnly:
            #expect(reCheck.durationSeconds >= seconds, "the re-check read the pass first: its seconds are the re-check's")
            #expect(sweepRow.durationSeconds < seconds)
        case .nothingRequested, .passCancelled:
            #expect(reCheck.durationSeconds < seconds)
            #expect(sweepRow.durationSeconds < seconds)
        }
        // The results screen reads a query line on the re-check's row as
        // "the re-check re-ran a typed search, so it carried the pass".
        let typed = run == .typedSearchWithSweep || run == .typedSearchOnly
        #expect((reCheck.queryLines ?? []).isEmpty == !typed,
                "the re-check's row carries query lines exactly when a typed search was re-run")

        // No result changes: every row is the default schedule's on the same inputs.
        let plain = try await runChecks(VerificationOrchestrator(), mode: mode, url: url, searches: searches(for: run), log: nil)
        #expect(report.layers.map(\.name) == plain.layers.map(\.name))
        #expect(report.layers.map(\.status) == plain.layers.map(\.status))
    }
}
