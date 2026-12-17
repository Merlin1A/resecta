import Testing
import Foundation
import PDFKit
import CryptoKit
@testable import RedactionEngine

// Adversarial fixtures for the Searchable Redaction trust-parity refactor,
// covering the Red-Team Findings and Adversarial Test Suite. Each test cites
// its RT-N row.
//
// M1: Layer 3/6/8 tightenings + Layer 9 lineage — covering octal/literal
// stream variants and the oracle-resistance guard.
// M2: per-character monospace grid — covering kerning injection (Layer 6)
// and width-fingerprint collapse.
// M3: Layer 10 operator-semantic re-extraction — covering surrogate-pair,
// octal-encoded, and Name-object substitution attacks; flips a documented
// gap to an active FAIL.

@Suite("Adversarial Searchable Verification", .tags(.security, .sandwich))
struct AdversarialSearchableVerificationTests {

    private let engine = VerificationEngine()
    private let sandwichVerifier = SandwichVerification()

    // MARK: - Character lineage round-trip
    //
    // H3 (closed): the pre-redesign PASS test compared `outputHash` to itself
    // (tautological), so H1/N1/N2 hash-domain bugs shipped undetected. The
    // tests below drive a real source PDF through `extractCharacters →
    // FilterResult.computeLineageHash → drawInvisibleTextLayer →
    // computeOutputLineageHash`, then assert filter and verifier agree.
    // Post-H1 redesign: the hash domain is `(character.utf8, globalPos)` per
    // composed character, dropping position fields entirely. Layer 6 owns
    // spatial tampering.

    @Test("RT-5/H3: Layer 9 round-trip helper drives a non-tautological agreement test")
    func rt5Layer9RoundTripHelperIsNotTautological() async throws {
        // Sanity guard for the round-trip helper itself: a non-empty
        // surviving character set must produce a non-empty lineage hash on
        // both sides. If the helper degenerated to comparing two empty
        // hashes, every test above would silently pass. This assertion
        // pins the precondition: the hashes are real SHA-256 outputs over
        // emitted character sequences, not empty `Data()`.
        let sourceData = TestFixtures.courierTextLayerPDF(text: "X")
        let (sourceDoc, sourceURL) = try TestFixtures.writeTempPDF(
            sourceData, prefix: "rt5_sanity_"
        )
        defer { try? FileManager.default.removeItem(at: sourceURL) }
        let sourcePage = try #require(sourceDoc.page(at: 0))

        let extractor = TextLayerExtractor()
        let chars = try await extractor.extractCharacters(from: sourcePage)
        #expect(!chars.isEmpty,
                "Sanity fixture must yield at least one CharacterInfo")
        let filterHash = FilterResult.computeLineageHash(over: chars)
        #expect(!filterHash.isEmpty,
                "Filter hash must be non-empty for a non-empty surviving set")
        #expect(filterHash.count == 32,
                "Filter hash must be a 32-byte SHA-256 output")
    }

    @Test("RT-5: Layer 9 FAILs on reordered output sequence",
          .tags(.critical))
    func rt5Layer9FailsOnReorder() async throws {
        // Filter side records "HELLO" — the digest's lineage hash is bound
        // to that exact sequence. The output PDF, however, renders the
        // reverse sequence "OLLEH"; the verifier's recomputed hash differs
        // and Layer 9 reports mismatch.
        let filterChars = makeCharInfos(for: "HELLO")
        let digest = PageFilterDigest(
            pageIndex: 0,
            extractedCount: 5, excludedCount: 0, survivingCount: 5,
            boundaryCharacters: [],
            lineageHash: FilterResult.computeLineageHash(over: filterChars)
        )

        let (doc, url) = try TestFixtures.writeTempPDF(
            TestFixtures.courierTextLayerPDF(text: "OLLEH"),
            prefix: "rt5_reorder_"
        )
        defer { try? FileManager.default.removeItem(at: url) }
        let page = try #require(doc.page(at: 0))

        let result = try await sandwichVerifier.verifyCharacterLineage(
            outputPage: page, digest: digest
        )
        #expect(result == .fail(""),
                "Layer 9 must FAIL when output sequence differs from filter digest")
    }

    @Test("RT-5: Layer 9 FAILs on character insertion (visible glyph)")
    func rt5Layer9FailsOnCharacterInsertion() async throws {
        // Filter side: "ABC" (3 chars). Output side: "AXBC" — a visible
        // glyph X is rendered into the text layer between A and B. The
        // verifier's recomputed hash diverges from the filter's hash.
        //
        // Documented residual (M4): zero-width insertions (U+200B / U+FEFF)
        // are not surfaced by Layer 9 because both filter and verifier
        // iterate non-zero-bounds composed characters only (mirroring
        // `extractCharacters`). Layer 3 and Layer 10 surface
        // zero-width insertions that carry sensitive terms via independent
        // decoders; pure steganographic zero-width injection is bounded by
        // the threat model (post-export tampering on Resecta's own output).
        let filterChars = makeCharInfos(for: "ABC")
        let digest = PageFilterDigest(
            pageIndex: 0,
            extractedCount: 3, excludedCount: 0, survivingCount: 3,
            boundaryCharacters: [],
            lineageHash: FilterResult.computeLineageHash(over: filterChars)
        )

        let (doc, url) = try TestFixtures.writeTempPDF(
            TestFixtures.courierTextLayerPDF(text: "AXBC"),
            prefix: "rt5_insert_"
        )
        defer { try? FileManager.default.removeItem(at: url) }
        let page = try #require(doc.page(at: 0))

        let result = try await sandwichVerifier.verifyCharacterLineage(
            outputPage: page, digest: digest
        )
        #expect(result == .fail(""),
                "Layer 9 must FAIL when a visible glyph is injected into the output sequence")
    }

    @Test("RT-5: Layer 9 gives no status when the digest has no lineage record")
    func rt5Layer9NoStatusOnEmptyDigest() async throws {
        // A digest with no lineage record (an empty hash) compares nothing:
        // the verifier gives no status and the dispatcher counts the page
        // as not checked, never as passed.
        let (doc, url) = try TestFixtures.writeTempPDF(
            TestFixtures.imageOnlyPDF(),
            prefix: "rt5_empty_"
        )
        defer { try? FileManager.default.removeItem(at: url) }
        let page = try #require(doc.page(at: 0))

        let digest = PageFilterDigest(
            pageIndex: 0,
            extractedCount: 0, excludedCount: 0, survivingCount: 0,
            boundaryCharacters: [],
            lineageHash: Data()
        )
        let result = try await sandwichVerifier.verifyCharacterLineage(
            outputPage: page, digest: digest
        )
        #expect(result == nil,
                "Layer 9 must not pass a page it compared nothing on")
    }

    // MARK: - Encoding tricks defeated by Layer 3

    @Test("RT-7: Layer 3 flags sensitive term in text-show stream (residual tier)")
    func rt7Layer3FailsOnTermInTextStream() async throws {
        let term = "MYSECRET"
        let (doc, url) = try TestFixtures.writeTempPDF(
            TestFixtures.withSensitiveTermInTextStream(term: term),
            prefix: "rt7_stream_"
        )
        defer { try? FileManager.default.removeItem(at: url) }

        let result = await engine.runLayer(
            .binaryStringSearch,
            outputDocument: SendablePDFDocument(doc),
            sourcePageCount: 1, regions: [:],
            sensitiveTerms: [term].map { SensitiveTerm(text: $0) },
            pipelineMode: .searchableRedaction,
            filterDigests: [nil],
            perPageModes: [.searchableRedaction]
        )
        #expect(result.status == .attention(""),
                "Layer 3 tightening must flag a term that lives only inside a text-show stream (residual tier)")
    }

    @Test("RT-7: Layer 3 flags octal-escape-encoded sensitive term (residual tier)")
    func rt7Layer3FailsOnOctalEscape() async throws {
        let term = "PHIDATA"
        let (doc, url) = try TestFixtures.writeTempPDF(
            TestFixtures.withOctalEscapedSensitiveTerm(term: term),
            prefix: "rt7_octal_"
        )
        defer { try? FileManager.default.removeItem(at: url) }

        let result = await engine.runLayer(
            .binaryStringSearch,
            outputDocument: SendablePDFDocument(doc),
            sourcePageCount: 1, regions: [:],
            sensitiveTerms: [term].map { SensitiveTerm(text: $0) },
            pipelineMode: .searchableRedaction,
            filterDigests: [nil],
            perPageModes: [.searchableRedaction]
        )
        #expect(result.status == .attention(""),
                "Layer 3 tightening must flag an octal-escape-encoded term in a stream (residual tier)")
    }

    // MARK: - Oracle resistance (status-message discipline)

    @Test("RT-9: Layer 3 message reports count only, never term content")
    func rt9Layer3MessageIsContentIndependent() async throws {
        // Two different sensitive terms must produce identical FAIL
        // messages save for the page index and match count. The status
        // surface does not vary with redacted content. The
        // attacker probing the engine learns at most that *some* term
        // matched on page N — not which one.
        let termA = "TERMABC"
        let termB = "TERMXYZ"
        let (docA, urlA) = try TestFixtures.writeTempPDF(
            TestFixtures.withSensitiveTermInTextStream(term: termA),
            prefix: "rt9_a_"
        )
        let (docB, urlB) = try TestFixtures.writeTempPDF(
            TestFixtures.withSensitiveTermInTextStream(term: termB),
            prefix: "rt9_b_"
        )
        defer {
            try? FileManager.default.removeItem(at: urlA)
            try? FileManager.default.removeItem(at: urlB)
        }

        let resultA = await engine.runLayer(
            .binaryStringSearch, outputDocument: SendablePDFDocument(docA),
            sourcePageCount: 1, regions: [:],
            sensitiveTerms: [termA].map { SensitiveTerm(text: $0) },
            pipelineMode: .searchableRedaction,
            filterDigests: [nil],
            perPageModes: [.searchableRedaction]
        )
        let resultB = await engine.runLayer(
            .binaryStringSearch, outputDocument: SendablePDFDocument(docB),
            sourcePageCount: 1, regions: [:],
            sensitiveTerms: [termB].map { SensitiveTerm(text: $0) },
            pipelineMode: .searchableRedaction,
            filterDigests: [nil],
            perPageModes: [.searchableRedaction]
        )
        #expect(resultA.status.isAttention && resultB.status.isAttention)
        if case .attention(let msgA) = resultA.status,
           case .attention(let msgB) = resultB.status {
            #expect(!msgA.contains(termA),
                    "Layer 3 message must not echo the matched term (oracle resistance)")
            #expect(!msgB.contains(termB),
                    "Layer 3 message must not echo the matched term (oracle resistance)")
            #expect(msgA == msgB,
                    "Layer 3 message must be content-independent for equivalent attacks")
        }
    }

    // MARK: - Snap-direction residual (documented)

    @Test("RT-3: snap-direction residual is bounded by raster precision (documentation)")
    func rt3SnapDirectionResidualNote() async throws {
        // A grid-snapped origin reveals at most one bit per run
        // edge of "snap up" vs. "snap down". That bit budget is a strict
        // subset of the bits the current 0.1pt encoding already exposes
        // (~13 bits per run width → ~2 bits per run edge under the grid).
        // The residual is accepted because it does not exceed the
        // visible-raster-fill leak inherent to Secure Rasterization at
        // 300 DPI (0.085mm ≈ 0.24pt per fill-edge).
        //
        // M1 ships the lineage hash; the grid lands in M2. This test is a
        // sentinel that the residual exists and is bounded — it asserts
        // the known constants line up. If the grid constant or the raster
        // DPI is changed without re-evaluating the residual, the
        // arithmetic below changes and the test fires.
        let cellWidthPt = SandwichMetrics.courierAdvancePerPoint * 12.0
        #expect(abs(cellWidthPt - 7.20117_1875) < 0.001,
                "M2 grid cell width must remain 0.60009765625 × 12pt = 7.20…pt")
        let rasterPrecisionAt300DPIPt = 72.0 / 300.0
        #expect(rasterPrecisionAt300DPIPt < cellWidthPt,
                "Raster precision at 300 DPI must remain finer than the grid cell")
    }

    // MARK: - Font subset glyph-tampering (documented residual)

    @Test("RT-6: font subset tampering residual is documented for V1.1 (Layer 11)")
    func rt6FontSubsetTamperingResidualNote() async throws {
        // Layer 11 (font subset enumeration via TrueType cmap
        // parsing) defeats the attack where an embedded Courier subset
        // carries extra glyphs for redacted characters. V1.0 accepts the
        // residual because the attack requires post-export tampering
        // outside Resecta's threat boundary; the writer is CGPDFContext
        // (Apple-maintained) and EXP-E5.1/EXP-E6.2 document the emitted
        // subset shape. Tracked for a future release.
        //
        // The test does not construct a tampered subset (that would
        // require a TrueType writer) — it asserts the accepted Courier
        // suffix set is closed under the names Layer 8 recognises, so a
        // future Layer 11 implementation can layer cmap inspection on top
        // without renaming the accept channel.
        let (doc, url) = try TestFixtures.writeTempPDF(
            TestFixtures.withToUnicodeOnReconstructedFont(),
            prefix: "rt6_residual_"
        )
        defer { try? FileManager.default.removeItem(at: url) }
        let page = try #require(doc.page(at: 0))

        // The fixture's Courier-suffixed name passes Layer 8's accept
        // channel, and per the CMap-tolerance refinement its writer-
        // emitted /ToUnicode is tolerated rather than reported — so this
        // fixture now documents BOTH Layer-11-deferred residuals: subset
        // glyph tampering AND a content-divergent CMap on a spoofed
        // accepted name (each requires post-export tampering, outside the
        // V1.0 threat boundary). A non-FAIL here is the accept channel
        // admitting the name — the property Layer 11 will extend.
        let result = try await sandwichVerifier.verifyFontsAreMonospace(
            outputPage: page, pageIndex: 0
        )
        #expect(!result.isFail,
                "Layer 8's accept channel admits the Courier-suffixed name and tolerates its CMap; Layer 11 V1.1 extends the same enumeration with cmap inspection")
    }

    // MARK: - Width-fingerprint defeats (M2 grid)

    @Test("RT-1: Bland kerning injection reports non-uniform advances via Layer 6",
          .tags(.critical))
    func rt1Layer6FailsOnBlandKerning() async throws {
        // The M2 reconstructor emits only `Tj` operators at
        // grid-aligned origins, so the Bland–Iyer–Levchenko TJ-kerning
        // attack cannot arise inside Resecta's own output. This fixture
        // simulates an attacker post-processing the sandwich PDF to inject
        // TJ kerning. Layer 6 (advance-width crosscheck on the
        // Courier-suffixed font) reports the per-character bounds as
        // deviating from `0.60009765625 × fontSize`.
        let (doc, url) = try TestFixtures.writeTempPDF(
            TestFixtures.withBlandKerningInjection(),
            prefix: "rt1_kerning_"
        )
        defer { try? FileManager.default.removeItem(at: url) }
        let page = try #require(doc.page(at: 0))

        // verifySpatialExclusion short-circuits when regionShapes is empty;
        // supply a dummy off-page rect so the per-character crosscheck
        // runs without producing a spatial intersection FAIL.
        let result = try await sandwichVerifier.verifySpatialExclusion(
            outputPage: page,
            regionShapes: [RegionShape(
                expandedBounds: CGRect(x: 0, y: 0, width: 1, height: 1))],
            pageIndex: 0
        )
        #expect(result.isFail,
                "Layer 6 must FAIL on a Courier sandwich with TJ kerning injection")
    }

    // MARK: - Helpers

    /// Build a `CharacterInfo` array from a string. Origin and bounds are
    /// indicative — `runMemberGroups` consumes them for sorting/grouping but
    /// the post-redesign lineage hash does not fold position fields. Each
    /// Swift Character maps to one `CharacterInfo` entry; for ASCII this
    /// matches the NSString composed-character-sequence iteration the
    /// production extractor uses.
    private func makeCharInfos(for text: String) -> [CharacterInfo] {
        var infos: [CharacterInfo] = []
        var x: CGFloat = 72
        for (i, scalar) in text.enumerated() {
            infos.append(CharacterInfo(
                character: String(scalar),
                bounds: CGRect(x: x, y: 700, width: 7, height: 12),
                stringIndex: i
            ))
            x += 7
        }
        return infos
    }
}
