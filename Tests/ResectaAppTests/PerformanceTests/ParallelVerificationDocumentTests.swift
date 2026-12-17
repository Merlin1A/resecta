import Testing
import Foundation
import PDFKit
@testable import ResectaApp
@testable import RedactionEngine

// Guard suite for the per-layer `PDFDocument` provisioning of the
// parallel verification base batch. Each test makes the call the app's
// verification step makes (`PipelineRunner.verify`): the engine's
// `VerificationOrchestrator.run`, handed the app's own provisioning
// (`PipelineCoordinator.provisionLayerDocumentsOffMainActor` over the
// output file), with a spy verifier in place of the default one.
//
// The race these guards stand in for is nondeterministic, so the proof bar is
// a STRUCTURAL assertion on the production dispatch — which `PDFDocument`
// instance each `runLayer` call receives — not on race manifestation. G1 is
// red while the batch fans any layer onto the shared document or hands two
// layers one instance, and green once each layer gets its own instance; G1b
// pins the sequential-on-shared fallback when per-layer provisioning fails.

/// Thread-safe collector for the `onRunLayerDispatch` spy. `nonisolated` so the
/// `@Sendable` spy can call it off MainActor (the app target defaults to
/// MainActor isolation, SE-0466); the spy fires from the concurrent fan-out, so
/// appends are lock-guarded.
private nonisolated final class DispatchRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var pairs: [(layer: Int, doc: ObjectIdentifier)] = []
    func record(_ layer: Int, _ doc: ObjectIdentifier) {
        lock.lock(); pairs.append((layer, doc)); lock.unlock()
    }
    var snapshot: [(layer: Int, doc: ObjectIdentifier)] {
        lock.lock(); defer { lock.unlock() }; return pairs
    }
}

@Suite("Per-Layer Verification Documents", .tags(.critical, .coordination))
@MainActor
struct ParallelVerificationDocumentTests {

    private static let mode: PipelineMode = .secureRasterization

    // MARK: - G1: distinct instances per parallel layer

    @Test("Each parallel base layer is dispatched against its own PDFDocument instance")
    func parallelBaseLayersReceiveDistinctDocumentInstances() async throws {
        let url = try makeOutputFixtureURL(pages: 3)
        defer { try? FileManager.default.removeItem(at: url) }

        guard let doc = PDFDocument(url: url) else {
            Issue.record("Failed to load output fixture"); return
        }
        let wrapped = SendablePDFDocument(doc)
        let schedule = VerificationEngine().layers(for: Self.mode)
        let parallelOrdinals = Self.parallelOrdinals(in: schedule)
        #expect(parallelOrdinals.count == 3,
                "the secure schedule's parallel batch is Text Extraction, OCR and Binary String Search")

        let recorder = DispatchRecorder()
        let report = try await runAsTheAppDoes(
            outputURL: url, shared: wrapped, recorder: recorder)

        // One dispatch per parallel layer, each on its own instance.
        let parallel = recorder.snapshot.filter { parallelOrdinals.contains($0.layer) }
        #expect(parallel.count == parallelOrdinals.count,
                "expected one dispatch per parallel layer, got \(parallel.count)")
        #expect(Set(parallel.map(\.layer)) == parallelOrdinals,
                "every parallel layer is dispatched, at its ordinal in the mode's order")

        // Distinct instances: pairwise distinct AND none equal to the shared doc.
        let identities = parallel.map(\.doc)
        let uniqueIdentities = Set(identities)
        #expect(uniqueIdentities.count == parallelOrdinals.count,
                "parallel layers must each receive a distinct PDFDocument instance (got \(uniqueIdentities.count) distinct of \(parallelOrdinals.count))")
        let sharedID = ObjectIdentifier(wrapped.document)
        #expect(!identities.contains(sharedID),
                "no parallel layer may run against the shared verification document")

        // Every other layer runs after the batch, on the shared document.
        let sequential = recorder.snapshot.filter { !parallelOrdinals.contains($0.layer) }
        #expect(sequential.count == schedule.count - parallelOrdinals.count)
        #expect(sequential.allSatisfy { $0.doc == sharedID },
                "the layers after the parallel batch read the shared document")

        // The report lists every layer once, in the mode's order, each
        // result stamped with its layer's identity and name.
        let stamped: [VerificationLayer?] = report.layers.map(\.layer)
        let expected: [VerificationLayer?] = schedule
        #expect(stamped == expected)
        #expect(report.layers.allSatisfy { $0.name == $0.layer?.name })

        // Cross-instance result parity vs a sequential reference on the shared doc.
        let reference = try await sequentialReference(
            layers: parallelOrdinals.sorted().map { schedule[$0] }, shared: wrapped,
            sourcePageCount: doc.pageCount)
        for (layer, status) in reference {
            let ran = report.layers.first(where: { $0.layer == layer })?.status
            #expect(ran == status,
                    "\(layer.name) status must match the sequential reference run")
        }
    }

    // MARK: - G1b: provisioning failure → sequential on shared

    @Test("Per-layer provisioning failure falls back to sequential execution on the shared doc")
    func provisioningFailureFallsBackToSequentialOnSharedDoc() async throws {
        // A valid shared doc for the layers to run against, but a non-existent
        // output URL so the app's per-layer `PDFDocument(url:)` provisioning fails.
        let sharedURL = try makeOutputFixtureURL(pages: 3)
        defer { try? FileManager.default.removeItem(at: sharedURL) }
        guard let doc = PDFDocument(url: sharedURL) else {
            Issue.record("Failed to load shared fixture"); return
        }
        let wrapped = SendablePDFDocument(doc)
        let missingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("cf-s1-missing-\(UUID().uuidString).pdf")
        let provisioned = await PipelineCoordinator.provisionLayerDocumentsOffMainActor(
            missingURL, layers: [.textExtraction])
        #expect(provisioned == nil,
                "the app's provisioning reports failure for an output that cannot be opened")

        let schedule = VerificationEngine().layers(for: Self.mode)
        let parallelOrdinals = Self.parallelOrdinals(in: schedule)
        let recorder = DispatchRecorder()
        let report = try await runAsTheAppDoes(
            outputURL: missingURL, shared: wrapped, recorder: recorder)

        // Fallback: every layer ran against the shared instance, all present, no throw.
        let sharedID = ObjectIdentifier(wrapped.document)
        let parallel = recorder.snapshot.filter { parallelOrdinals.contains($0.layer) }
        #expect(parallel.count == parallelOrdinals.count)
        #expect(parallel.allSatisfy { $0.doc == sharedID },
                "on provisioning failure every parallel layer must run against the shared doc")
        #expect(recorder.snapshot.count == schedule.count)
        #expect(recorder.snapshot.allSatisfy { $0.doc == sharedID },
                "on provisioning failure every layer must run against the shared doc")
        let stamped: [VerificationLayer?] = report.layers.map(\.layer)
        let expected: [VerificationLayer?] = schedule
        #expect(stamped == expected,
                "all layer results must be present after fallback")
    }

    // MARK: - Helpers

    /// The zero-based ordinals, in the mode's order, of the parallel batch.
    private static func parallelOrdinals(in schedule: [VerificationLayer]) -> Set<Int> {
        Set(schedule.indices.filter { schedule[$0].phase == .parallelBase })
    }

    /// The app's verification call (`PipelineRunner.verify`): the engine's
    /// schedule over `shared`, each parallel layer's document provisioned
    /// by the app from `outputURL`. The spy verifier records every
    /// dispatch; it is set on the verifier VALUE before it crosses into the
    /// orchestrator, so the per-task copies the fan-out makes carry it.
    private func runAsTheAppDoes(
        outputURL: URL, shared: SendablePDFDocument, recorder: DispatchRecorder
    ) async throws -> VerificationReport {
        var verifier = VerificationEngine()
        verifier.onRunLayerDispatch = { layer, id in recorder.record(layer, id) }
        let pageCount = shared.document.pageCount
        return try await VerificationOrchestrator(verifier: verifier).run(
            outputDocument: shared,
            sourcePageCount: pageCount,
            regions: [:],
            sensitiveTerms: [],
            pipelineMode: Self.mode,
            filterDigests: [],
            perPageModes: Array(repeating: Self.mode, count: pageCount),
            perPageFallbackReasons: Array(repeating: nil, count: pageCount),
            appliedSearches: [],
            provisionLayerDocuments: { layers in
                await PipelineCoordinator.provisionLayerDocumentsOffMainActor(
                    outputURL, layers: layers)
            },
            events: { _ in }
        )
    }

    private func sequentialReference(
        layers: [VerificationLayer], shared: SendablePDFDocument,
        sourcePageCount: Int
    ) async throws -> [VerificationLayer: VerificationStatus] {
        let verifier = VerificationEngine()
        var out: [VerificationLayer: VerificationStatus] = [:]
        for layer in layers {
            let result = await verifier.runLayer(
                layer,
                outputDocument: shared,
                sourcePageCount: sourcePageCount,
                regions: [:],
                sensitiveTerms: [],
                pipelineMode: Self.mode,
                filterDigests: [],
                perPageModes: Array(repeating: Self.mode, count: sourcePageCount)
            )
            out[layer] = result.status
        }
        return out
    }

    private func makeOutputFixtureURL(pages: Int) throws -> URL {
        let data = makeMultiPagePDFData(pages: pages)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("cf-s1-output-\(UUID().uuidString).pdf")
        try data.write(to: url)
        return url
    }
}
