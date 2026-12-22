import Foundation
import CoreGraphics
import PDFKit
import Testing
import CryptoKit
@testable import RedactionCore
@testable import RedactionEngine

// H2.2 support (2/2): evidence-record types, JSON/hash helpers, and
// the fixed region-set recipes (statement grid + the RawPDFBuilder
// adversarial factory set the plan names).

extension VerificationCorpusRunnerTests {

    // MARK: - Output records

    struct RegionRow: Encodable {
        let page: Int
        let rect: [Double]
        let polygon: Bool
        let gt_id: String?
        let value: String?
        let category: String?
    }

    struct TermRow: Encodable {
        let text: String
        let requires_token_boundary: Bool
    }

    struct RegionsJSON: Encodable {
        let schema_version: Int
        let generated_by: String
        let doc_id: String
        let mode: String
        let region_set: String
        let region_source: String
        let params: [String: Int]?
        let doc_sha256: String
        let page_count: Int
        let text_layer_status: [String]
        let has_hidden_ocg: Bool
        let regions: [RegionRow]
        let floor_dropped: [String]
        let sensitive_terms: [TermRow]
        let expected_visible_terms: [String]
        let notes: String
    }

    struct CellJSON: Encodable {
        let schema_version: Int
        let doc_id: String
        let mode: String
        let region_set: String
        let verify_only: Bool
        let n_verification_sweeps: Int
        let output_sha256: String
        let redaction_seconds: Double
        let per_page_modes: [String]
        let per_page_fallback_reasons: [String?]
        let overall_per_sweep: [String]
        let layer_status_per_sweep: [[String]]
        let non_ocr_layers_identical: Bool
        /// Per page (nil for a Secure page): extracted · excluded · surviving ·
        /// surviving_non_ws from the redaction's filter digest.
        let filter_digest_counts: [[Int]?]
        /// Per page (nil for a Secure page): survivors the writer-side
        /// drawn-cell rule dropped after the filter.
        let drawn_cell_rule_drops: [Int?]
        /// Per output page: the axis the spatial check read the text layer
        /// along — "x", "y-down" (`/Rotate 90`), "y-up" (`/Rotate 270`);
        /// nil for a page with no text layer or fewer than two measurable
        /// units. Pins "x on every unrotated page".
        let spatial_lattice_axes: [String?]
        /// The output's trailer `/ID` payload (32 lowercase hex characters)
        /// and whether both halves equal the identifier recomputed from the
        /// file's bytes (`PDFFileIdentifier`); nil without a pair in the
        /// writer's shape.
        let file_id_hex: String?
        let file_id_matches_digest: Bool?
        /// The source was a locked document opened with the cell's password.
        let source_unlocked_with_password: Bool
        /// The plain cell this locked twin must match byte for byte (its
        /// `output_sha256`); absent on every other cell.
        let plain_twin_id: String?
    }

    /// The Detection Sweep row of a cell's report and the requests behind
    /// it, for the sweep-residual measurement (`sweep.json`).
    struct SweepJSON: Encodable {
        struct Line: Encodable {
            let label: String
            let origin: String
            let found: Int
            let applied: Int
            let remaining: Int
            let unchecked: Bool
            let per_category: [String: Int]
        }
        let status: String
        let message: String
        let short: String
        let detail: String
        let pages: [Int]?
        let could_not_verify: Bool
        let lines: [Line]
        /// Row durations: the two post rows sum to the shared output pass.
        let ocr_check_seconds: Double?
        let search_recheck_seconds: Double
        let detection_sweep_seconds: Double
        let report_seconds: Double
    }

    static func sweepRecord(
        _ report: VerificationReport, appliedSearches: [SearchRecheckRequest]
    ) -> SweepJSON {
        let sweep = report.layers.first { $0.layer == .detectionSweep }
        let recheck = report.layers.first { $0.layer == .searchRecheck }
        let ocr = report.layers.first { $0.layer == .ocrCheck }
        let message: String
        switch sweep?.status {
        case .warn(let m)?, .info(let m)?, .attention(let m)?, .fail(let m)?: message = m
        default: message = ""
        }
        let scanRequests = appliedSearches.filter { $0.record.query.isScan }
        let lines = (sweep?.queryLines ?? []).enumerated().map { index, line in
            SweepJSON.Line(
                label: line.label,
                origin: index < scanRequests.count && scanRequests[index].origin == .sweep ? "sweep" : "applied",
                found: line.foundCount, applied: line.appliedCount,
                remaining: line.remainingCount, unchecked: line.unchecked,
                per_category: Dictionary(uniqueKeysWithValues: (line.perTerm ?? []).map { ($0.term, $0.remaining) }))
        }
        return SweepJSON(
            status: sweep.map { statusCaseName($0.status) } ?? "absent",
            message: message,
            short: sweep?.shortDescription ?? "",
            detail: sweep?.detailDescription ?? "",
            pages: sweep?.pageReferences,
            could_not_verify: sweep?.couldNotVerify ?? false,
            lines: lines,
            ocr_check_seconds: ocr.map { r6($0.durationSeconds) },
            search_recheck_seconds: r6(recheck?.durationSeconds ?? 0),
            detection_sweep_seconds: r6(sweep?.durationSeconds ?? 0),
            report_seconds: r6(report.durationSeconds))
    }

    // MARK: - The cells a run owes

    /// The mode every cell runs in, as the evidence files spell it: the
    /// folder's name and the `mode` value the outside oracle keys a cell by.
    static let modeName = "secureRasterization"

    static func cellName(_ docId: String, _ regionSet: String) -> String {
        "\(docId)/\(modeName)/\(regionSet)"
    }

    /// The RawPDFBuilder set and the committed encrypted set
    /// (`factoryInputs`), by number: an encrypted file that is missing yields
    /// no input, so the list alone cannot say what a run owes.
    static let factoryCellCount = 16

    /// Documents whose source scan reads nothing at the balanced preset, so
    /// the full-apply run has no box to draw in them.
    static let scanReadsNothing: Set<String> = ["perf-filler-120pp"]
    static let scanReadNothingReason = "the source scan read nothing at the balanced preset"

    /// Every cell a run over `manifest` owes, worked out before the first
    /// one runs. `only` is the doc-id filter.
    static func expectedCells(
        manifest: [ManifestRow], fullApply: Bool, only: Set<String>?
    ) -> [String] {
        let documents = manifest.filter { $0.path.hasSuffix(".pdf") }
        var cells: [(String, String)] = []
        if fullApply {
            cells = documents.filter { !scanReadsNothing.contains($0.id) }.map { ($0.id, "full-apply") }
        } else {
            for row in documents where row.gt != nil {
                cells += [(row.id, "all-must-fire"), (row.id, "seeded-subset")]
                if row.source == "bundled" { cells += PlacedArm.allCases.map { (row.id, $0.rawValue) } }
            }
            cells += [("sample-bank-statement", "seeded-grid"), ("secureraster-fill-hallucination", "painted-bars")]
            cells += factoryInputs().map { ($0.docId, $0.regionSet.name) }
        }
        return cells.filter { only?.contains($0.0) ?? true }.map { cellName($0.0, $0.1) }
    }

    /// What a run lacks, a line each; none when it holds exactly the cells
    /// it owes and skipped none. A run that owes no cell lacks everything: an
    /// empty run never passes.
    static func shortfall(run: [String], skipped: [String: String], expected: [String]) -> [String] {
        var lines: [String] = []
        if expected.isEmpty { lines.append("no cell is owed: the document filter names none") }
        let ran = Set(run), owed = Set(expected)
        lines += owed.subtracting(ran).sorted().map { "did not run: \($0)" }
        lines += ran.subtracting(owed).sorted().map { "ran and was not owed: \($0)" }
        if ran.count != run.count { lines.append("\(run.count - ran.count) cell(s) ran twice") }
        lines += skipped.sorted { $0.key < $1.key }
            .filter { !(scanReadsNothing.contains($0.key) && $0.value == scanReadNothingReason) }
            .map { "skipped: \($0.key): \($0.value)" }
        return lines
    }

    // MARK: - Boxes placed by Search

    /// The two cells of a document whose boxes Search places: Cover Other
    /// Words off, and on.
    enum PlacedArm: String, CaseIterable, Sendable {
        case off = "placed"
        case on = "placed-cover-other-words"
    }

    /// The values a placed cell types into Search: the first value of each
    /// category in the ground truth's order, at most six.
    static func placedValues(from seeds: [RegionSeed]) -> [String] {
        var values: [String] = []
        var categories: Set<String> = []
        for seed in seeds.sorted(by: { ($0.gtId, $0.page) < ($1.gtId, $1.page) })
        where values.count < 6 && !seed.value.isEmpty && !values.contains(seed.value) {
            if categories.insert(seed.category).inserted { values.append(seed.value) }
        }
        return values
    }

    /// The boxes the app would hold after typing each value into Search and
    /// applying every result: made by the app's one maker
    /// (`RedactionRegion(placing:)`), admitted and cut to the page as the run
    /// does, with one applied search for each value that found something.
    struct PlacedBoxes {
        struct Box {
            let seed: RegionSeed
            let region: RedactionRegion
        }
        var boxes: [Box] = []
        var dropped: [String] = []
        var searches: [SearchRecheckRequest] = []
    }

    static func placedBoxes(typing values: [String], in doc: PDFDocument) async -> PlacedBoxes {
        var placed = PlacedBoxes()
        var options = SearchOptions()
        options.includeOCR = true
        for (index, value) in values.enumerated() {
            var found = 0
            var pages: Set<Int> = [], applied = 0
            let stream = DocumentSearcher().search(
                SendablePDFDocument(doc), mode: .text(value, options: options), progress: { _, _ in })
            for await result in stream {
                let id = "search_\(index)_\(found)"
                found += 1
                guard RedactionRegion.isAdmitted(normalizedRect: result.normalizedRect) else {
                    placed.dropped.append(id)
                    continue
                }
                var region = RedactionRegion(placing: result)
                region.normalizedRect = region.normalizedRect.clampedToNormalized()
                placed.boxes.append(PlacedBoxes.Box(
                    seed: RegionSeed(gtId: id, value: result.matchedText, category: "typed-search",
                                     page: result.pageIndex, rect: region.normalizedRect),
                    region: region))
                pages.insert(result.pageIndex)
                applied += 1
            }
            guard found > 0 else { continue }
            placed.searches.append(SearchRecheckRequest(
                record: AppliedSearchRecord(
                    query: AppliedSearchQuery(kind: .text(value), options: options),
                    foundCount: found, listedPages: pages),
                appliedCount: applied, appliedPages: pages))
        }
        return placed
    }

    struct RunnerSummary: Encodable {
        let schema_version: Int
        let generated_by: String
        let platform_note: String
        let cells_run: [String]
        let cells_skipped: [String: String]
        let sha_mismatches: [String]
    }

    static func r6(_ v: Double) -> Double { (v * 1e6).rounded() / 1e6 }

    static func writeJSON<T: Encodable>(_ value: T, to path: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(value)
        let url = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The output's `/ID` payload and its attestation (see `CellJSON`).
    static func fileIdentifierReadout(_ data: Data) -> (hex: String?, matches: Bool?) {
        let tailStart = max(data.startIndex, data.endIndex - PDFFileIdentifier.tailWindowLength)
        guard let location = PDFFileIdentifier.locate(in: data[tailStart...]) else { return (nil, nil) }
        let expected = PDFFileIdentifier.hexPayload(
            for: PDFFileIdentifier.identifier(from: PDFFileIdentifier.digest(of: data, zeroing: location)))
        let first = Data(String(decoding: data[location.first], as: UTF8.self).lowercased().utf8)
        let second = Data(String(decoding: data[location.second], as: UTF8.self).lowercased().utf8)
        return (String(decoding: first, as: UTF8.self), first == expected && second == expected)
    }

    /// A run's record as lines of text, so two runs compare box by box: each
    /// page's plan (a box's inner and painted rectangles in sixty-fourths of a
    /// point) beside the pixels the producer says it painted, then the
    /// producer's counts.
    static func recordText(_ record: RunRecord?) -> String {
        guard let record else { return "no record (verify-only)\n" }
        func text(_ r: PageRect64) -> String { "\(r.minX),\(r.minY),\(r.maxX),\(r.maxY)" }
        var lines: [String] = []
        for page in record.confirmed.pages {
            let plan = page.plan.map { "\($0.boxes.count) boxes" } ?? "none"
            lines.append("page \(page.pageIndex) regions=\(page.regions.count) plan=\(plan) refused=\(page.refusedRegions.count)")
            for (index, box) in (page.plan?.boxes ?? []).enumerated() {
                let position = RunRecord.BoxPosition(pageIndex: page.pageIndex, box: index)
                let painted = record.produced.paintedRectangles[position].map {
                    "\($0.firstColumn),\($0.firstRowFromBottom),\($0.columns)x\($0.rows)"
                } ?? "none"
                lines.append("  box \(index) regions=\(box.regionIDs.count) inner=\(text(box.inner)) paint=\(text(box.paint)) painted=\(painted)")
            }
        }
        let outside = record.produced.regionsPaintedOutsideThePlan.values.reduce(0) { $0 + $1.count }
        lines.append("produced pageImageDigests=\(record.produced.pageImageDigests.count) "
                     + "paintedRectangles=\(record.produced.paintedRectangles.count) outsidePlan=\(outside) "
                     + "inkVerdicts=\(record.produced.inkVerdicts.count)")
        return lines.joined(separator: "\n") + "\n"
    }

    /// Duration-free identity tuple for the cross-sweep determinism check.
    /// Eight elements: name · status case · message · short · detail ·
    /// pages · review terms · the could-not-verify flag.
    static func layerIdentity(_ layer: LayerResult) -> String {
        let statusCase: String
        let message: String
        switch layer.status {
        case .pass: statusCase = "pass"; message = ""
        case .warn(let m): statusCase = "warn"; message = m
        case .info(let m): statusCase = "info"; message = m
        case .attention(let m): statusCase = "attention"; message = m
        case .fail(let m): statusCase = "fail"; message = m
        case .skipped: statusCase = "skipped"; message = ""
        case .notApplicable(let m): statusCase = "not_applicable"; message = m
        }
        let pages = layer.pageReferences.map { $0.map(String.init).joined(separator: ",") } ?? "-"
        let terms = layer.reviewTermTexts?.joined(separator: "|") ?? "-"
        let flag = layer.couldNotVerify ? "could_not_verify" : "-"
        return [layer.name, statusCase, message, layer.shortDescription,
                layer.detailDescription, pages, terms, flag].joined(separator: "\u{1F}")
    }

    static func statusCaseName(_ status: VerificationStatus) -> String {
        switch status {
        case .pass: "pass"
        case .warn: "warn"
        case .info: "info"
        case .attention: "attention"
        case .fail: "fail"
        case .skipped: "skipped"
        case .notApplicable: "not_applicable"
        }
    }

    // MARK: - Fixed region-set helpers (non-GT documents)

    static func fixedSet(
        _ name: String, seeds: [RegionSeed]
    ) -> RegionSetSpec {
        RegionSetSpec(name: name, seeds: seeds, polygon: false, params: nil)
    }

    static func seed(
        _ gtId: String, value: String = "", category: String = "",
        page: Int, x: Double, y: Double, w: Double, h: Double
    ) -> RegionSeed {
        RegionSeed(gtId: gtId, value: value, category: category, page: page,
                   rect: CGRect(x: x, y: y, width: w, height: h))
    }

    /// The statement carries no drawable GT (carried_stmt geometry is
    /// count-declared) — a deterministic per-page grid probes fill +
    /// placement + structure fidelity without term claims.
    static func statementGridSeeds(pageCount: Int) -> [RegionSeed] {
        (0..<pageCount).flatMap { p in
            [seed("grid_p\(p)_a", page: p, x: 0.10, y: 0.15, w: 0.35, h: 0.08),
             seed("grid_p\(p)_b", page: p, x: 0.55, y: 0.60, w: 0.30, h: 0.08)]
        }
    }

    /// The RawPDFBuilder adversarial set the plan names (§2 input assets):
    /// JavaScript, metadata, embedded file, annotations, rotation, OCG hidden
    /// layer, two-image page, GPS JPEG, incremental update, Bland kerning
    /// injection, fake redaction. Regions/terms per factory geometry.
    static func factoryInputs() -> [CellInput] {
        let fullPage = [seed("full-page", page: 0, x: 0, y: 0, w: 1, h: 1)]
        let centered = [seed("center-box", page: 0,
                             x: 0.25, y: 0.40, w: 0.50, h: 0.20)]
        func input(
            _ id: String, _ data: Data, seeds: [RegionSeed],
            terms: [(String, Bool)], expectedVisible: [String] = [],
            notes: String
        ) -> CellInput {
            CellInput(
                docId: id, data: data, docSHA: sha256Hex(data),
                regionSet: fixedSet("factory", seeds: seeds),
                regionSource: "factory",
                expectedVisible: expectedVisible,
                notes: notes,
                verifyOnly: false,
                termsOverride: terms.map {
                    SensitiveTerm(text: $0.0, requiresTokenBoundary: $0.1)
                })
        }
        return [
            input("factory-javascript", TestFixtures.withJavaScript(),
                  seeds: centered, terms: [],
                  notes: "catalog /JavaScript action; empty page"),
            input("factory-metadata",
                  TestFixtures.withMetadata(
                    ["Author": "Delia Hartwell", "Subject": "Loan File 4471"]),
                  seeds: centered,
                  terms: [("Delia Hartwell", false), ("Loan File 4471", false)],
                  notes: "/Info Author+Subject carry the terms; empty page"),
            input("factory-embedded-file",
                  TestFixtures.withEmbeddedFile(filename: "secret.txt"),
                  seeds: centered,
                  terms: [("hello world", false), ("secret.txt", false)],
                  notes: "/Names/EmbeddedFiles filespec + stream content"),
            input("factory-annotations",
                  TestFixtures.withAnnotations(
                    subtypes: [.square, .highlight, .link]),
                  seeds: centered, terms: [],
                  notes: "PDFKit annotations with appearance streams"),
            input("factory-rotated-text-90",
                  TestFixtures.rotatedTextPDF(rotation: 90),
                  seeds: fullPage,
                  terms: [("ANCHOR", false), ("MARKER", false)],
                  notes: "/Rotate 90 + asymmetric extractable text; full-page region sidesteps displayed-space mapping"),
            input("factory-ocg-hidden",
                  TestFixtures.ocgHiddenLayerPDF(),
                  seeds: fullPage,
                  terms: [("HIDDEN SECRET", false)],
                  notes: "OCG-off hidden layer text; full-page region"),
            input("factory-two-image",
                  TestFixtures.twoImageJPEGPagePDF(),
                  seeds: [seed("image-alpha", page: 0,
                               x: 50.0 / 612, y: 520.0 / 792,
                               w: 300.0 / 612, h: 150.0 / 792)],
                  terms: [("ALPHA", false)],
                  expectedVisible: ["BRAVO"],
                  notes: "two DCTDecode XObjects; only the upper (ALPHA) image is redacted — BRAVO must survive"),
            input("factory-gps-jpeg",
                  TestFixtures.gpsJPEGPagePDF(),
                  seeds: [seed("image-gps", page: 0,
                               x: 106.0 / 612, y: 246.0 / 792,
                               w: 400.0 / 612, h: 400.0 / 792)],
                  terms: [],
                  notes: "GPS EXIF JPEG page; oracle checks EXIF survival"),
            input("factory-incremental-update",
                  TestFixtures.incrementalUpdate(),
                  seeds: fullPage,
                  terms: [("ORIGINAL SECRET", false), ("REDACTED", false)],
                  notes: "appended second chunk after %%EOF (prior-revision surface)"),
            input("factory-kerning-injection",
                  TestFixtures.withBlandKerningInjection(),
                  seeds: [seed("kerned-run", page: 0,
                               x: 95.0 / 612, y: 693.0 / 792,
                               w: 110.0 / 612, h: 26.0 / 792)],
                  terms: [("ABCDEFGH", false)],
                  notes: "TJ kerning displacement (Bland-Iyer-Levchenko sim)"),
            input("factory-fake-redaction",
                  TestFixtures.fakeRedaction(),
                  seeds: [seed("covered-text", page: 0,
                               x: 70.0 / 612, y: 690.0 / 792,
                               w: 300.0 / 612, h: 40.0 / 792)],
                  terms: [("CLASSIFIED SECRET", false)],
                  notes: "black square annotation over live text; the real region burn must remove the text the annotation only covered"),
        ] + encryptedInputs()
    }

    /// The committed encrypted set (`Fixtures/TestResources/Encrypted/`,
    /// generated once by qpdf; the README there carries the recipe and the
    /// hashes): two plain seeds and three locked twins opened with the
    /// throwaway user password. A twin's output must equal its seed's byte
    /// for byte — the compare's `twin_identity`. Read by repository path so
    /// an instrument proof laid over a parent without the directory yields
    /// no cell; a missing file yields no cell either.
    static func encryptedInputs() -> [CellInput] {
        let dir = URL(fileURLWithPath: "\(#filePath)")
            .deletingLastPathComponent()   // CorpusTests
            .deletingLastPathComponent()   // RedactionEngineTests
            .appendingPathComponent("Fixtures/TestResources/Encrypted", isDirectory: true)
        guard FileManager.default.fileExists(atPath: dir.path) else { return [] }
        let fullPage = [seed("full-page", page: 0, x: 0, y: 0, w: 1, h: 1)]
        func input(
            _ id: String, file: String, terms: [String], password: String?, twinOf: String?,
            notes: String
        ) -> CellInput? {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(file)), !data.isEmpty else {
                return nil
            }
            var cell = CellInput(
                docId: id, data: data, docSHA: sha256Hex(data),
                regionSet: fixedSet("factory", seeds: fullPage),
                regionSource: "factory",
                expectedVisible: [],
                notes: notes,
                verifyOnly: false,
                termsOverride: terms.map { SensitiveTerm(text: $0, requiresTokenBoundary: false) })
            cell.password = password
            cell.plainTwinId = twinOf
            return cell
        }
        let textTerms = ["ENCRYPTED SEED 7731"]
        let ocgTerms = ["HIDDENLAYER 4410", "VISIBLE WORD 2210"]
        return [
            input("encrypted-seed-text", file: "seed-text.pdf", terms: textTerms,
                  password: nil, twinOf: nil,
                  notes: "plain seed of the locked twins; one text line; full-page region"),
            input("encrypted-seed-hidden-ocg", file: "seed-hidden-ocg.pdf", terms: ocgTerms,
                  password: nil, twinOf: nil,
                  notes: "plain seed with an OCG-off hidden text layer; full-page region"),
            input("encrypted-r4-aes-128", file: "r4-aes-128.pdf", terms: textTerms,
                  password: "user", twinOf: "encrypted-seed-text",
                  notes: "the text seed, AES-128 (R4) with a user password; opened with it; output must equal the seed's"),
            input("encrypted-r6-aes-256", file: "r6-aes-256.pdf", terms: textTerms,
                  password: "user", twinOf: "encrypted-seed-text",
                  notes: "the text seed, AES-256 (R6) with a user password; opened with it; output must equal the seed's"),
            input("encrypted-locked-hidden-ocg-r6", file: "locked-hidden-ocg-r6.pdf", terms: ocgTerms,
                  password: "user", twinOf: "encrypted-seed-hidden-ocg",
                  notes: "the hidden-layer seed, AES-256 (R6) with object streams and a user password; the hidden layer must be read on the unlocked reader; output must equal the seed's"),
        ].compactMap { $0 }
    }

    /// The Layer-10 normalization-parity cell (C12-108; searchable only): the
    /// term's plain spelling is burned; a compatibility-form spelling (the
    /// ordinal indicator ª for the `a`, NFKC image `a`) survives outside the
    /// region into the rebuilt text layer. Layer 3 scans the decoded page
    /// text in its normalized form as well as as-extracted; Layer 10 must
    /// read the same residue from the operator text. Terms = the plain
    /// term; `expectedVisible` = the anchor line.
    static func compatResidueInputs() -> [CellInput] {
        let data = TestFixtures.compatFormResiduePDF()
        let burn = TestFixtures.compatPlantBurnTd
        return [
            CellInput(
                docId: "factory-compat-residue", data: data, docSHA: sha256Hex(data),
                regionSet: fixedSet("factory", seeds: [
                    seed("compat-plain-line", page: 0,
                         x: (burn.x - 6) / 612, y: (burn.y - 10) / 792,
                         w: 220.0 / 612, h: 40.0 / 792),
                ]),
                regionSource: "factory",
                expectedVisible: ["COMPAT VISIBLE ANCHOR LINE"],
                notes: "the term's plain spelling is burned; its compatibility-form spelling (ordinal indicator for the a) survives outside the region — Layer 3's normalized scan and Layer 10's operator scan must agree",
                verifyOnly: false,
                termsOverride: [SensitiveTerm(text: "plant-engcompat-01", requiresTokenBoundary: false)]),
        ]
    }
}
