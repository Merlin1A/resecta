import Foundation
import CoreGraphics
import PDFKit
import Testing
import CryptoKit
@testable import RedactionEngine

// H2.2 — the verification corpus runner (1.2 instrumentation plan §4).
//
// For each (document × region set) this suite runs the REDACTION
// pipeline the way `PipelineCoordinator` runs it — `buildPDFPageData` region
// floor + per-page mode selection, `PageRasterizer` with the one half-DPI
// retry, `PDFStreamReconstructor` in append order, the written-page-count
// postcondition — then runs `VerificationEngine.runLayer` over the output in
// the APP's grouping order (page-count gate first; parallel base batch
// [0,1,2(,9)] with one PDFDocument instance per parallel layer; sequential
// [3,4]; sandwich [5..8]; deferred Layer-10 append; `aggregateStatus`), and
// writes output.pdf + report JSON (H2.1 serializer) + regions.json per cell
// for the H2.3 oracle runner (`verify_oracle.py`).
//
// MIRRORING RISK acknowledged (plan §4): this reimplements ~100 lines of
// `PipelineCoordinator` orchestration in the engine test target. The packet
// sim-walkthrough parity check (post-rider) asserts per-layer status parity
// between this runner and the app.
//
// n per cell: the redaction runs once; VERIFICATION runs n=3 sweeps against
// the same output (n=1 in the full-apply mode). Layers other than the two
// Vision-dependent ones (OCR Check; the Detection Sweep on rasterized
// output) must report identically across sweeps — asserted on the
// duration-free layer tuple. The per-sweep statuses are all recorded for
// downstream min/median/max treatment.
//
// Every cell carries the run's sweep request (every detector at the
// balanced preset), so the Detection Sweep row reads every output. The
// FULL-APPLY mode (RESECTA_VERIFY_FULL_APPLY=1) instead seeds every
// manifest document from its own source scan at the balanced preset,
// redacts every hit, and verifies with the applied scan beside the sweep —
// the sweep's residual on fully-applied output, per cell and per category
// (`sweep.json`), Secure Rasterization.
//
// Region sets (plan §4): `all-must-fire` (every GT `must_fire` box, rect),
// `seeded-subset` (k boxes, seeded PRNG), and for the documents in the
// repository `placed` and `placed-cover-other-words` (the boxes Search places
// for the first value of each category, with each page's read, so the ink
// check and the Search Re-check run; the second with the switch on).
// Documents without drawable GT run bespoke
// sets recorded in regions.json (`seeded-grid` for the statement,
// `painted-bars` verify-only for the fill-hallucination artifact, `factory`
// for the RawPDFBuilder adversarial set).
//
// Every cell runs in Secure Rasterization, the only mode the app exports in.
// A run fails unless it holds exactly the cells it owes (`expectedCells`): a
// document or its ground truth that cannot be read is a failure, not a skip.
//
// MEASUREMENT HARNESS: env-gated (RESECTA_VERIFY_OUT / RESECTA_DOCS_ROOT,
// plus the TEST_RUNNER_-prefixed forms xcodebuild forwards). Never in the
// batched gate. All fixtures are synthetic with public values manifests —
// matched text is emitted (D31 precedent).

@Suite("H2.2 verification corpus runner (standing emitter)", .serialized)
struct VerificationCorpusRunnerTests {

    // MARK: - Env gate (G8BaselineHarnessTests pattern)

    static func verifyOut() -> String? {
        let env = ProcessInfo.processInfo.environment
        if let p = env["RESECTA_VERIFY_OUT"], !p.isEmpty { return p }
        if let p = env["TEST_RUNNER_RESECTA_VERIFY_OUT"], !p.isEmpty { return p }
        return nil
    }
    static func docsRoot() -> String? {
        let env = ProcessInfo.processInfo.environment
        if let p = env["RESECTA_DOCS_ROOT"], !p.isEmpty { return p }
        if let p = env["TEST_RUNNER_RESECTA_DOCS_ROOT"], !p.isEmpty { return p }
        return nil
    }
    /// The full-apply measurement mode (see the header).
    static func fullApply() -> Bool {
        let env = ProcessInfo.processInfo.environment
        return env["RESECTA_VERIFY_FULL_APPLY"] == "1"
            || env["TEST_RUNNER_RESECTA_VERIFY_FULL_APPLY"] == "1"
    }
    /// Optional comma-separated doc-id filter (smoke runs / partial re-runs).
    static func onlyDocs() -> Set<String>? {
        let env = ProcessInfo.processInfo.environment
        let raw = env["RESECTA_VERIFY_ONLY_DOCS"]
            ?? env["TEST_RUNNER_RESECTA_VERIFY_ONLY_DOCS"]
        guard let raw, !raw.isEmpty else { return nil }
        return Set(raw.split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespaces)
        })
    }

    // MARK: - Cell execution

    struct CellInput {
        let docId: String
        let data: Data
        let docSHA: String
        let regionSet: RegionSetSpec
        let regionSource: String
        let expectedVisible: [String]
        let notes: String
        /// Verify-only: the input IS the output artifact (fill-hallucination).
        let verifyOnly: Bool
        /// Terms override for non-GT sets (factories). Nil = derive from seeds.
        let termsOverride: [SensitiveTerm]?
        /// The full-apply set: the source scan's results, all applied.
        var appliedScan: [SearchResult]? = nil
        /// The user password of a locked document; nil for a plain one.
        var password: String? = nil
        /// For a locked twin of a plain document: the plain cell's doc id.
        /// The compare asserts the twin's output bytes equal the plain cell's.
        var plainTwinId: String? = nil
        /// The boxes are placed by typing these values into Search, not drawn
        /// from the region set's seeds.
        var placedValues: [String]? = nil
        /// The run's Cover Other Words switch; read for placed boxes only.
        var switchOn = false
    }

    /// Run one (doc × region set) cell end-to-end and write its evidence
    /// files. Returns the reason when the cell could not run, else nil.
    static func runCell(_ input: CellInput, out: String) async throws -> String? {
        let cell = cellName(input.docId, input.regionSet.name)
        let cellDir = "\(out)/\(cell)"
        try FileManager.default.createDirectory(
            atPath: cellDir, withIntermediateDirectories: true)
        let outputURL = URL(fileURLWithPath: "\(cellDir)/output.pdf")

        guard let doc = PDFDocument(data: input.data) else {
            return "PDFDocument(data:) failed"
        }
        // Import mirror: the lock gate. A locked document opens with the
        // cell's password; one that does not unlock is skipped, as the app
        // refuses it.
        if doc.isLocked {
            guard let password = input.password, doc.unlock(withPassword: password) else {
                return "unlock failed"
            }
        }
        let hasHiddenOCG = documentHasHiddenOCG(doc)

        // Import mirror: per-page text-layer classification.
        var status: [Int: TextLayerStatus] = [:]
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            status[i] = TextLayerDetector.detectTextLayer(page)
        }
        let statusNames: [String] = (0..<doc.pageCount).map {
            switch status[$0] {
            case .rich: "rich"
            case .sparse: "sparse"
            case Optional.none, .some(.none): "none"
            }
        }

        // Regions with the floor mirror; record drops.
        var placed: PlacedBoxes?
        if let values = input.placedValues { placed = await placedBoxes(typing: values, in: doc) }
        let seeds = placed?.boxes.map(\.seed) ?? input.regionSet.seeds
        var regionsByPage: [Int: [RedactionRegion]] = [:]
        var regionRows: [RegionRow] = []
        var floorDropped: [String] = placed?.dropped ?? []
        for (index, seed) in seeds.enumerated() {
            guard seed.page >= 0, seed.page < doc.pageCount else {
                floorDropped.append("\(seed.gtId) (page out of range)")
                continue
            }
            guard let region = placed?.boxes[index].region
                    ?? Self.region(from: seed, polygon: input.regionSet.polygon) else {
                floorDropped.append(seed.gtId)
                continue
            }
            regionsByPage[seed.page, default: []].append(region)
            regionRows.append(RegionRow(
                page: seed.page,
                rect: [r6(region.normalizedRect.origin.x),
                       r6(region.normalizedRect.origin.y),
                       r6(region.normalizedRect.width),
                       r6(region.normalizedRect.height)],
                polygon: input.regionSet.polygon,
                gt_id: seed.gtId.isEmpty ? nil : seed.gtId,
                value: seed.value.isEmpty ? nil : seed.value,
                category: seed.category.isEmpty ? nil : seed.category))
        }

        // Sub-threshold guard mirror: the app refuses a run with no
        // effective redactions.
        if regionsByPage.values.allSatisfy({ $0.isEmpty }) && !input.verifyOnly {
            return "no effective regions after the floor"
        }

        // The manual regions (the value-less seeds) add their captured words
        // on rich pages and are counted on every other page — the app's
        // run-entry rule, mirrored in `manualRegionTerms`.
        let manual = manualRegionTerms(
            seeds: seeds, doc: doc, polygon: input.regionSet.polygon,
            textLayerStatus: status)
        let terms = mergeTerms(
            input.termsOverride ?? sensitiveTerms(for: seeds), manual.terms)

        // --- Redaction (or verify-only passthrough) ---
        let clock = ContinuousClock()
        let redactionStart = clock.now
        let outcome: RedactionOutcome
        var record: RunRecord?
        if input.verifyOnly {
            try input.data.write(to: outputURL, options: .atomic)
            outcome = RedactionOutcome(
                filterDigests: Array(repeating: nil, count: doc.pageCount),
                perPageModes: Array(repeating: .secureRasterization,
                                    count: doc.pageCount),
                perPageFallbackReasons: Array(repeating: nil,
                                              count: doc.pageCount))
        } else {
            var reads: [Int: RunRecord.PageRead] = [:]
            if placed != nil {
                reads = await RunRecord.PageRead.reads(
                    of: SendablePDFDocument(doc), pages: regionsByPage.keys.sorted(), hasHiddenOCG: hasHiddenOCG)
            }
            let pages = buildPages(
                doc: doc, effectiveMode: .secureRasterization, regionsByPage: regionsByPage,
                textLayerStatus: status, hasHiddenOCG: hasHiddenOCG,
                switchOn: input.switchOn, reads: reads)
            outcome = try await runRedaction(pages: pages, outputURL: outputURL)
            record = Self.record(pages: pages, outcome: outcome)
        }
        let redactionElapsed = clock.now - redactionStart
        let redactionSeconds = Double(redactionElapsed.components.seconds)
            + Double(redactionElapsed.components.attoseconds) / 1e18

        // --- The applied searches: the typed ones of a placed cell, the
        // applied scan on the full-apply set, then the run's sweep ---
        var appliedSearches: [SearchRecheckRequest] = placed?.searches ?? []
        if let scan = input.appliedScan {
            appliedSearches.append(Self.appliedScanRequest(
                results: scan,
                appliedCount: regionsByPage.values.reduce(0) { $0 + $1.count },
                appliedPages: Set(regionsByPage.filter { !$0.value.isEmpty }.keys)))
        }
        appliedSearches.append(Self.sweepRequest())

        // --- Verification: n = 3 sweeps against the same output (1 on the
        // full-apply set) ---
        let sweepCount = Self.fullApply() ? 1 : 3
        var overallPerSweep: [String] = []
        var layerStatusPerSweep: [[String]] = []
        var identityPerSweep: [[String]] = []
        var firstReport: VerificationReport?
        for sweep in 1...sweepCount {
            let report = try await runVerificationSweep(
                outputURL: outputURL,
                sourcePageCount: doc.pageCount,
                regions: regionsByPage,
                sensitiveTerms: terms,
                effectiveMode: .secureRasterization,
                filterDigests: outcome.filterDigests,
                perPageModes: outcome.perPageModes,
                perPageFallbackReasons: outcome.perPageFallbackReasons,
                appliedSearches: appliedSearches,
                manualRegionsWithoutText: manual.regionsWithoutText,
                sourceDocument: SendablePDFDocument(doc),
                record: record)
            try report.jsonData().write(
                to: URL(fileURLWithPath: "\(cellDir)/report-run-\(sweep).json"),
                options: .atomic)
            if sweep == 1 {
                try report.jsonData().write(
                    to: URL(fileURLWithPath: "\(cellDir)/report.json"),
                    options: .atomic)
                firstReport = report
            }
            overallPerSweep.append(statusCaseName(report.overallStatus))
            layerStatusPerSweep.append(report.layers.map { statusCaseName($0.status) })
            identityPerSweep.append(report.layers.map {
                // The OCR Check and the Detection Sweep read the rendered
                // pages through Vision; excluded from the determinism
                // identity by identity. A short single-layer report (the
                // page-count gate) participates whole.
                ($0.layer == .ocrCheck || $0.layer == .detectionSweep) && report.layers.count > 1
                    ? "OCR-EXCLUDED" : layerIdentity($0)
            })
        }
        if let firstReport {
            try writeJSON(Self.sweepRecord(firstReport, appliedSearches: appliedSearches),
                          to: "\(cellDir)/sweep.json")
            // Only a verify-only cell has no record, and the page-count
            // gate's report holds its one row alone: the report the gate
            // itself gives for this cell's page counts, and no other. Any
            // other report holds exactly one Box Fill row, evaluated: a
            // missing or skipped row says the run's record did not reach the
            // checks.
            let gate = VerificationOrchestrator.pageCountMismatchReport(
                sourcePageCount: doc.pageCount, outputPageCount: PDFDocument(url: outputURL)?.pageCount ?? 0,
                perPageModes: [], perPageFallbackReasons: [])
            let stoppedAtThePageCount = gate?.layers.map(\.name) == firstReport.layers.map(\.name)
            if !input.verifyOnly && !stoppedAtThePageCount {
                let boxFillRows = firstReport.layers.filter { $0.layer == .boxFill }
                #expect(boxFillRows.count == 1,
                        "\(cell): \(boxFillRows.count) Box Fill rows, not one")
                #expect(!boxFillRows.contains { $0.status == .skipped },
                        "\(cell): Box Fill was skipped, so the run's record did not reach it")
            }
        }
        try Self.recordText(record).write(
            toFile: "\(cellDir)/record.txt", atomically: true, encoding: .utf8)
        let deterministic = identityPerSweep.dropFirst().allSatisfy {
            $0 == identityPerSweep[0]
        }
        #expect(deterministic,
                "\(cell): non-OCR layers must report identically across sweeps")

        let outputData = (try? Data(contentsOf: outputURL)) ?? Data()
        let outputSHA = sha256Hex(outputData)
        let fileID = Self.fileIdentifierReadout(outputData)
        try writeJSON(
            RegionsJSON(
                schema_version: 1,
                generated_by: "VerificationCorpusRunnerTests.emitVerificationCorpus",
                doc_id: input.docId,
                mode: modeName,
                region_set: input.regionSet.name,
                region_source: input.regionSource,
                params: input.regionSet.params,
                doc_sha256: input.docSHA,
                page_count: doc.pageCount,
                text_layer_status: statusNames,
                has_hidden_ocg: hasHiddenOCG,
                regions: regionRows,
                floor_dropped: floorDropped,
                sensitive_terms: terms.map {
                    TermRow(text: $0.text,
                            requires_token_boundary: $0.requiresTokenBoundary)
                },
                expected_visible_terms: input.expectedVisible,
                notes: input.notes),
            to: "\(cellDir)/regions.json")
        try writeJSON(
            CellJSON(
                schema_version: 1,
                doc_id: input.docId,
                mode: modeName,
                region_set: input.regionSet.name,
                verify_only: input.verifyOnly,
                n_verification_sweeps: sweepCount,
                output_sha256: outputSHA,
                redaction_seconds: r6(redactionSeconds),
                per_page_modes: outcome.perPageModes.map(\.rawValue),
                per_page_fallback_reasons: outcome.perPageFallbackReasons.map {
                    $0.map { String(describing: $0) }
                },
                overall_per_sweep: overallPerSweep,
                layer_status_per_sweep: layerStatusPerSweep,
                non_ocr_layers_identical: deterministic,
                filter_digest_counts: outcome.filterDigests.map { d in
                    d.map { [$0.extractedCount, $0.excludedCount,
                             $0.survivingCount, $0.survivingNonWhitespaceCount] }
                },
                drawn_cell_rule_drops: outcome.filterDigests.map {
                    $0?.drawnCellRuleExcludedCount
                },
                spatial_lattice_axes: Self.readBackAxes(outputURL),
                file_id_hex: fileID.hex,
                file_id_matches_digest: fileID.matches,
                source_unlocked_with_password: input.password != nil,
                plain_twin_id: input.plainTwinId),
            to: "\(cellDir)/cell.json")
        return nil
    }

    /// The text-layer axis of each output page
    /// (`readBackAxis(outputPage:)`), as a short name.
    static func readBackAxes(_ outputURL: URL) -> [String?] {
        guard let doc = PDFDocument(url: outputURL) else { return [] }
        return (0..<doc.pageCount).map { i in
            guard let page = doc.page(at: i),
                  let axis = readBackAxis(outputPage: page) else { return nil }
            switch axis {
            case .horizontal: return "x"
            case .vertical(let downward): return downward ? "y-down" : "y-up"
            }
        }
    }

    // MARK: - Manifest (T1.4)

    struct ManifestRow: Decodable {
        let id: String
        let path: String
        let sha256: String
        let gt: String?
        let source: String
    }

    static func loadManifest() throws -> [ManifestRow] {
        let url = try #require(Bundle.module.url(
            forResource: "documents.manifest", withExtension: "json",
            subdirectory: "TestResources"),
            "documents.manifest.json must be bundled in TestResources")
        return try JSONDecoder().decode([ManifestRow].self, from: try Data(contentsOf: url))
    }

    static func resolve(_ row: ManifestRow, root: String?) -> URL? {
        if row.source == "bundled" {
            let base = (row.path as NSString).lastPathComponent
            let name = (base as NSString).deletingPathExtension
            let ext = (base as NSString).pathExtension
            return Bundle.module.url(
                forResource: name, withExtension: ext, subdirectory: "TestResources")
        }
        guard let root else { return nil }
        return URL(fileURLWithPath: root).appendingPathComponent(row.path)
    }

    /// GT paths are ALWAYS DOCS_ROOT-relative (the manifest's schema note),
    /// with the bundled packet GT reachable as a bundle fallback for
    /// root-less host runs.
    static func loadGT(_ row: ManifestRow, root: String?) -> GTFile? {
        guard let gtPath = row.gt else { return nil }
        if let root {
            let url = URL(fileURLWithPath: root).appendingPathComponent(gtPath)
            if let data = try? Data(contentsOf: url),
               let gt = try? JSONDecoder().decode(GTFile.self, from: data) {
                return gt
            }
        }
        let base = ((gtPath as NSString).lastPathComponent as NSString)
            .deletingPathExtension
        if let url = Bundle.module.url(
            forResource: base, withExtension: "json", subdirectory: "TestResources"),
           let data = try? Data(contentsOf: url),
           let gt = try? JSONDecoder().decode(GTFile.self, from: data) {
            return gt
        }
        return nil
    }

    // MARK: - The emit

    @Test("Emit the verification corpus over the T1.4 manifest + fixture set")
    func emitVerificationCorpus() async throws {
        guard let out = Self.verifyOut() else {
            TestGate.skip("[H2.2] RESECTA_VERIFY_OUT unset — the verification corpus runner was not requested")
            return
        }
        // Warm Vision once (Layer 2 runs it every cell).
        if let ss = try? TestFixtures.loanPacketScanSimPDF() {
            await DocumentHarnessTests.warmUpVision(scanSimData: ss)
        }
        let shortfall = try await Self.emit(
            manifest: Self.loadManifest(), root: Self.docsRoot(), only: Self.onlyDocs(),
            fullApply: Self.fullApply(), out: out)
        #expect(shortfall.isEmpty, "the run does not hold exactly the cells it owes: \(shortfall.joined(separator: "; "))")
    }

    /// Runs every cell the manifest owes and writes its evidence under `out`.
    /// Returns what the run lacks (`shortfall`): none for a whole run.
    static func emit(
        manifest: [ManifestRow], root: String?, only: Set<String>?, fullApply: Bool, out: String
    ) async throws -> [String] {
        let expected = Self.expectedCells(manifest: manifest, fullApply: fullApply, only: only)
        var cellsRun: [String] = []
        var cellsSkipped: [String: String] = [:]
        var shaMismatches: [String] = []

        func execute(_ input: CellInput) async throws {
            if let only, !only.contains(input.docId) { return }
            let name = Self.cellName(input.docId, input.regionSet.name)
            if let skip = try await Self.runCell(input, out: out) {
                cellsSkipped[name] = skip
            } else {
                cellsRun.append(name)
                print("[H2.2] done \(name)")
            }
        }

        // --- FULL-APPLY (the measurement mode): every manifest PDF seeded
        // from its own source scan, every hit applied, in Secure Rasterization; nothing
        // else runs ---
        if fullApply {
            for row in manifest where row.path.hasSuffix(".pdf") {
                if let only, !only.contains(row.id) { continue }
                guard let url = Self.resolve(row, root: root),
                      let data = try? Data(contentsOf: url) else {
                    cellsSkipped[row.id] = row.source == "external"
                        ? "RESECTA_DOCS_ROOT unset or file missing" : "bundle resource missing"
                    continue
                }
                let hex = Self.sha256Hex(data)
                if hex != row.sha256 {
                    shaMismatches.append(row.id)
                    #expect(hex == row.sha256, "\(row.id): loaded bytes drift from the manifest pin")
                }
                guard let doc = PDFDocument(data: data) else {
                    cellsSkipped[row.id] = "PDFDocument(data:) failed"
                    continue
                }
                let results = await Self.scanSource(doc)
                let seeds = Self.scanSeeds(from: results)
                guard !seeds.isEmpty else {
                    cellsSkipped[row.id] = Self.scanReadNothingReason
                    continue
                }
                let input = CellInput(
                    docId: row.id, data: data, docSHA: hex,
                    regionSet: Self.fixedSet("full-apply", seeds: seeds),
                    regionSource: "scan",
                    expectedVisible: [],
                    notes: "full apply: every source-scan hit at the balanced preset is redacted; the Detection Sweep's residual is the measurement",
                    verifyOnly: false, termsOverride: nil, appliedScan: results)
                try await execute(input)
            }
            try Self.writeJSON(
                RunnerSummary(
                    schema_version: 1,
                    generated_by: "VerificationCorpusRunnerTests.emitVerificationCorpus (full-apply)",
                    platform_note: "full-apply",
                    cells_run: cellsRun,
                    cells_skipped: cellsSkipped,
                    sha_mismatches: shaMismatches),
                to: "\(out)/runner-summary.json")
            print("[H2.2] full-apply done: \(cellsRun.count) cells -> \(out); skipped: \(cellsSkipped.count)")
            #expect(shaMismatches.isEmpty)
            return Self.shortfall(run: cellsRun, skipped: cellsSkipped, expected: expected)
        }

        // --- A. Manifest rows with drawable GT: two region sets, and two
        // more whose boxes Search places for a document in the repository ---
        for row in manifest where row.path.hasSuffix(".pdf") && row.gt != nil {
            if let only, !only.contains(row.id) { continue }
            guard let url = Self.resolve(row, root: root),
                  let data = try? Data(contentsOf: url) else {
                cellsSkipped[row.id] = row.source == "external"
                    ? "RESECTA_DOCS_ROOT unset or file missing" : "bundle resource missing"
                continue
            }
            let hex = Self.sha256Hex(data)
            if hex != row.sha256 {
                shaMismatches.append(row.id)
                #expect(hex == row.sha256,
                        "\(row.id): loaded bytes drift from the manifest pin")
            }
            guard let gt = Self.loadGT(row, root: root) else {
                cellsSkipped[row.id] = "ground truth unresolvable (DOCS_ROOT + bundle)"
                continue
            }
            let seeds = Self.regionSeeds(from: gt)
            guard !seeds.isEmpty else {
                cellsSkipped[row.id] = "no drawable must_fire GT boxes"
                continue
            }
            for set in Self.regionSets(for: seeds) {
                let input = CellInput(
                    docId: row.id, data: data, docSHA: hex,
                    regionSet: set, regionSource: "gt",
                    expectedVisible: [],
                    notes: "regions from GT must_fire boxes; ambient-value handling is the oracle's (carried_stmt values recur unburned)",
                    verifyOnly: false, termsOverride: nil)
                try await execute(input)
            }
            guard row.source == "bundled" else { continue }
            for arm in PlacedArm.allCases {
                let input = CellInput(
                    docId: row.id, data: data, docSHA: hex,
                    regionSet: Self.fixedSet(arm.rawValue, seeds: []),
                    regionSource: "typed-search",
                    expectedVisible: [],
                    notes: "boxes placed by typed Search for the first value of each category, with each page's read; Cover Other Words \(arm == .on ? "on" : "off")",
                    verifyOnly: false, termsOverride: nil,
                    placedValues: Self.placedValues(from: seeds), switchOn: arm == .on)
                try await execute(input)
            }
        }

        // --- B. The statement (no drawable GT): deterministic grid ---
        if let stmtData = try? TestFixtures.sampleStatementPDF(),
           let stmtDoc = PDFDocument(data: stmtData) {
            let input = CellInput(
                docId: "sample-bank-statement", data: stmtData,
                docSHA: Self.sha256Hex(stmtData),
                regionSet: Self.fixedSet(
                    "seeded-grid",
                    seeds: Self.statementGridSeeds(pageCount: stmtDoc.pageCount)),
                regionSource: "seeded-grid",
                expectedVisible: [],
                notes: "no drawable GT (carried_stmt is count-declared); fixed grid probes fill/placement/structure only — no term claims",
                verifyOnly: false, termsOverride: [])
            try await execute(input)
        } else {
            cellsSkipped["sample-bank-statement"] = "bundle resource missing"
        }

        // --- C. The fill-hallucination artifact: verify-only ---
        if let fhData = try? TestFixtures.fillHallucinationRedactedPDF(),
           let fhRegions = try? TestFixtures.fillHallucinationRegionsJSON() {
            struct FHRegions: Decodable {
                struct Box: Decodable {
                    let x: Double; let y: Double
                    let width: Double; let height: Double
                }
                let pages: [[Box]]
            }
            let parsed = try JSONDecoder().decode(FHRegions.self, from: fhRegions)
            let seeds = parsed.pages.enumerated().flatMap { (p, boxes) in
                boxes.enumerated().map { (i, b) in
                    Self.seed("bar_p\(p)_\(i)", page: p,
                              x: b.x, y: b.y, w: b.width, h: b.height)
                }
            }
            let input = CellInput(
                docId: "secureraster-fill-hallucination", data: fhData,
                docSHA: Self.sha256Hex(fhData),
                regionSet: Self.fixedSet("painted-bars", seeds: seeds),
                regionSource: "sidecar",
                expectedVisible: [],
                notes: "verify-only: the fixture IS a Secure Rasterization output (the S1 Layer-2 fill-hallucination reproducer); regions from its sidecar; no term claims",
                verifyOnly: true, termsOverride: [])
            try await execute(input)
        } else {
            cellsSkipped["secureraster-fill-hallucination"] = "bundle resource missing"
        }

        // --- D. The RawPDFBuilder adversarial factory set ---
        let factories = Self.factoryInputs()
        for input in factories { try await execute(input) }

        #if targetEnvironment(simulator)
        let platform = "simulator \(ProcessInfo.processInfo.operatingSystemVersionString)"
        #else
        let platform = "host \(ProcessInfo.processInfo.operatingSystemVersionString)"
        #endif
        try Self.writeJSON(
            RunnerSummary(
                schema_version: 1,
                generated_by: "VerificationCorpusRunnerTests.emitVerificationCorpus",
                platform_note: platform,
                cells_run: cellsRun,
                cells_skipped: cellsSkipped,
                sha_mismatches: shaMismatches),
            to: "\(out)/runner-summary.json")
        print("[H2.2] done: \(cellsRun.count) cells -> \(out); skipped: \(cellsSkipped.count)")
        #expect(shaMismatches.isEmpty)
        var lines = Self.shortfall(run: cellsRun, skipped: cellsSkipped, expected: expected)
        if factories.count != Self.factoryCellCount {
            lines.append("\(factories.count) factory and encrypted inputs, not \(Self.factoryCellCount)")
        }
        return lines
    }
}

// MARK: - Text-layer axis

extension VerificationCorpusRunnerTests {

    /// Which page axis a text layer's lines run along, read from the
    /// geometry of the page's own read-back.
    ///
    /// The reconstructor draws a page written from a rotated source along
    /// its source lines, so on a `/Rotate 90`/`270` page every drawn line is
    /// a vertical run in the output and consecutive glyphs advance in Y;
    /// on an unrotated or `/Rotate 180` page they advance in X. The
    /// spatial check bands and walks along this axis: banding a vertical
    /// run on Y put every glyph in a band of its own and the origin-delta
    /// lattice checked no pair of it.
    enum TextAxis: Equatable {
        /// Lines run along X — an unrotated page, or one stored with
        /// `/Rotate 180` (mirrored, still horizontal).
        case horizontal
        /// Lines run along Y — a page stored with `/Rotate 90` or `270`.
        /// `downward` says the reading order descends the page (90) rather
        /// than ascends it (270).
        case vertical(downward: Bool)

        var isVertical: Bool {
            if case .vertical = self { return true }
            return false
        }
    }

    /// The axis of a page's text layer from its non-whitespace read-back
    /// boxes in read-back (string) order: vertical when more than half of
    /// the consecutive pairs move further in Y than in X. Within a
    /// horizontal line consecutive glyphs share a baseline (|Δy| ≈ 0), and
    /// a line break moves a whole line width back in X, so an unrotated
    /// page reads horizontal by a wide margin; within a vertical run the
    /// glyphs share an X column and advance in Y by the cell. Fewer than
    /// two boxes read horizontal (nothing to check either way).
    static func readBackAxis(_ boundsInReadBackOrder: [CGRect]) -> TextAxis {
        let n = boundsInReadBackOrder.count
        guard n >= 2 else { return .horizontal }
        var vertical = 0
        var downward = 0
        for k in 1..<n {
            let prev = boundsInReadBackOrder[k - 1], curr = boundsInReadBackOrder[k]
            let dx = curr.minX - prev.minX, dy = curr.minY - prev.minY
            if abs(dy) > abs(dx) {
                vertical += 1
                if dy < 0 { downward += 1 }
            }
        }
        guard vertical * 2 > n - 1 else { return .horizontal }
        return .vertical(downward: downward * 2 >= vertical)
    }

    /// `readBackAxis` over an output page's non-whitespace units with
    /// measurable bounds, in string order; nil when the page has no text
    /// layer or fewer than two such units. The corpus runner records it per
    /// page beside the verdict.
    static func readBackAxis(outputPage: PDFPage) -> TextAxis? {
        guard let pageText = outputPage.string else { return nil }
        let nsText = pageText as NSString
        let count = outputPage.numberOfCharacters
        var boxes: [CGRect] = []
        var offset = 0
        while offset < count {
            let range = nsText.rangeOfComposedCharacterSequence(at: offset)
            offset += max(range.length, 1)
            guard !SandwichMetrics.isLineageWhitespace(nsText.substring(with: range)),
                  let sel = outputPage.selection(for: range) else { continue }
            let bounds = sel.bounds(for: outputPage)
            guard bounds.width > 0, bounds.height > 0 else { continue }
            boxes.append(bounds)
        }
        guard boxes.count >= 2 else { return nil }
        return readBackAxis(boxes)
    }
}
