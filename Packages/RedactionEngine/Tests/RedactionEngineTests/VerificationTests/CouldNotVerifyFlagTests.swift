import Testing
import Foundation
import PDFKit
import CoreGraphics
@testable import RedactionEngine

// `LayerResult.couldNotVerify` — the engine-side classification of a WARN
// that says the check did not fully run (pages it could not read or open,
// OCR it could not run or map, terms it could not search, positions it
// could not measure, per-page data it lacked), as opposed to a WARN that
// reports what the check saw (a graze, a count excess, a structural or
// metadata note, an attestation mismatch). Never true on a non-WARN status.
//
// Table: for every reachable could-not-verify site a fixture that trips it
// asserts `true`; for every routine WARN `false`; every non-WARN `false`.
// The sites no fixture reaches (an unloadable document, an unopenable page
// dictionary, a content stream the scanner cannot traverse) are pinned by
// the source census at the end, so a new WARN site cannot land unclassified.

@Suite("could-not-verify flag on LayerResult")
struct CouldNotVerifyFlagTests {

    // MARK: - Helpers

    private enum TestError: Error { case failed }

    /// A document whose second page cannot be opened (`page(at: 1)` is nil)
    /// while `pageCount` still reports it — the per-page loops' unreadable arm.
    private final class UnopenableSecondPageDocument: PDFDocument {
        override func page(at index: Int) -> PDFPage? {
            index == 1 ? nil : super.page(at: index)
        }
    }

    private func unopenableSecondPageDoc() throws -> (PDFDocument, URL) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("cnv_unopenable_\(UUID().uuidString).pdf")
        try TestFixtures.twoBlankPages().write(to: url)
        guard let doc = UnopenableSecondPageDocument(url: url) else { throw TestError.failed }
        return (doc, url)
    }

    private func run(
        _ index: Int, _ doc: PDFDocument, mode: PipelineMode,
        modes: [PipelineMode]? = nil, digests: [PageFilterDigest?]? = nil,
        terms: [String] = [], regions: [Int: [RedactionRegion]] = [:],
        searches: [SearchRecheckRequest] = []
    ) async -> LayerResult {
        let n = doc.pageCount
        let engine = VerificationEngine()
        return await engine.runLayer(
            engine.layers(for: mode)[index], outputDocument: SendablePDFDocument(doc),
            sourcePageCount: n, regions: regions,
            sensitiveTerms: terms.map { SensitiveTerm(text: $0) },
            pipelineMode: mode,
            filterDigests: digests ?? Array(repeating: nil, count: n),
            perPageModes: modes ?? Array(repeating: mode, count: n),
            appliedSearches: searches,
            // The output as its own source (no regions here): the re-check's
            // coverage half is idle, and the flag reads the output half.
            sourceDocument: SendablePDFDocument(doc))
    }

    /// The flag reads `expected`, and a `true` never rides a non-WARN status.
    private func expectFlag(_ r: LayerResult, _ expected: Bool, _ label: String,
                            sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(r.couldNotVerify == expected,
                "\(label): couldNotVerify must be \(expected); status \(r.status)",
                sourceLocation: sourceLocation)
        #expect(!r.couldNotVerify || r.status.isWarn,
                "\(label): the flag is WARN-only; status \(r.status)",
                sourceLocation: sourceLocation)
    }

    private func message(_ r: LayerResult) -> String {
        switch r.status {
        case .warn(let m), .info(let m), .attention(let m), .fail(let m), .notApplicable(let m): m
        case .pass, .skipped: ""
        }
    }

    // MARK: - Layer 1 (Text Extraction)

    @Test("Layer 1: /AcroForm absence unverifiable on a URL-less document → true")
    func layer1AcroFormUnverifiable() async throws {
        let doc = try #require(PDFDocument(data: TestFixtures.blankPage()))
        let r = await run(0, doc, mode: .secureRasterization)
        #expect(message(r).contains("Could not verify /AcroForm"), "got \(r.status)")
        expectFlag(r, true, "L1 AcroForm")
    }

    @Test("Layer 1: an unreadable page → true")
    func layer1UnreadablePage() async throws {
        let (doc, url) = try unopenableSecondPageDoc()
        defer { try? FileManager.default.removeItem(at: url) }
        let r = await run(0, doc, mode: .secureRasterization)
        #expect(message(r).contains("could not be read"), "got \(r.status)")
        expectFlag(r, true, "L1 unreadable")
    }

    @Test("Layer 1: a clean image-only page → PASS, false")
    func layer1Pass() async throws {
        let (doc, url) = try TestFixtures.writeTempPDF(TestFixtures.blankPage(), prefix: "cnv_l1_")
        defer { try? FileManager.default.removeItem(at: url) }
        let r = await run(0, doc, mode: .secureRasterization)
        #expect(r.status == .pass, "got \(r.status)")
        expectFlag(r, false, "L1 pass")
    }

    // MARK: - Layer 2 (OCR Check)

    // The OCR-not-run path through the DEBUG seam is asserted where the
    // seam's single user lives (`VerificationEngineTests`, the three
    // `onLayer2OCRSimulateError` tests): the seam is one shared closure, so
    // a second concurrent user would replace the first test's predicate.

    @Test("Layer 2 fold: unmappable and unchecked → true; the in-region note, the fill note and clean → false")
    func layer2FoldClassification() {
        typealias Bucket = VerificationEngine.PageOCRBucket
        func fold(_ bucket: Bucket, mode: PipelineMode = .searchableRedaction)
            -> (status: VerificationStatus, flag: Bool) {
            let r = VerificationEngine.foldLayer2PageOutcomes(
                [(page: 1, bucket: bucket)], pipelineMode: mode, documentHasRegions: true)
            return (r.0, r.3)
        }
        let unmappable = fold(.unmappable)
        #expect(unmappable.status.isWarn && unmappable.flag, "unmappable: \(unmappable)")
        let unchecked = fold(.unchecked)
        #expect(unchecked.status.isWarn && unchecked.flag, "unchecked: \(unchecked)")
        let inRegion = fold(.textInRegionSearchable)
        #expect(inRegion.status.isWarn && !inRegion.flag, "in-region text is a note: \(inRegion)")
        let fill = fold(.fillArtifactInRegion)
        #expect(fill.status.isInfo && !fill.flag, "fill note: \(fill)")
        let clean = fold(.clean)
        #expect(clean.status == .pass && !clean.flag, "clean: \(clean)")
        let leak = fold(.sensitiveTermInRegion)
        #expect(leak.status.isFail && !leak.flag, "leak: \(leak)")
    }

    // MARK: - Layer 3 (Binary String Search)

    @Test("Layer 3: all terms too short → true")
    func layer3AllShort() async throws {
        let (doc, url) = try TestFixtures.writeTempPDF(TestFixtures.blankPage(), prefix: "cnv_l3_")
        defer { try? FileManager.default.removeItem(at: url) }
        let r = await run(2, doc, mode: .secureRasterization, terms: ["ab", "xy"])
        #expect(message(r).contains("shorter than 3 characters"), "got \(r.status)")
        expectFlag(r, true, "L3 all-short")
    }

    @Test("Layer 3: the automaton over its size limit → true")
    func layer3Degraded() async throws {
        let (doc, url) = try TestFixtures.writeTempPDF(TestFixtures.blankPage(), prefix: "cnv_l3d_")
        defer { try? FileManager.default.removeItem(at: url) }
        let r = await run(2, doc, mode: .secureRasterization, terms: [String(repeating: "a", count: 400_000)])
        #expect(message(r).contains("exceeded size limit"), "got \(r.status)")
        expectFlag(r, true, "L3 degraded")
    }

    @Test("Layer 3: an EXIF hit (a note held as WARN) → false; no terms (INFO) → false")
    func layer3FindingsAndInfo() async throws {
        let (doc, url) = try TestFixtures.writeTempPDF(
            TestFixtures.pdfWithDCTImageStream(TestFixtures.exifJPEG(app1Payloads: ["CLASSIFIED"])),
            prefix: "cnv_l3e_")
        defer { try? FileManager.default.removeItem(at: url) }
        let exif = await run(2, doc, mode: .secureRasterization, terms: ["CLASSIFIED"])
        #expect(exif.status.isWarn, "the EXIF hit is a WARN note; got \(exif.status)")
        expectFlag(exif, false, "L3 EXIF note")
        let info = await run(2, doc, mode: .secureRasterization, terms: [])
        #expect(info.status.isNotApplicable, "got \(info.status)")
        expectFlag(info, false, "L3 no terms")
    }

    // MARK: - Layers 4 / 5 (Structure, Metadata)

    @Test("Layer 4: structural notes (a routine WARN) → false")
    func layer4StructuralFindings() async throws {
        let (doc, url) = try TestFixtures.writeTempPDF(TestFixtures.withCatalogKey("URI"), prefix: "cnv_l4_")
        defer { try? FileManager.default.removeItem(at: url) }
        let r = await run(3, doc, mode: .secureRasterization)
        #expect(message(r).contains("Structural findings"), "got \(r.status)")  // LegalPhrases:safe (the engine message)
        expectFlag(r, false, "L4 structural notes")
    }

    @Test("Layer 5: metadata present warns, fields not rewritten read Needs review → false")
    func layer5RoutineWarns() async throws {
        let (trapped, u1) = try TestFixtures.writeTempPDF(
            TestFixtures.writerShapedMetadata(infoDictBody: "/Trapped /True"), prefix: "cnv_l5t_")
        defer { try? FileManager.default.removeItem(at: u1) }
        let present = await run(4, trapped, mode: .secureRasterization)
        #expect(message(present).contains("Metadata present"), "got \(present.status)")
        expectFlag(present, false, "L5 metadata present")

        let (producer, u2) = try TestFixtures.writeTempPDF(
            TestFixtures.withMetadataRaw(infoDictBody: "/Producer (SyntheticWriter)"), prefix: "cnv_l5p_")
        defer { try? FileManager.default.removeItem(at: u2) }
        let attest = await run(4, producer, mode: .secureRasterization)
        #expect(message(attest).contains("not rewritten"), "got \(attest.status)")
        if case .attention = attest.status {} else { Issue.record("L5 not rewritten: Needs review expected, got \(attest.status)") }
        expectFlag(attest, false, "L5 not rewritten")
    }

    // MARK: - Search Re-check

    @Test("Search Re-check: a page that could not be checked → true; no searches → INFO false; an applied search with no box over its matches compared nothing → true")
    func searchRecheck() async throws {
        // 300-DPI render of a 40×40-inch page exceeds the searcher's OCR pixel
        // cap → "too large to scan for text" (the layer's unchecked WARN).
        let size = CGSize(width: 40 * 72, height: 40 * 72)
        let img = try TestFixtures.renderedTextImage("CONFIDENTIAL", width: 1600, height: 1600, fontSize: 160)
        let (doc, url) = try await TestFixtures.imagePagesPDF([img], size: size, prefix: "cnv_sr_")
        defer { try? FileManager.default.removeItem(at: url) }
        let unchecked = await run(5, doc, mode: .secureRasterization,
                                  searches: [TestFixtures.textRequest("CONFIDENTIAL")])
        #expect(message(unchecked).contains("could not be checked"), "got \(unchecked.status)")
        expectFlag(unchecked, true, "re-check unchecked")

        let (blank, u2) = try TestFixtures.writeTempPDF(TestFixtures.blankPage(), prefix: "cnv_srb_")
        defer { try? FileManager.default.removeItem(at: u2) }
        let info = await run(5, blank, mode: .secureRasterization)
        #expect(info.status.isNotApplicable, "got \(info.status)")
        expectFlag(info, false, "re-check no searches")
        // An applied search with no box over its matches: the coverage
        // check compared nothing, which is could not verify. The clean
        // re-run that keeps the flag clear is a covered one
        // (`SearchRecheckTests`, its covered runs).
        let noBox = await run(5, blank, mode: .secureRasterization,
                              searches: [TestFixtures.textRequest("Delia")])
        #expect(message(noBox) == "Re-ran 1 search; \(SearchRecheck.coverageNoSearchMatchClause)", "got \(noBox.status)")
        expectFlag(noBox, true, "re-check compared nothing")
    }

    // MARK: - Model default

    @Test("LayerResult defaults the flag to false")
    func modelDefault() {
        #expect(LayerResult.mock(status: .warn("x")).couldNotVerify == false)
        let flagged = LayerResult(
            name: "n", symbolName: "s", status: .warn("w"), shortDescription: "w",
            detailDescription: "d", pageReferences: nil, durationSeconds: 0, couldNotVerify: true)
        #expect(flagged.couldNotVerify)
    }

    // MARK: - Source census

    /// Every `.warn(` construction in the verification files is classified
    /// here — the could-not-verify family (20 sites) and the routine-note
    /// WARNs — and so is every could-not-verify condition and joined warning
    /// a check hands the row composer (`UnverifiedCondition(`,
    /// `CheckWarning(`), so a new site cannot land silently: an
    /// unclassified construction, a moved message or a changed count fails.
    @Test("source census: the could-not-verify family is exactly 20 sites and every WARN construction is classified")
    func warnSiteCensus() throws {
        struct Marker { let text: String; let family: Bool; let sites: Int; let lines: Int }
        let markers: [String: [Marker]] = [
            "VerificationEngine.swift": [
                Marker(text: "Could not verify /AcroForm absence", family: true, sites: 1, lines: 1),
                Marker(text: "could not be read for this check", family: true, sites: 0, lines: 2),
                Marker(text: "return .warn(msg)", family: false, sites: 0, lines: 1),
                Marker(text: "Some verification checks were skipped", family: false, sites: 0, lines: 1),
            ],
            // Layers 4 and 5, in their own file. Could not inspect document
            // structure has two sites: a document that could not be loaded,
            // and a file with no end marker. Could not inspect metadata has
            // five: a document that could not be loaded, a file with no
            // information dictionary, a fixed field that did not decode, a
            // file with no identifier, and an identifier that cannot be
            // recomputed. The four whole-row ones share one constant.
            "VerificationEngine+Structural.swift": [
                Marker(text: "Could not inspect document structure", family: true, sites: 2, lines: 2),
                Marker(text: "Could not inspect metadata", family: true, sites: 5, lines: 2),
                Marker(text: "Structural findings:", family: false, sites: 0, lines: 1),  // LegalPhrases:safe (the engine message)
                Marker(text: "Producer or timestamp fields were not rewritten", family: false, sites: 0, lines: 1),
                Marker(text: "File identifier was not derived from the file contents", family: false, sites: 0, lines: 1),
                Marker(text: "\\(prefix): \\(warnings.joined", family: false, sites: 0, lines: 1),
            ],
            // The size limit has two sites with one message, which stands on
            // its constant: the whole row, where nothing was searched, and a
            // condition beside the rest, where only the words added from
            // under a box were left out.
            "VerificationEngine+Layer3.swift": [
                Marker(text: "All sensitive terms shorter than 3 characters", family: true, sites: 1, lines: 1),
                Marker(text: "UnverifiedCondition(sentence: shortTermTail(droppedTermCount), pages: [])", family: true, sites: 1, lines: 1),
                Marker(text: "Sensitive term search exceeded size limit", family: true, sites: 0, lines: 1),
                Marker(text: "status: .warn(Self.termLimitSentence)", family: true, sites: 1, lines: 1),
                Marker(text: "UnverifiedCondition(sentence: Self.termLimitSentence, pages: [])", family: true, sites: 1, lines: 1),
                Marker(text: "Could not read output PDF for binary search", family: true, sites: 1, lines: 1),
                Marker(text: "UnverifiedCondition(sentence: unreadablePagesSentence(pages), pages: pages)", family: false, sites: 0, lines: 1),
                Marker(text: "CheckWarning(sentence: $0.message, pages: $0.pages)", family: false, sites: 0, lines: 1),
            ],
            "Layer2OCRCheck+Sweep.swift": [
                Marker(text: "OCR coordinates could not be mapped to page space", family: true, sites: 1, lines: 1),
                Marker(text: "OCR could not be run on", family: true, sites: 1, lines: 1),
                Marker(text: "UnverifiedCondition(sentence: WordsNotLookedForCopy.covered, pages: [])", family: true, sites: 1, lines: 1),
                Marker(text: "OCR detected text within a redacted region", family: false, sites: 0, lines: 1),
            ],
            // The re-check's two WARN sites, both could-not-verify: the fold's
            // (pages it could not check, a coverage check it could not run,
            // could not read a page for, or that compared nothing, a search
            // whose letters its reading does not return) and the
            // scan-only outcome for a coverage check it could not run.
            "SearchRecheck.swift": [
                Marker(text: "status: .warn(message)", family: true, sites: 2, lines: 2),
            ],
            // The sweep's one WARN family: pages it could not read (the
            // re-check's clause vocabulary) and own terms whose letters its
            // reading does not return, as its WARN or beside its issue.
            "DetectionSweep.swift": [
                Marker(text: "status: .warn(message)", family: true, sites: 1, lines: 1),
                Marker(text: "UnverifiedCondition(sentence: uncheckedClause, pages: uncheckedPages)", family: false, sites: 0, lines: 1),
                Marker(text: "UnverifiedCondition(sentence: WordsNotLookedForCopy.scanTerms, pages: termPages)", family: false, sites: 0, lines: 1),
            ],
            // The accurate reading's answer on Text Recognition's row: the
            // check's own sentences again, and one place for a page that was
            // read and gave no answer.
            "AccentedTerms.swift": [
                Marker(text: "parts.append(WordsNotLookedForCopy.covered)", family: true, sites: 1, lines: 1),
                Marker(text: "UnverifiedCondition(sentence: $1, pages:", family: false, sites: 0, lines: 1),
                Marker(text: "CheckWarning(sentence: said, pages: before.pageReferences)", family: false, sites: 0, lines: 1),
            ],
            // The row composer: it joins the sentences the checks hand it and
            // classifies none of its own.
            "CheckRowComposition.swift": [
                Marker(text: "CheckRow(status: .warn(joined)", family: false, sites: 0, lines: 1),
                Marker(text: "CheckRow(status: .warn(first.sentence)", family: false, sites: 0, lines: 1),
            ],
        ]
        // Pinned `.warn(` construction counts (pattern matches excluded),
        // and pinned condition / joined-warning construction counts.
        let constructionCounts = [
            "VerificationEngine.swift": 2, "VerificationEngine+Structural.swift": 3,
            "VerificationEngine+Layer3.swift": 3,
            "Layer2OCRCheck+Sweep.swift": 0,
            "SearchRecheck.swift": 2, "DetectionSweep.swift": 1, "AccentedTerms.swift": 0,
            "CheckRowComposition.swift": 2,
        ]
        let conditionCounts = [
            "VerificationEngine.swift": 2, "VerificationEngine+Structural.swift": 3,
            "VerificationEngine+Layer3.swift": 3,
            "Layer2OCRCheck+Sweep.swift": 3,
            "SearchRecheck.swift": 0, "DetectionSweep.swift": 2, "AccentedTerms.swift": 1,
            "CheckRowComposition.swift": 0,
        ]
        let joinedWarningCounts = [
            "VerificationEngine+Structural.swift": 1,
            "VerificationEngine+Layer3.swift": 1, "Layer2OCRCheck+Sweep.swift": 1,
            "AccentedTerms.swift": 1,
        ]

        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/RedactionEngine/Verification")
        var familySites = 0
        for (file, list) in markers {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            let lines = text.components(separatedBy: "\n")
            let constructions = lines.filter { $0.contains(".warn(") && !$0.contains("case .warn(") }
            #expect(constructions.count == constructionCounts[file],
                    "\(file): \(constructions.count) `.warn(` constructions; the census pins \(constructionCounts[file] ?? -1) — classify the new site here and set the flag at it")
            let code = lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            let conditions = code.filter { $0.contains("UnverifiedCondition(") }.count
            #expect(conditions == conditionCounts[file],
                    "\(file): \(conditions) could-not-verify conditions; the census pins \(conditionCounts[file] ?? -1) — classify the new site here")
            let joined = code.filter { $0.contains("CheckWarning(") }.count
            #expect(joined == joinedWarningCounts[file, default: 0],
                    "\(file): \(joined) joined warnings; the census pins \(joinedWarningCounts[file, default: 0]) — classify the new site here")
            for m in list {
                let hits = lines.filter {
                    $0.contains(m.text) && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//")
                }.count
                #expect(hits == m.lines, "\(file): '\(m.text)' on \(hits) lines, expected \(m.lines)")
                familySites += m.sites
            }
        }
        #expect(familySites == 20, "the could-not-verify family is \(familySites) sites; the contract says 20")
    }
}
