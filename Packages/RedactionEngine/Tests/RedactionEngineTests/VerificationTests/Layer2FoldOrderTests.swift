import Testing
import Foundation
@testable import RedactionEngine

// Cross-page Layer-2 fold precedence.
// A redacted term still readable OUTSIDE every region folds to ATTENTION on
// both page modes, above the whole WARN tier — the Searchable in-region WARN
// included (the report aggregate ranks attention above warn) — and with the
// matched term texts threaded for the results row. The could-not-verify
// WARNs (unmappable coordinates, then unchecked pages) return ahead of every
// informational note, so a page whose check did not run is never folded
// into a note the aggregate reads as a pass. Within the note tier the order
// stays specificity (fill artifact > generic outside text). Pages carrying
// only their own un-redacted content outside every region are a PASS with
// a detail sentence on both modes — the check read them and reports
// nothing (mapping matrix + the detail string pinned below).

@Suite("Layer 2 fold arm order")
struct Layer2FoldOrderTests {
    private typealias Bucket = VerificationEngine.PageOCRBucket

    private func fold(
        _ outcomes: [(page: Int, bucket: Bucket)],
        mode: PipelineMode = .secureRasterization,
        hasRegions: Bool = true,
        terms: [Int: [String]] = [:]
    ) -> (status: VerificationStatus, pages: [Int]?, terms: [String]?, couldNotVerify: Bool, copy: LayerCopy?) {
        let result = VerificationEngine.foldLayer2PageOutcomes(
            outcomes, pipelineMode: mode, documentHasRegions: hasRegions,
            reviewTermsByPage: terms)
        return (result.0, result.1, result.2, result.3, result.4)
    }

    private func message(_ status: VerificationStatus) -> String {
        switch status {
        case .fail(let m), .warn(let m), .info(let m), .attention(let m), .notApplicable(let m): m
        case .pass, .skipped: ""
        }
    }

    /// Walks the full arm chain: every bucket present on its own page, then
    /// the winning bucket removed one step at a time. Each step pins the
    /// arm's tier, message wording, and 0-based page references, so ANY
    /// precedence change reads red here.
    @Test("full precedence walk pins every arm's position")
    func fullPrecedenceWalk() {
        var outcomes: [(page: Int, bucket: Bucket)] = [
            (1, .sensitiveTermInRegion),
            (2, .textInRegionSecureRaster),
            (3, .textInRegionSearchable),
            (4, .sensitiveTermOutsideRegions),
            (5, .unmappable),
            (6, .fillArtifactInRegion),
            (7, .textOutsideRegionsOnly),
            (8, .unchecked),
            (9, .clean),
        ]
        let terms = [4: ["CONFIDENTIAL"]]

        var r = fold(outcomes, mode: .searchableRedaction, terms: terms)
        #expect(r.status.isFail, "term in region outranks every arm — got \(r.status)")
        #expect(message(r.status).contains("Sensitive text detected within a redacted region"))
        #expect(r.pages == [0])
        #expect(r.terms == nil, "only the attention arm carries term texts")

        outcomes.removeAll { $0.bucket == .sensitiveTermInRegion }
        r = fold(outcomes, mode: .searchableRedaction, terms: terms)
        #expect(r.status.isFail, "in-region text on a rasterized page FAILs next — got \(r.status)")
        #expect(message(r.status).contains("Readable text detected within a redacted region"))
        #expect(r.pages == [1])

        outcomes.removeAll { $0.bucket == .textInRegionSecureRaster }
        r = fold(outcomes, mode: .searchableRedaction, terms: terms)
        // A redacted term readable outside every region: ATTENTION, above the
        // whole WARN tier (the aggregate ranks attention above warn), with the
        // term texts threaded and the message content-free.
        #expect(r.status.isAttention, "term-outside ATTENTION returns ahead of the WARN tier — got \(r.status)")
        #expect(message(r.status).contains("still readable"))
        #expect(!message(r.status).contains("CONFIDENTIAL"), "the message never echoes a term")
        #expect(r.pages == [3])
        #expect(r.terms == ["CONFIDENTIAL"])
        #expect(!r.couldNotVerify, "a leak result never carries the could-not-verify flag")

        // The could-not-verify WARNs lead every note; the in-region text
        // warning is joined after them, and their pages are the row's.
        outcomes.removeAll { $0.bucket == .sensitiveTermOutsideRegions }
        r = fold(outcomes, mode: .searchableRedaction, terms: terms)
        #expect(r.status.isWarn, "unmappable WARN returns ahead of the notes — got \(r.status)")
        #expect(message(r.status).hasPrefix("OCR coordinates could not be mapped to page space"))
        #expect(message(r.status).hasSuffix("; OCR could not be run on 1 page; OCR detected text within a redacted region on page 3"))
        #expect(r.couldNotVerify, "unmappable coordinates: the check did not fully run")
        #expect(r.pages == [4, 7])
        #expect(r.terms == nil)

        outcomes.removeAll { $0.bucket == .unmappable }
        r = fold(outcomes, mode: .searchableRedaction, terms: terms)
        #expect(r.status.isWarn, "unchecked pages WARN ahead of the notes — got \(r.status)")
        #expect(message(r.status) == "OCR could not be run on 1 page; OCR detected text within a redacted region on page 3")
        #expect(r.couldNotVerify, "unchecked pages: the check did not fully run")
        #expect(r.pages == [7])

        outcomes.removeAll { $0.bucket == .unchecked }
        r = fold(outcomes, mode: .searchableRedaction, terms: terms)
        #expect(r.status.isWarn, "in-region text on a Searchable page WARNs next — got \(r.status)")
        #expect(message(r.status).contains("OCR detected text within a redacted region"))
        #expect(r.pages == [2])
        #expect(!r.couldNotVerify)

        // Note tier, most specific first: fill artifact ahead of generic
        // outside text.
        outcomes.removeAll { $0.bucket == .textInRegionSearchable }
        r = fold(outcomes, mode: .searchableRedaction, terms: terms)
        #expect(r.status.isInfo, "fill note wins the note tier — got \(r.status)")
        #expect(message(r.status).contains("no readable text recovered"))
        #expect(r.pages == [5])

        outcomes.removeAll { $0.bucket == .fillArtifactInRegion }
        r = fold(outcomes, mode: .searchableRedaction, terms: terms)
        #expect(r.status == .pass, "outside-text-only pages fold to PASS with a detail — got \(r.status)")
        #expect(r.copy?.detail == VerificationEngine.layer2OutsideTextDetail)
        #expect(r.pages == nil)

        outcomes.removeAll { $0.bucket == .textOutsideRegionsOnly }
        r = fold(outcomes, mode: .searchableRedaction, terms: terms)
        #expect(r.status == .pass, "clean pages alone fold to PASS — got \(r.status)")
        #expect(r.copy == nil, "a clean fold carries no detail")
        #expect(r.pages == nil)
        #expect(r.terms == nil)
    }

    /// The same walk over the nine results a picture page can have, a
    /// fragment beside a box among them. Each step pins the winning result's
    /// tier, its whole message, its pages, its terms and its mark, then takes
    /// that result away and reads the next one.
    @Test("full precedence walk over a picture page's results pins every arm's position")
    func fullPrecedenceWalkOnPicturePages() {
        typealias Step = (top: Bucket, status: VerificationStatus, pages: [Int]?, terms: [String]?, mark: Bool)
        let unmapped = "OCR coordinates could not be mapped to page space on page 5 — text could not be confirmed inside or outside a redacted region"
        let unrun = "OCR could not be run on 1 page"
        let steps: [Step] = [
            (.sensitiveTermInRegion,
             .fail("Sensitive text detected within a redacted region on page 1"), [0], nil, false),
            (.textInRegionSecureRaster,
             .fail("Readable text detected within a redacted region on page 2"), [1], nil, false),
            (.sensitiveTermOutsideRegions,
             .attention("Text matching your redactions is still readable on page 3 — read by OCR outside every redacted region"),
             [2], ["CONFIDENTIAL"], false),
            (.sensitiveTermFragmentBesideRegion,
             .attention("Part of a redacted term is readable beside a redaction box on page 4 — read by OCR at the box's edge"),
             [3], ["INTERNAL"], false),
            (.unmappable, .warn("\(unmapped); \(unrun)"), [4, 5], nil, true),
            (.unchecked, .warn(unrun), [5], nil, true),
            (.fillArtifactInRegion,
             .info("OCR detected likely fill artifacts within a redacted region on page 7 — no readable text recovered"),
             [6], nil, false),
            (.textOutsideRegionsOnly, .pass, nil, nil, false),
            (.clean, .pass, nil, nil, false),
        ]
        var outcomes: [(page: Int, bucket: Bucket)] = steps.enumerated().map { ($0.offset + 1, $0.element.top) }
        let terms = [3: ["CONFIDENTIAL"], 4: ["INTERNAL"]]
        for step in steps {
            let r = fold(outcomes, mode: .secureRasterization, terms: terms)
            #expect(r.status == step.status, "\(step.top) is next; got \(r.status)")
            #expect(message(r.status) == message(step.status), "\(step.top): got \(message(r.status))")
            #expect(r.pages == step.pages, "\(step.top): got \(String(describing: r.pages))")
            #expect(r.terms == step.terms, "\(step.top): got \(String(describing: r.terms))")
            #expect(r.couldNotVerify == step.mark, "\(step.top): the could-not-verify mark")
            #expect(r.copy?.detail == (step.top == .textOutsideRegionsOnly ? VerificationEngine.layer2OutsideTextDetail : nil),
                    "\(step.top): got \(r.copy?.detail ?? "no detail")")
            outcomes.removeAll { $0.bucket == step.top }
        }
        #expect(outcomes.isEmpty, "every result had its step")
    }

    /// Pages carrying only the page's own un-redacted content (no term
    /// match) fold to PASS with one detail sentence on BOTH document modes:
    /// the check read every page and reports nothing. The detail string is
    /// byte-exact so any wording drift reads red here; the short line stays
    /// the generic PASS line; no page chips (there is nothing to visit).
    @Test("outside-text-only pages fold to PASS with the detail sentence, byte-exact, on both modes")
    func textOutsideOnly_passWithDetailByteExact() {
        for mode in [PipelineMode.secureRasterization, .searchableRedaction] {
            let r = fold([
                (1, .textOutsideRegionsOnly),
                (2, .textOutsideRegionsOnly),
                (3, .textOutsideRegionsOnly),
            ], mode: mode, hasRegions: true)
            #expect(r.status == .pass, "\(mode): got \(r.status)")
            #expect(r.copy?.short == "No issues found.", "\(mode): the short line is the generic PASS line")
            #expect(r.copy?.detail ==
                "OCR read every page; content outside every redacted region is the page's own and is not reported.",
                "\(mode): the detail must render byte-exact — got \(r.copy?.detail ?? "nil")")
            #expect(r.pages == nil)
            #expect(r.terms == nil)
            #expect(!r.couldNotVerify)
        }
    }

    /// The term-outside arm: ATTENTION on BOTH page modes with a byte-exact,
    /// content-free message; it outranks the unmappable WARN on a
    /// multi-signal document (single-outcome fold, as a FAIL masks every
    /// lower arm); the review terms are the union of the per-page texts in
    /// page order, deduplicated; the page list is sorted and 0-based.
    @Test("term-outside pages fold to ATTENTION with review terms; attention outranks the unmappable WARN; review terms deduped in page order")
    func termOutside_foldsToAttentionWithReviewTerms() {
        for mode in [PipelineMode.secureRasterization, .searchableRedaction] {
            let r = fold([
                (3, .sensitiveTermOutsideRegions),
                (2, .unmappable),
                (1, .sensitiveTermOutsideRegions),
                (4, .textOutsideRegionsOnly),
            ], mode: mode, hasRegions: true,
               terms: [3: ["CONFIDENTIAL", "INTERNAL"], 1: ["INTERNAL"]])
            #expect(r.status.isAttention, "\(mode): got \(r.status)")
            #expect(message(r.status) ==
                "Text matching your redactions is still readable on 2 pages: 1, 3 — read by OCR outside every redacted region",
                "\(mode): the attention message must render byte-exact — got \(message(r.status))")
            #expect(!message(r.status).contains("CONFIDENTIAL") && !message(r.status).contains("INTERNAL"),
                    "the message never echoes a term")
            #expect(r.pages == [0, 2], "\(mode): 0-based, sorted, term-outside pages only")
            #expect(r.terms == ["INTERNAL", "CONFIDENTIAL"], "\(mode): page order, deduplicated")
        }

        // A single page, the singular phrase; the arm does not key on
        // documentHasRegions — the term came from an applied region even
        // when THIS page carries none.
        let single = fold([(2, .sensitiveTermOutsideRegions)],
                          mode: .secureRasterization, hasRegions: false,
                          terms: [2: ["CONFIDENTIAL"]])
        #expect(single.status.isAttention, "got \(single.status)")
        #expect(message(single.status) ==
            "Text matching your redactions is still readable on page 2 — read by OCR outside every redacted region")
        #expect(single.pages == [1])
        #expect(single.terms == ["CONFIDENTIAL"])

        // No term texts supplied (fold-only caller): still ATTENTION, terms nil
        // so the results row falls back to the layer's own description.
        let bare = fold([(1, .sensitiveTermOutsideRegions)], mode: .secureRasterization)
        #expect(bare.status.isAttention, "got \(bare.status)")
        #expect(bare.terms == nil)
    }

    @Test("multi-signal document folds to the unmappable WARN over the fill note")
    func multiSignal_unmappableWins() {
        let r = fold([
            (1, .fillArtifactInRegion),
            (2, .unmappable),
        ], mode: .secureRasterization)
        #expect(r.status.isWarn, "got \(r.status)")
        #expect(message(r.status).contains("could not be mapped to page space"))
        #expect(r.pages == [1])
    }

    /// A page whose OCR could not run is never folded into a note: beside a
    /// fill note or an outside-text note (either mode) the layer WARNs with
    /// the could-not-verify flag and references the unchecked page.
    @Test("the unchecked arm outranks the note arms, with the could-not-verify flag")
    func unchecked_aboveNotes() {
        let fill = fold([(1, .fillArtifactInRegion), (2, .unchecked)])
        #expect(fill.status.isWarn && fill.couldNotVerify, "fill note + unchecked — got \(fill.status)")
        #expect(message(fill.status).contains("OCR could not be run"))
        #expect(fill.pages == [1])

        for mode in [PipelineMode.searchableRedaction, .secureRasterization] {
            let outside = fold([(1, .textOutsideRegionsOnly), (2, .unchecked)], mode: mode)
            #expect(outside.status.isWarn && outside.couldNotVerify,
                    "\(mode): outside-text note + unchecked — got \(outside.status)")
            #expect(message(outside.status).contains("OCR could not be run"))
            #expect(outside.pages == [1])
        }
    }

    /// A Searchable page's in-region WARN on one page never hides a redacted
    /// term readable outside every region on another: ATTENTION with the term.
    @Test("term-outside ATTENTION outranks the Searchable in-region WARN")
    func attention_aboveSearchableInRegionWarn() {
        let r = fold([(1, .textInRegionSearchable), (2, .sensitiveTermOutsideRegions)],
                     mode: .searchableRedaction, terms: [2: ["SYNTH-TERM"]])
        #expect(r.status.isAttention, "got \(r.status)")
        #expect(r.terms == ["SYNTH-TERM"])
        #expect(r.pages == [1])
        #expect(!r.couldNotVerify)
    }

    /// The verdict is independent of outcome order (the task group completes
    /// pages in any order) and page lists stay sorted in messages.
    @Test("verdict independent of outcome order; page lists sorted")
    func orderIndependence() {
        let r = fold([
            (3, .fillArtifactInRegion),
            (1, .fillArtifactInRegion),
            (2, .fillArtifactInRegion),
        ], mode: .secureRasterization)
        #expect(r.status.isInfo, "got \(r.status)")
        #expect(message(r.status).contains("3 pages: 1, 2, 3"))
        #expect(r.pages == [0, 1, 2])
    }

    /// The signal→bucket mapping matrix. `.sensitiveTermOutsideRegions` keeps
    /// its own bucket on BOTH page modes (the attention arm), the generic
    /// outside-text signal folds generic, and in-region signals keep their
    /// mode-keyed buckets. Red→green pinned against the earlier engine, which
    /// folded the term-outside signal into the generic outside bucket.
    @Test("signal→bucket mapping: term-outside keeps its own bucket on both modes; in-region stays mode-keyed")
    func pageBucketMapping() {
        typealias Finding = VerificationEngine.PageOCRFinding
        func bucket(_ f: Finding, _ m: PipelineMode) -> Bucket {
            VerificationEngine.pageBucket(for: f, effectiveMode: m)
        }
        for mode in [PipelineMode.secureRasterization, .searchableRedaction] {
            #expect(bucket(.sensitiveTermInRegion, mode) == .sensitiveTermInRegion)
            #expect(bucket(.fillArtifactInRegion, mode) == .fillArtifactInRegion)
            #expect(bucket(.sensitiveTermOutsideRegions, mode) == .sensitiveTermOutsideRegions,
                    "the term-outside signal keeps its own bucket on \(mode)")
            #expect(bucket(.textOutsideRegionsOnly, mode) == .textOutsideRegionsOnly)
            #expect(bucket(Finding.none, mode) == .clean)
        }
        #expect(bucket(.textInRegion, .secureRasterization) == .textInRegionSecureRaster)
        #expect(bucket(.textInRegion, .searchableRedaction) == .textInRegionSearchable)
        #expect(bucket(.textInRegionAndSensitiveTermOutsideRegions, .secureRasterization) == .textInRegionSecureRaster)
        #expect(bucket(.textInRegionAndSensitiveTermOutsideRegions, .searchableRedaction) == .sensitiveTermOutsideRegions)
        #expect(bucket(.textInRegionAndSensitiveTermFragmentBesideRegion, .secureRasterization) == .textInRegionSecureRaster)
        #expect(bucket(.textInRegionAndSensitiveTermFragmentBesideRegion, .searchableRedaction) == .sensitiveTermFragmentBesideRegion)
    }

    /// Secure-raster mode's outside-text arm: PASS with the detail when the
    /// document had regions, a bare PASS when it had none (the raster's own
    /// content; nothing was checked against).
    @Test("secure-raster outside-text arm keys on documentHasRegions for its detail")
    func secureRasterOutsideText() {
        let detailed = fold([(1, .textOutsideRegionsOnly)],
                            mode: .secureRasterization, hasRegions: true)
        #expect(detailed.status == .pass, "got \(detailed.status)")
        #expect(detailed.copy?.detail == VerificationEngine.layer2OutsideTextDetail)

        let clean = fold([(1, .textOutsideRegionsOnly)],
                         mode: .secureRasterization, hasRegions: false)
        #expect(clean.status == .pass, "got \(clean.status)")
        #expect(clean.copy == nil)
        #expect(clean.pages == nil)
    }

    /// The fill-artifact note keeps its INFO tier beside the folded arm: it
    /// says something (Vision read tokens out of the fill itself).
    @Test("the fill-artifact note stays INFO and outranks the folded outside-text PASS")
    func fillNoteStaysInfo() {
        let r = fold([(1, .fillArtifactInRegion), (2, .textOutsideRegionsOnly)], mode: .secureRasterization)
        #expect(r.status.isInfo, "got \(r.status)")
        #expect(message(r.status).contains("no readable text recovered"))
        #expect(r.pages == [0])
        #expect(r.copy == nil)
    }
}
