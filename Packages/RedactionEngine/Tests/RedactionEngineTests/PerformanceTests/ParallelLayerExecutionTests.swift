import Testing
import Foundation
import PDFKit
#if canImport(UIKit)
import UIKit
#endif
import os
@testable import RedactionEngine

// Parallel verification base layers, measured on the engine's own
// schedule: every test runs `VerificationOrchestrator.run`, the schedule the
// product and the corpus harness run (parallel base batch on one document
// instance per layer → the catalog readers in order → the sandwich checks in
// order → the post-sequential checks). Each layer's interval is read from the
// engine's dispatch seam (`VerificationEngine.onRunLayerDispatch`, stamped as
// the layer starts) plus the layer's reported duration; the order assertions
// read the orchestrator's `VerificationRunEvent` stream.
//
// The layer numbering (zero-based ordinals in `layers(for:)`) is:
//   - Base layers 0/1/2 = Text Extraction, OCR, Binary Search → parallel
//   - Layer 9 = Operator Re-Extraction (CGPDFScanner)         → parallel
//   - Base layers 3, 4  = Structure, Metadata                → sequential
//   - Sandwich 5/6/7/8  = Spatial, CharCount, FontVerify,
//                         Character Lineage                  → sequential
//   - Sandwich 10       = Hidden Words Under Boxes           → sequential
//
// Mechanism-description language only — no outcome promises.
//
// REPORT-ONLY: this suite is listed in PERF_ALONE_RedactionEngine in
// Scripts/test-batched.sh, so it runs by itself after the batches and its
// results do not gate the batched exit status. The two parallel-batch tests
// read no clock: they hold the batch's layers at a barrier until all have
// started, so load cannot turn them red. The other tests' readings are
// wall-clock; a red there is a maintainer review signal (re-run the suite
// alone on a quiet machine), not a batch verdict.

// `.serialized` keeps the five tests from racing each other inside the
// suite. They measure wall-clock and concurrency shape, so concurrent
// execution would distort the readings; serializing also reduces the
// CPU pressure that the suite contributes to neighbouring wall-clock-
// sensitive tests (e.g., `RegexSearchHardeningTests.cancellationPropagatesQuickly`).
@Suite("Parallel Layer Execution", .tags(.performance), .serialized)
struct ParallelLayerExecutionTests {

    // MARK: - The orchestrated run and its timeline

    /// One layer's interval in an orchestrated run: `start` from the
    /// dispatch seam, `end` = `start` + the layer's reported duration.
    struct TimedLayer: Sendable {
        let layerIndex: Int
        let result: LayerResult
        let start: Double
        let end: Double
    }

    /// An event as the sink received it, with the time it arrived.
    struct StampedEvent {
        let event: VerificationRunEvent
        let at: Double
    }

    struct OrchestratedRun {
        let report: VerificationReport
        let events: [StampedEvent]
        /// Keyed by zero-based ordinal in `layers(for:)`.
        let timeline: [Int: TimedLayer]
        /// Zero-based ordinals in the order the engine dispatched them.
        let dispatchOrder: [Int]
    }

    /// Records the dispatch seam's (ordinal, time) pairs across the
    /// orchestrator's concurrent layer tasks.
    final class DispatchLog: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [(ordinal: Int, at: Double)] = []
        func record(_ ordinal: Int) {
            let now = CFAbsoluteTimeGetCurrent()
            lock.lock(); entries.append((ordinal, now)); lock.unlock()
        }
        var snapshot: [(ordinal: Int, at: Double)] {
            lock.lock(); defer { lock.unlock() }; return entries
        }
    }

    /// Run the engine's verification schedule over the document at `url`,
    /// one freshly opened document instance per parallel-batch layer (the
    /// product's provisioning), and return the report, the stamped events
    /// and each layer's interval.
    static func runOrchestrated(
        url: URL,
        doc: PDFDocument,
        pipelineMode: PipelineMode,
        sensitiveTerms: [SensitiveTerm],
        filterDigests: [PageFilterDigest?],
        enter: (@Sendable (Int) async -> Void)? = nil
    ) async throws -> OrchestratedRun {
        let log = DispatchLog()
        var verifier = VerificationEngine()
        verifier.onRunLayerDispatch = { ordinal, _ in log.record(ordinal) }
        verifier.onRunLayerEnter = enter
        let pageCount = doc.pageCount
        var events: [StampedEvent] = []
        let report = try await VerificationOrchestrator(verifier: verifier).run(
            outputDocument: SendablePDFDocument(doc),
            sourcePageCount: pageCount,
            regions: [:],
            sensitiveTerms: sensitiveTerms,
            pipelineMode: pipelineMode,
            filterDigests: filterDigests,
            perPageModes: Array(repeating: pipelineMode, count: pageCount),
            perPageFallbackReasons: Array(repeating: nil, count: pageCount),
            appliedSearches: [],
            provisionLayerDocuments: { layers in
                var docs: [VerificationLayer: SendablePDFDocument] = [:]
                for layer in layers {
                    guard let d = PDFDocument(url: url) else { return nil }
                    docs[layer] = SendablePDFDocument(d)
                }
                return docs
            },
            events: { events.append(StampedEvent(event: $0, at: CFAbsoluteTimeGetCurrent())) }
        )
        let dispatches = log.snapshot
        var timeline: [Int: TimedLayer] = [:]
        for (ordinal, start) in dispatches where ordinal < report.layers.count {
            let result = report.layers[ordinal]
            timeline[ordinal] = TimedLayer(
                layerIndex: ordinal, result: result,
                start: start, end: start + result.durationSeconds)
        }
        return OrchestratedRun(
            report: report, events: events, timeline: timeline,
            dispatchOrder: dispatches.map(\.ordinal))
    }

    /// The time the sink received `layerFinished` for `ordinal` (zero-based).
    static func finishedAt(_ ordinal: Int, in events: [StampedEvent]) -> Double? {
        for stamped in events {
            if case .layerFinished(_, let o, _) = stamped.event, o == ordinal + 1 {
                return stamped.at
            }
        }
        return nil
    }

    /// The ordinals (zero-based) of `mode`'s layers in `phase`.
    static func ordinals(
        of phase: VerificationLayer.ExecutionPhase, mode: PipelineMode
    ) -> [Int] {
        VerificationEngine().layers(for: mode).enumerated()
            .filter { $0.element.phase == phase }.map(\.offset)
    }

    /// Layers that must all be running at once: each one that arrives waits
    /// until every listed layer has arrived, then all go on together. A
    /// waiter suspends; it holds no thread. If the test is cancelled (its
    /// time limit), every waiter is let go, so a batch that runs its layers
    /// one after another fails the test rather than hanging the run.
    actor Barrier {
        let expected: Set<Int>
        private var arrived: Set<Int> = []
        private var waiting: [CheckedContinuation<Void, Never>] = []
        /// True once every listed layer was waiting here at the same time.
        private(set) var metTogether = false

        init(_ expected: [Int]) { self.expected = Set(expected) }

        func arrive(_ ordinal: Int) async {
            guard expected.contains(ordinal) else { return }
            arrived.insert(ordinal)
            if arrived == expected {
                metTogether = true
                letGo()
                return
            }
            await withTaskCancellationHandler {
                await withCheckedContinuation { waiting.append($0); if Task.isCancelled { letGo() } }
            } onCancel: {
                Task { await self.letGo() }
            }
        }

        func letGo() {
            let all = waiting
            waiting = []
            all.forEach { $0.resume() }
        }
    }

    // MARK: - Test 1 — Parallel base layers run at the same time

    @Test("Base layers 0/1/2 run at the same time under the verification orchestrator", .timeLimit(.minutes(1)))
    func testBaseLayersRunInParallel() async throws {
        // 4-page fixture: enough to give the OCR layer real per-page
        // work so the parallel timeline is observable, while small
        // enough to coexist with wall-clock-budgeted tests elsewhere
        // in the suite.
        let (doc, url) = try await makeMultiPagePDF(pageCount: 4)
        defer { try? FileManager.default.removeItem(at: url) }

        let signposter = OSSignposter(
            subsystem: "com.resecta.tests", category: "perf6"
        )
        let signpostID = signposter.makeSignpostID()
        let interval = signposter.beginInterval(
            "ParallelBaseLayers", id: signpostID
        )
        defer { signposter.endInterval("ParallelBaseLayers", interval) }

        let parallelOrdinals = Self.ordinals(of: .parallelBase, mode: .secureRasterization)
        #expect(parallelOrdinals == [0, 1, 2])

        let barrier = Barrier(parallelOrdinals)
        let run = try await Self.runOrchestrated(
            url: url, doc: doc, pipelineMode: .secureRasterization,
            sensitiveTerms: [], filterDigests: Array(repeating: nil, count: doc.pageCount),
            enter: { await barrier.arrive($0) })

        #expect(parallelOrdinals.allSatisfy { run.timeline[$0] != nil },
                "Expected one timed interval per parallel-base layer (layers 0, 1, 2)")

        // The three layers met at the barrier: each had started and none
        // could go on until the others had started too, so they ran at the
        // same time. No clock is read, so load cannot make this flake; a
        // batch that runs them one after another never meets and fails by
        // the time limit.
        let met = await barrier.metTogether
        #expect(met, "layers 0/1/2 were all running at once in the orchestrator's parallel batch")

        // The batch publishes its results in canonical order so the
        // progress UI's `completedLayers` reads ascending.
        let finishedOrdinals = run.events.compactMap { stamped -> Int? in
            if case .layerFinished(_, let ordinal, _) = stamped.event { return ordinal - 1 }
            return nil
        }
        #expect(Array(finishedOrdinals.prefix(3)) == parallelOrdinals)
    }

    // MARK: - Test 2 — Layer 4 starts after Layer 3 ends

    @Test("Layer 4 starts after Layer 3 ends (sequential base)")
    func testLayer3And4Sequential() async throws {
        let (doc, url) = try await makeMultiPagePDF(pageCount: 2)
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(Self.ordinals(of: .catalogSequential, mode: .secureRasterization) == [3, 4, 7])
        let run = try await Self.runOrchestrated(
            url: url, doc: doc, pipelineMode: .secureRasterization,
            sensitiveTerms: [], filterDigests: Array(repeating: nil, count: doc.pageCount))

        let layer3Finished = try #require(Self.finishedAt(3, in: run.events))
        let layer4 = try #require(run.timeline[4])
        #expect(
            layer4.start >= layer3Finished,
            "Layer 4 should begin no earlier than Layer 3 ends — concurrent PDFDocument catalog parsing would contend"
        )
        let order = run.dispatchOrder.filter { [3, 4].contains($0) }
        #expect(order == [3, 4])
    }

    // MARK: - Test 3 — Sandwich layers run sequentially

    @Test("Sandwich layers 5/6/7/8/10 run one after the other (no overlap)")
    func testSandwichLayersSequential() async throws {
        // Sandwich layers expect a Searchable-Redaction page with a
        // filter digest. Use the textLayerPDF fixture so the page has
        // a real text layer; pair with a stub digest sized for the
        // page's extracted text. Layer 9 (Character Lineage) belongs to
        // the sandwich-sequential set; Layer 10 belongs to the parallel
        // base batch instead.
        let (doc, url) = try await makeMultiPageSandwichPDF(pageCount: 3)
        defer { try? FileManager.default.removeItem(at: url) }

        let pageCount = doc.pageCount
        let digests: [PageFilterDigest?] = (0..<pageCount).map { i in
            PageFilterDigest(
                pageIndex: i,
                extractedCount: 0,
                excludedCount: 0,
                survivingCount: 0,
                boundaryCharacters: []
            )
        }
        let sandwich = Self.ordinals(of: .sandwichSequential, mode: .searchableRedaction)
        #expect(sandwich == [5, 6, 7, 8, 10])

        let run = try await Self.runOrchestrated(
            url: url, doc: doc, pipelineMode: .searchableRedaction,
            sensitiveTerms: [], filterDigests: digests)

        for (previous, next) in zip(sandwich, sandwich.dropFirst()) {
            let previousFinished = try #require(Self.finishedAt(previous, in: run.events))
            let nextStart = try #require(run.timeline[next]).start
            #expect(
                nextStart >= previousFinished,
                "Sandwich layer \(next) should start after layer \(previous) finishes — inter-layer character-count baselines require sequential ordering"
            )
        }
        #expect(run.dispatchOrder.filter { sandwich.contains($0) } == sandwich)
    }

    // MARK: - Test 3b — Layer 10 joins the parallel base batch (Searchable, M3)

    @Test("Layer 10 runs at the same time as the base parallel batch in Searchable mode", .timeLimit(.minutes(1)))
    func testLayer10ParallelBaseOverlap() async throws {
        // Layer 10 (operator-semantic re-extraction, index 9 in the
        // zero-indexed order) joins the base-parallel batch in
        // Searchable mode. The layer walks each output page's content
        // stream via CGPDFScanner — no catalog-handle contention with
        // Layers 0/1/2 and no sequencing dependency on the
        // sandwich-sequential layers (5–8).
        //
        // The orchestrator dispatches the batch; the test holds its four
        // layers at a barrier until all have started. Non-empty
        // `sensitiveTerms` so Layer 10 does real per-page work via the
        // Aho-Corasick automaton; the token does not appear in the
        // fixture, so the schedule is what's under test, not the result.
        let (doc, url) = try await makeMultiPageSandwichPDF(pageCount: 4)
        defer { try? FileManager.default.removeItem(at: url) }

        let parallelOrdinals = Self.ordinals(of: .parallelBase, mode: .searchableRedaction)
        #expect(parallelOrdinals == [0, 1, 2, 9])

        let barrier = Barrier(parallelOrdinals)
        let run = try await Self.runOrchestrated(
            url: url, doc: doc, pipelineMode: .searchableRedaction,
            sensitiveTerms: ["NONEXISTENT_SAMPLE_PII_TOKEN_XYZ123"].map { SensitiveTerm(text: $0) },
            filterDigests: Array(repeating: nil, count: doc.pageCount),
            enter: { await barrier.arrive($0) })

        #expect(parallelOrdinals.allSatisfy { run.timeline[$0] != nil },
                "Expected one timed interval per parallel-base layer (\(parallelOrdinals))")

        // The four layers met at the barrier, as the layers-0/1/2 test's
        // three do: all were running at once, with no clock read.
        let met = await barrier.metTogether
        #expect(met, "layers 0/1/2/9 were all running at once in the orchestrator's parallel batch")
    }

    // MARK: - Test 5 — Correctness invariants preserved

    @Test("Layer-result correctness matches sequential dispatch")
    func testCorrectnessInvariantsPreserved() async throws {
        // The orchestrator's schedule must not alter the per-layer
        // status compared to a strictly sequential run of each layer
        // (same inputs → same per-layer outputs). Two pages keeps the
        // OCR cost low enough to coexist with the engine suite's
        // wall-clock-budgeted neighbours.
        let (doc, url) = try await makeMultiPagePDF(pageCount: 2)
        defer { try? FileManager.default.removeItem(at: url) }

        let verifier = VerificationEngine()
        let wrappedDoc = SendablePDFDocument(doc)
        let pageCount = doc.pageCount
        let perPageModes = Array(repeating: PipelineMode.secureRasterization, count: pageCount)
        let digests: [PageFilterDigest?] = Array(repeating: nil, count: pageCount)
        let layers = verifier.layers(for: .secureRasterization)

        // Sequential run (baseline)
        var sequentialResults: [LayerResult] = []
        for layer in layers {
            let result = await verifier.runLayer(
                layer,
                outputDocument: wrappedDoc,
                sourcePageCount: pageCount,
                regions: [:],
                sensitiveTerms: [],
                pipelineMode: .secureRasterization,
                filterDigests: digests,
                perPageModes: perPageModes
            )
            sequentialResults.append(result)
        }

        // The orchestrator's schedule (production shape)
        let run = try await Self.runOrchestrated(
            url: url, doc: doc, pipelineMode: .secureRasterization,
            sensitiveTerms: [], filterDigests: digests)
        let orchestrated = run.report.layers

        #expect(orchestrated.count == layers.count)
        for (i, (a, b)) in zip(orchestrated, sequentialResults).enumerated() {
            #expect(a.name == b.name, "Layer \(i) name should be stable across dispatch shape")
            #expect(a.status.isFail == b.status.isFail,
                    "Layer \(i) FAIL status should be stable across dispatch shape")
            #expect(a.status.isWarn == b.status.isWarn,
                    "Layer \(i) WARN status should be stable across dispatch shape")
        }
    }

    // MARK: - Helpers

    /// Build a multi-page PDF using the engine's reconstructor. The
    /// resulting document has a valid `documentURL`, which Layers 1
    /// and 4 require for `CGPDFDocument(url:)` catalog access.
    private func makeMultiPagePDF(pageCount: Int) async throws -> (PDFDocument, URL) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("perf6_multipage_\(UUID().uuidString).pdf")
        let recon = PDFStreamReconstructor(tempURL: url)
        let size = CGSize(width: 200, height: 300)
        try await recon.begin(firstPageSize: size)

        for _ in 0..<pageCount {
            // Each page is a solid mid-gray rectangle. No selectable text,
            // no annotations — Layer 1 should pass on every page.
            guard let ctx = createBitmapContext(width: 200, height: 300) else {
                throw PerfTestError.bitmapContextFailed
            }
            ctx.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 300))
            guard let image = ctx.makeImage() else {
                throw PerfTestError.imageMakeFailed
            }
            try await recon.appendPage(
                PageOutput(image: image, size: size, textLayerEntries: nil)
            )
        }
        await recon.finalize()

        guard let doc = PDFDocument(url: url) else {
            throw PerfTestError.docOpenFailed
        }
        return (doc, url)
    }

    /// Build a multi-page sandwich-mode fixture: real text-layer pages
    /// suitable for sandwich layers 5/6/7 to traverse.
    private func makeMultiPageSandwichPDF(pageCount: Int) async throws -> (PDFDocument, URL) {
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("perf6_sandwich_\(UUID().uuidString).pdf")
        try renderer.writePDF(to: url) { context in
            for i in 0..<pageCount {
                context.beginPage()
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont(name: "Courier", size: 18)!,
                    .foregroundColor: UIColor.black
                ]
                let text = "Sandwich page \(i + 1) body text for verification."
                (text as NSString).draw(
                    at: CGPoint(x: 72, y: 72), withAttributes: attrs
                )
            }
        }
        guard let doc = PDFDocument(url: url) else {
            throw PerfTestError.docOpenFailed
        }
        return (doc, url)
    }

    private enum PerfTestError: Error {
        case bitmapContextFailed
        case imageMakeFailed
        case docOpenFailed
    }
}

// MARK: - Tag

extension Tag {
    /// Performance-focused tests — wall-clock and concurrency shape.
    @Tag static var performance: Self
}
