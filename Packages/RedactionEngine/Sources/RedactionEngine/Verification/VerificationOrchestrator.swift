import Foundation
import PDFKit
import os

/// What a verification pass reports while it runs. The orchestrator hands
/// these to its caller at the points the app's progress UI and VoiceOver
/// announcements fire; a harness caller ignores them.
public enum VerificationRunEvent: Sendable {
    /// A layer is about to run. For the parallel base batch this fires once,
    /// for the batch's first layer, before the batch is dispatched.
    /// `completedLayers` is every result published so far, in publication
    /// order (canonical within the batch, then sequential).
    case layerStarted(
        layer: VerificationLayer, ordinal: Int, totalLayers: Int,
        completedLayers: [LayerResult])
    /// A layer's result was published (the parallel batch publishes its
    /// results in canonical order once the batch completes).
    case layerFinished(layer: VerificationLayer, ordinal: Int, result: LayerResult)
}

/// The post-sequential checks' shared pass over the output (`OutputRecheck`):
/// the observations keyed by index into the run's full request list, and
/// the pass's wall-clock, attributed to the duration of the first check that
/// reads the pass (a later check that reads it folds the same observations
/// at no time of its own).
struct PostSequentialBatch: Sendable {
    let observations: [RecheckObservation]
    let seconds: Double
}

/// The verification schedule: the page-count integrity gate, the mode's
/// layer list grouped by execution phase, the parallel base batch on one
/// document instance per layer, the sequential phases in order, the
/// canonical assembly and the aggregate verdict.
///
/// This is the one schedule the product (`PipelineCoordinator`) and the
/// corpus harness (`VerificationCorpusRunnerTests`) run. Every parameter is
/// an engine type; the caller supplies the loaded output document, the
/// per-layer document provisioning (the app opens them off the main actor,
/// the harness inline) and an event sink. The function inherits its
/// caller's isolation (`NonisolatedNonsendingByDefault`): called from the
/// main actor it runs there between layer dispatches, so the sink may
/// touch main-actor state synchronously; the layers themselves run
/// `@concurrent` on the global executor as before.
public struct VerificationOrchestrator: Sendable {
    public let verifier: VerificationEngine
    /// A test's replacement for the shared output pass. Nil from the public
    /// initializer: `run` then calls `observeOutput` itself.
    let outputPassStandIn: OutputPassStandIn?

    public init(verifier: VerificationEngine = VerificationEngine()) {
        self.verifier = verifier
        self.outputPassStandIn = nil
    }

    /// The shared output pass's shape, for a test's replacement.
    typealias OutputPassStandIn =
        @Sendable (SendablePDFDocument, [SearchRecheckRequest]) async throws -> PostSequentialBatch?

    /// For tests: the schedule with the shared output pass replaced.
    init(verifier: VerificationEngine = VerificationEngine(),
         outputPassStandIn: @escaping OutputPassStandIn) {
        self.verifier = verifier
        self.outputPassStandIn = outputPassStandIn
    }

    /// The page-count integrity gate, run BEFORE any layer. The redacted
    /// output must carry exactly one page per source page; a mismatch means
    /// reconstruction dropped or duplicated a page — possibly in a previous
    /// process on the verify-only resume path, where the in-process
    /// written-page-count postcondition cannot help. Returns one explicit
    /// FAIL-layer report when the counts differ, nil when they match. Page
    /// counts only — never document content.
    public static func pageCountMismatchReport(
        sourcePageCount: Int,
        outputPageCount: Int,
        perPageModes: [PipelineMode],
        perPageFallbackReasons: [TextLayerDetector.FallbackReason?]
    ) -> VerificationReport? {
        guard sourcePageCount != outputPageCount else { return nil }
        let failLayer = LayerResult(
            name: "Page Count Check",
            symbolName: "exclamationmark.triangle",
            status: .fail("Output has \(outputPageCount) \(outputPageCount == 1 ? "page" : "pages"); source has \(sourcePageCount)."),
            shortDescription: "Output page count does not match the source document.",
            detailDescription: "The redacted output has \(outputPageCount) \(outputPageCount == 1 ? "page" : "pages") but the source document has \(sourcePageCount). Verification stopped before the layer checks because the page counts must match.",
            pageReferences: nil,
            durationSeconds: 0
        )
        return VerificationReport(
            layers: [failLayer],
            overallStatus: .fail("Output page count does not match the source document."),
            durationSeconds: 0,
            perPageModes: perPageModes,
            perPageFallbackReasons: perPageFallbackReasons,
            pageCount: perPageModes.count
        )
    }

    /// Run every verification layer of `pipelineMode` against
    /// `outputDocument` and return the report.
    ///
    /// The schedule is the mode's layer list grouped by execution phase
    /// (`VerificationLayer.phase`) — identity, never index arithmetic. The
    /// parallel base batch (Text Extraction, OCR, Binary String Search) runs
    /// via a task group —
    /// independent reads against the output document with no shared mutable
    /// state, each layer on its own document instance from
    /// `provisionLayerDocuments` (nil ⇒ the batch runs sequentially on the
    /// shared instance). Structure and Metadata run sequentially after
    /// because both parse the `PDFDocument` catalog; concurrent
    /// CGPDFDictionary traversal would contend on the same catalog handle.
    /// The post-sequential checks (the Search
    /// Re-check, then the Detection Sweep) run last over ONE shared pass of
    /// the output (`OutputRecheck`: page-parallel at Layer 2's width, never
    /// overlapped with Layer 2's own Vision pass), each folding its own
    /// requests from that pass; the two results publish in canonical order.
    /// The pass runs once, after the start of the first of them that reads
    /// it is announced (the Search Re-check for a typed search, the
    /// Detection Sweep for a Scan), so the progress shown during the pass
    /// names and counts the check it serves.
    /// With `sourceDocument` (the original, the caller's own copy) the
    /// Search Re-check also re-runs each applied request on the original
    /// pages and fails a box that leaves part of its match uncovered. With
    /// `record` (the run's record) Box Fill reads the record's boxes; without
    /// it, Box Fill is skipped.
    ///
    /// The report lists every layer in canonical order: the results UI
    /// labels rows by ordinal position. A cancellation checkpoint precedes
    /// every dispatch and the final assembly, so a cancel landing after the
    /// last layer folded its `CancellationError` into a `.skipped` result
    /// still surfaces as a thrown `CancellationError` rather than a report.
    public func run(
        outputDocument: SendablePDFDocument,
        sourcePageCount: Int,
        regions: [Int: [RedactionRegion]],
        sensitiveTerms: [SensitiveTerm],
        pipelineMode: PipelineMode,
        filterDigests: [PageFilterDigest?],
        perPageModes: [PipelineMode],
        perPageFallbackReasons: [TextLayerDetector.FallbackReason?],
        appliedSearches: [SearchRecheckRequest],
        manualRegionsWithoutText: Int = 0,
        notLookedFor: WordsNotLookedFor = WordsNotLookedFor(),
        sourceDocument: SendablePDFDocument? = nil,
        record: RunRecord? = nil,
        provisionLayerDocuments: ([VerificationLayer]) async -> [VerificationLayer: SendablePDFDocument]?,
        events: (VerificationRunEvent) -> Void
    ) async throws -> VerificationReport {
        if let gate = Self.pageCountMismatchReport(
            sourcePageCount: sourcePageCount,
            outputPageCount: outputDocument.document.pageCount,
            perPageModes: perPageModes,
            perPageFallbackReasons: perPageFallbackReasons
        ) {
            return gate
        }
        // Equal counts of zero pass the gate, and every per-page check then
        // reads nothing: an output with no pages is not verified, so the
        // run ends with the error raised for an output that cannot be
        // loaded, never a report.
        guard outputDocument.document.pageCount > 0 else {
            throw PipelineError.verificationError(.engineCrash(check: nil))
        }

        // `layers` is the canonical (report) order; the count is derived.
        let layers = verifier.layers(for: pipelineMode)
        let globalLayerCount = layers.count
        // Published progress: results in completion order (the progress UI
        // reads `completedLayers` incrementally). The REPORT is assembled in
        // canonical order from `resultsByLayer` once every phase has run, so
        // a layer that completes early in the parallel batch still lands at
        // its ordinal in the results list.
        var completedLayers: [LayerResult] = []
        var resultsByLayer: [VerificationLayer: LayerResult] = [:]
        let startTime = CFAbsoluteTimeGetCurrent()

        let parallelBaseLayers = layers.filter { $0.phase == .parallelBase }
        let catalogLayers = layers.filter { $0.phase == .catalogSequential }
        let sandwichLayers = layers.filter { $0.phase == .sandwichSequential }
        let postLayers = layers.filter { $0.phase == .postSequential }

        // The redacted terms that the shared output pass alone can read:
        // asked there, behind the run's own requests, and answered on Text
        // Recognition's row. Only when a check of this run has the pass made.
        let accented = AccentedTerms(among: sensitiveTerms)
        let accentedRequests = postLayers.contains { Self.readsTheOutputPass($0, appliedSearches) }
            ? accented.requests : []
        let passRequests = appliedSearches + accentedRequests
        let notLookedFor = accentedRequests.isEmpty ? notLookedFor : accented.leftOut(of: notLookedFor)
        // 1-based ordinal in the mode's order (the progress and row label).
        func ordinal(_ layer: VerificationLayer) -> Int {
            (layers.firstIndex(of: layer) ?? 0) + 1
        }

        // --- Parallel base batch ---
        if let firstLayer = parallelBaseLayers.first {
            try Task.checkCancellation()
            // Surface the first parallel-batch layer before the parallel
            // dispatch so the progress indicator stays continuous; per-layer
            // completions still publish as each layer lands below.
            events(.layerStarted(
                layer: firstLayer, ordinal: ordinal(firstLayer),
                totalLayers: globalLayerCount, completedLayers: completedLayers))

            let perLayerDocs = await provisionLayerDocuments(parallelBaseLayers)
            let parallelResults = try await collectParallelBaseLayerResults(
                layers: parallelBaseLayers,
                shared: outputDocument,
                perLayerDocuments: perLayerDocs,
                sourcePageCount: sourcePageCount,
                regions: regions,
                sensitiveTerms: sensitiveTerms,
                pipelineMode: pipelineMode,
                filterDigests: filterDigests,
                perPageModes: perPageModes,
                manualRegionsWithoutText: manualRegionsWithoutText,
                notLookedFor: notLookedFor
            )

            // Canonical order within the batch so the announcements and the
            // published progress read ascending.
            let orderedParallel = parallelResults.sorted { ordinal($0.0) < ordinal($1.0) }
            for (layer, result) in orderedParallel {
                resultsByLayer[layer] = result
                completedLayers.append(result)
                events(.layerFinished(layer: layer, ordinal: ordinal(layer), result: result))
            }
        }

        // --- Sequential phases: catalog readers → sandwich checks ---
        for phaseLayers in [catalogLayers, sandwichLayers] {
            for layer in phaseLayers {
                try Task.checkCancellation()
                events(.layerStarted(
                    layer: layer, ordinal: ordinal(layer),
                    totalLayers: globalLayerCount, completedLayers: completedLayers))

                let result = await verifier.runLayer(
                    layer,
                    outputDocument: outputDocument,
                    sourcePageCount: sourcePageCount,
                    regions: regions,
                    sensitiveTerms: sensitiveTerms,
                    pipelineMode: pipelineMode,
                    filterDigests: filterDigests,
                    perPageModes: perPageModes,
                    manualRegionsWithoutText: manualRegionsWithoutText,
                    // Box Fill reads the record's boxes.
                    record: record
                )
                resultsByLayer[layer] = result
                completedLayers.append(result)
                events(.layerFinished(layer: layer, ordinal: ordinal(layer), result: result))
            }
        }

        // --- Post-sequential batch: one pass over the output, one fold per layer ---
        // The pass runs once, after the start of the first check that reads
        // it: the progress shown for the whole pass is that check's, and the
        // pass's wall-clock rides its row. A later check that reads the pass
        // folds the same observations at no time of its own. A check that
        // reads no pass is handed none, and returns before it would run one.
        var observed: PostSequentialBatch?
        if !postLayers.isEmpty {
            var passRan = false
            for layer in postLayers {
                try Task.checkCancellation()
                events(.layerStarted(
                    layer: layer, ordinal: ordinal(layer),
                    totalLayers: globalLayerCount, completedLayers: completedLayers))

                var batch = observed.map {
                    PostSequentialBatch(observations: $0.observations, seconds: 0)
                }
                if !passRan, Self.readsTheOutputPass(layer, appliedSearches) {
                    passRan = true
                    // The product calls the pass directly: `observeOutput`
                    // is `@concurrent`, so it runs off the caller's actor.
                    if let outputPassStandIn {
                        observed = try await outputPassStandIn(outputDocument, passRequests)
                    } else {
                        observed = try await Self.observeOutput(outputDocument, requests: passRequests)
                    }
                    batch = observed
                }

                let result = await verifier.runLayer(
                    layer,
                    outputDocument: outputDocument,
                    sourcePageCount: sourcePageCount,
                    regions: regions,
                    sensitiveTerms: sensitiveTerms,
                    pipelineMode: pipelineMode,
                    filterDigests: filterDigests,
                    perPageModes: perPageModes,
                    appliedSearches: appliedSearches,
                    manualRegionsWithoutText: manualRegionsWithoutText,
                    notLookedFor: notLookedFor,
                    batch: batch,
                    sourceDocument: sourceDocument
                )
                resultsByLayer[layer] = result
                completedLayers.append(result)
                events(.layerFinished(layer: layer, ordinal: ordinal(layer), result: result))
            }
        }

        // The pass's answer for the accented terms joins Text Recognition's
        // result. The check has finished by then, so its event is not sent
        // again; the report has the joined result.
        if !accentedRequests.isEmpty, let result = resultsByLayer[.ocrCheck] {
            let asked = appliedSearches.count..<passRequests.count
            let answer = observed.map { AccentedTerms.answer(from: $0.observations, at: asked) }
                ?? AccentedTerms.Answer(unanswered: true)
            let wholeTerms = observed.map { AccentedTerms.wholeTerms(in: $0.observations, at: asked) } ?? [:]
            resultsByLayer[.ocrCheck] = AccentedTerms.result(result, adding: answer, wholeTerms: wholeTerms)
        }

        // Final cancellation checkpoint before the report is constructed.
        try Task.checkCancellation()

        return try assembleReport(
            layers: layers,
            resultsByLayer: resultsByLayer,
            durationSeconds: CFAbsoluteTimeGetCurrent() - startTime,
            perPageModes: perPageModes,
            perPageFallbackReasons: perPageFallbackReasons
        )
    }

    /// The report from the schedule and the results the phases stored: one
    /// result per scheduled check, in the schedule's (canonical) order. A
    /// scheduled check that stored no result ends the run with the error
    /// raised for an output that cannot be verified, naming that check,
    /// never a report that lists fewer checks than were scheduled.
    func assembleReport(
        layers: [VerificationLayer],
        resultsByLayer: [VerificationLayer: LayerResult],
        durationSeconds: Double,
        perPageModes: [PipelineMode],
        perPageFallbackReasons: [TextLayerDetector.FallbackReason?]
    ) throws -> VerificationReport {
        var orderedResults: [LayerResult] = []
        orderedResults.reserveCapacity(layers.count)
        for layer in layers {
            guard let result = resultsByLayer[layer] else {
                throw PipelineError.verificationError(.engineCrash(check: layer))
            }
            orderedResults.append(result)
        }
        return VerificationReport(
            layers: orderedResults,
            overallStatus: verifier.aggregateStatus(orderedResults),
            durationSeconds: durationSeconds,
            perPageModes: perPageModes,
            perPageFallbackReasons: perPageFallbackReasons,
            pageCount: perPageModes.count
        )
    }

    /// The one output pass the post-sequential checks share: every request
    /// on every page through the shared runner, off the caller's actor (the
    /// page extraction reads the output document, which has one reader at
    /// a time — this pass, between the sequential layers). Nil only when
    /// nothing was requested (each layer then reports NOT APPLICABLE without
    /// a pass). What the pass throws (a cancellation) is thrown to the
    /// caller, never turned into a missing batch.
    @concurrent static func observeOutput(
        _ outputDocument: SendablePDFDocument, requests: [SearchRecheckRequest]
    ) async throws -> PostSequentialBatch? {
        guard !requests.isEmpty else { return nil }
        let start = CFAbsoluteTimeGetCurrent()
        let observations = try await OutputRecheck().observe(
            outputDocument: outputDocument, requests: requests)
        return PostSequentialBatch(
            observations: observations, seconds: CFAbsoluteTimeGetCurrent() - start)
    }

    /// Whether `layer` reads the shared output pass for `requests`: each
    /// post-sequential check's own rule (a typed search is the Search
    /// Re-check's, a Scan the Detection Sweep's). No other layer reads it.
    static func readsTheOutputPass(
        _ layer: VerificationLayer, _ requests: [SearchRecheckRequest]
    ) -> Bool {
        switch layer {
        case .searchRecheck: SearchRecheck.readsTheOutputPass(requests)
        case .detectionSweep: DetectionSweep.readsTheOutputPass(requests)
        default: false
        }
    }

    /// Run the parallel base-layer batch and return the `(layer, result)`
    /// pairs in completion order. Each parallel layer runs against its own
    /// instance from `perLayerDocuments`; `shared` is only a defensive
    /// fallback for an absent map entry (the map is complete whenever
    /// provisioning succeeded). A nil map means provisioning failed (e.g.
    /// the output file was purged mid-run): the same layers then run
    /// SEQUENTIALLY on the shared instance — sequential access on one
    /// document is the sound original contract (PDFPageData.swift). Never
    /// concurrent-shared.
    public func collectParallelBaseLayerResults(
        layers: [VerificationLayer],
        shared: SendablePDFDocument,
        perLayerDocuments: [VerificationLayer: SendablePDFDocument]?,
        sourcePageCount: Int,
        regions: [Int: [RedactionRegion]],
        sensitiveTerms: [SensitiveTerm],
        pipelineMode: PipelineMode,
        filterDigests: [PageFilterDigest?],
        perPageModes: [PipelineMode],
        manualRegionsWithoutText: Int = 0,
        notLookedFor: WordsNotLookedFor = WordsNotLookedFor()
    ) async throws -> [(VerificationLayer, LayerResult)] {
        guard let perLayerDocuments else {
            // Debug-only diagnostic; no Phase change, no PipelineError, no
            // user string.
            #if DEBUG
            Logger(subsystem: "com.resecta.app", category: "verification").debug(
                "per-layer verification document provisioning failed; running base layers sequentially on the shared document"
            )
            #endif
            var collected: [(VerificationLayer, LayerResult)] = []
            for layer in layers {
                let result = await verifier.runLayer(
                    layer,
                    outputDocument: shared,
                    sourcePageCount: sourcePageCount,
                    regions: regions,
                    sensitiveTerms: sensitiveTerms,
                    pipelineMode: pipelineMode,
                    filterDigests: filterDigests,
                    perPageModes: perPageModes,
                    manualRegionsWithoutText: manualRegionsWithoutText,
                    notLookedFor: notLookedFor
                )
                collected.append((layer, result))
            }
            return collected
        }

        let verifier = self.verifier
        return try await withThrowingTaskGroup(of: (VerificationLayer, LayerResult).self) { group in
            for layer in layers {
                let layerDoc = perLayerDocuments[layer] ?? shared
                group.addTask {
                    let result = await verifier.runLayer(
                        layer,
                        outputDocument: layerDoc,
                        sourcePageCount: sourcePageCount,
                        regions: regions,
                        sensitiveTerms: sensitiveTerms,
                        pipelineMode: pipelineMode,
                        filterDigests: filterDigests,
                        perPageModes: perPageModes,
                        manualRegionsWithoutText: manualRegionsWithoutText,
                        notLookedFor: notLookedFor
                    )
                    return (layer, result)
                }
            }
            var collected: [(VerificationLayer, LayerResult)] = []
            for try await pair in group {
                collected.append(pair)
            }
            return collected
        }
    }
}
