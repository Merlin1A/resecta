import Foundation
import PDFKit
import Vision
import ImageIO
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// Layer 2 (OCR on Output), the sweep half: the per-page OCR pass on the dedicated
// Vision queue, the bounded task group over the document's pages, the per-page bucket
// and the cross-page fold into the layer's verdict. Moved whole from
// VerificationEngine.swift; no line inside a moved body changes.

extension VerificationEngine {

    /// Per-word normalized boxes for a recognized line (`.byWords` +
    /// `boundingBox(for:)`).
    /// Returns `[]` when no word box is obtainable — the caller then falls back
    /// to the conservative line-level box.
    private static func wordBoxes(from candidate: VNRecognizedText) -> [CGRect] {
        let text = candidate.string
        let ns = text as NSString
        var boxes: [CGRect] = []
        ns.enumerateSubstrings(
            in: NSRange(location: 0, length: ns.length), options: .byWords
        ) { _, wordNSRange, _, _ in
            guard let range = Range(wordNSRange, in: text),
                  let boxObs = try? candidate.boundingBox(for: range) else { return }
            boxes.append(boxObs.boundingBox)
        }
        return boxes
    }

    /// Which Layer-2 page list a page's OCR outcome folds into. The
    /// bounded task group returns one of these per page; the fold then builds the
    /// SORTED page lists the priority verdict reads. `.clean` contributes to no
    /// list (images OCR'd, nothing to report).
    enum PageOCRBucket: Sendable, Equatable {
        case sensitiveTermInRegion
        // Split per page mode: a readable in-region hit on a rasterized page is
        // a leak regardless of term match (the region holds no readable text by
        // construction), even when the DOCUMENT ran in Searchable mode
        // and only this page fell back to rasterization. The fold FAILs the
        // secure-raster list and keeps the Searchable list on the existing WARN.
        case textInRegionSecureRaster
        case textInRegionSearchable
        // A sensitive term readable OUTSIDE every region (the classifier's
        // `.sensitiveTermOutsideRegions`) on either page mode: the fold
        // reports ATTENTION with the term texts — see `foldLayer2PageOutcomes`.
        case sensitiveTermOutsideRegions
        // A fragment of a sensitive term read at a box's edge (the
        // classifier's `.sensitiveTermFragmentBesideRegion`): ATTENTION with
        // the term texts, below the whole-term arm.
        case sensitiveTermFragmentBesideRegion
        case fillArtifactInRegion
        case textOutsideRegionsOnly
        case unmappable
        case unchecked
        case clean
    }

    /// One page's folded Layer-2 outcome. A named tuple type so the task group's
    /// `of:` argument and the accumulator stay unambiguous.
    typealias PageOutcome = (page: Int, bucket: PageOCRBucket)

    /// One page's Layer-2 result as it leaves the OCR task group: the folded
    /// outcome plus, for a `.sensitiveTermOutsideRegions` page, the matched
    /// term texts the results row names (empty for every other bucket).
    struct PageOCRResult: Sendable {
        let outcome: PageOutcome
        let reviewTermTexts: [String]

        init(_ page: Int, _ bucket: PageOCRBucket, reviewTermTexts: [String] = []) {
            self.outcome = (page, bucket)
            self.reviewTermTexts = reviewTermTexts
        }
    }

    /// One page's already-downsampled OCR inputs, captured by value
    /// so the bounded task group OCRs pages concurrently without sharing the
    /// `PDFDocument`. `@unchecked Sendable`: `CGImage` is an immutable Core
    /// Graphics value and `RedactionRegion` is already Sendable; the wrapper makes
    /// the by-value hand-off explicit (house pattern — SendablePDFPage /
    /// PDFPageData).
    private struct PageOCRWork: @unchecked Sendable {
        let page: Int                       // 1-based, for messages
        let images: [CGImage]               // already downsampled to the OCR cap
        let coordinatesTrusted: Bool
        let pageRegions: [RedactionRegion]
        // The mode THIS page was actually produced in. On a Searchable-mode run
        // the coordinator records fallback-rasterized pages as
        // .secureRasterization in perPageModes; Layer 2 is the only layer that
        // can see pixels on those pages, so its verdict must follow the page's
        // mode, not the document's.
        let effectiveMode: PipelineMode
    }

    /// The verifier's one Vision seam. `VNImageRequestHandler
    /// .perform()` is synchronous and dispatches internally onto a
    /// capacity-controlled Vision queue; called from cooperative-pool threads
    /// (the Layer-2 task group below) it BLOCKS those threads inside Vision's
    /// sync gate. Stack several concurrent `runLayer2OCR` callers (e.g. a
    /// parallel test suite) and the pool exhausts — the process deadlocks
    /// (reproduced 3× solo on the iOS 26.4 sim, identical stacks:
    /// VNControlledCapacityTasksQueue sync-dispatch). Routing every verifier
    /// perform through ONE serial, off-pool queue frees the cooperative threads
    /// (they await a continuation instead of blocking) and Vision sees at most
    /// one verifier request at a time. Page extraction and classification still
    /// overlap under the task group; Vision parallelizes internally within a
    /// request. The queue declares NO QoS of its own: each block runs at the
    /// submitting task's propagated QoS, matching the pre-queue semantics where
    /// perform() ran on the caller's thread — an explicit elevation here would
    /// preempt sibling default-QoS work under load.
    private static let visionPerformQueue = DispatchQueue(
        label: "com.resecta.RedactionEngine.verification.layer2-vision")

    /// CGImage hand-off into the Vision-queue closure (house pattern —
    /// `PageOCRWork`): an immutable Core Graphics value crossing an explicit
    /// by-value boundary.
    private struct Layer2ImageBox: @unchecked Sendable { let image: CGImage }

    /// Guard seam for the Vision perform error path (no fixture
    /// can make `VNImageRequestHandler.perform` throw deterministically).
    /// Production-inert: nil outside tests. Task-local: a test binds it for
    /// its own task tree, and the read below happens on the calling task
    /// before the hop to the Vision queue. While bound, an image the closure
    /// flags takes the same nil return the real perform error takes.
    @TaskLocal static var onLayer2OCRSimulateError: (@Sendable (CGImage) -> Bool)?

    /// Guard seam for a recognition pass that performs without error and
    /// returns no result object (no fixture can make Vision do so on
    /// demand). Production-inert: nil outside tests. Task-local, read on the
    /// calling task before the hop to the Vision queue, as the seam above.
    /// While bound, an image the closure flags reads as having no result
    /// object. Read by this check.
    @TaskLocal static var onRecognitionSimulateNoResults: (@Sendable (CGImage) -> Bool)?

    /// One image's Layer-2 OCR pass on the dedicated Vision queue: build the
    /// frozen `verificationLayer2` request, perform it, and map the observations
    /// to `OCRHit`s (Sendable) before resuming the awaiting task. A perform
    /// error returns nil — "could not check" — which the caller folds into the
    /// page's `.unchecked` WARN; it must never read as "checked, found nothing"
    /// (the prior [] return made an OCR error indistinguishable from a clean
    /// page and contributed to PASS). A perform that returns no result
    /// object is the same: nil, never an empty page.
    private static func layer2OCRHits(in image: CGImage) async -> [OCRHit]? {
        if let simulateError = onLayer2OCRSimulateError, simulateError(image) {
            return nil
        }
        let noResults = onRecognitionSimulateNoResults?(image) ?? false
        let boxed = Layer2ImageBox(image: image)
        return await withCheckedContinuation { continuation in
            visionPerformQueue.async {
                let request = OCRConfiguration.verificationLayer2.makeRequest()
                let handler = VNImageRequestHandler(cgImage: boxed.image)
                do {
                    try handler.perform([request])
                } catch {  // LegalPhrases:safe — OCR error handling, not a promise
                    continuation.resume(returning: nil)
                    return
                }
                guard !noResults, let observations = request.results else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: observations.compactMap { obs in
                    guard obs.confidence >= Self.ocrConfidenceThreshold else { return nil }
                    let candidate = obs.topCandidates(1).first
                    return OCRHit(
                        box: obs.boundingBox,
                        wordBoxes: candidate.map(Self.wordBoxes(from:)) ?? [],
                        text: candidate?.string,
                        confidence: obs.confidence
                    )
                })
            }
        }
    }

    /// Maps one page's classifier finding to its fold bucket. Static seam so  // LegalPhrases:safe (identifier)
    /// the mapping matrix is unit-testable without Vision
    /// (`Layer2FoldOrderTests`); `classifyPageImages` is its only caller.
    static func pageBucket(
        for finding: PageOCRFinding, effectiveMode: PipelineMode  // LegalPhrases:safe (identifier)
    ) -> PageOCRBucket {
        switch finding {  // LegalPhrases:safe (identifier)
        case .sensitiveTermInRegion:
            return .sensitiveTermInRegion   // fail outranks every other case
        case .textInRegion:
            // Bucketed by the PAGE's mode: a rasterized page's region holds
            // no readable text by construction, so an in-region hit there is
            // a leak (folds to FAIL) even when the document mode is
            // Searchable and only this page fell back.
            return effectiveMode == .secureRasterization
                ? .textInRegionSecureRaster : .textInRegionSearchable
        case .textInRegionAndSensitiveTermOutsideRegions:
            // Both signals on one page: a rasterized page's in-region text
            // is the leak (FAIL); on a Searchable page the redacted term
            // readable outside every region (ATTENTION) outranks the
            // in-region WARN.
            return effectiveMode == .secureRasterization
                ? .textInRegionSecureRaster : .sensitiveTermOutsideRegions
        case .textInRegionAndSensitiveTermFragmentBesideRegion:
            // The same pair with a fragment beside a box: the rasterized
            // page's in-region text is the leak (FAIL); on a Searchable page
            // the fragment's ATTENTION outranks the in-region WARN.
            return effectiveMode == .secureRasterization
                ? .textInRegionSecureRaster : .sensitiveTermFragmentBesideRegion
        case .fillArtifactInRegion:
            // Vision hallucinated tokens out of the solid fill itself — no
            // readable ink (full-RGB fill-consistent on the in-region portion).
            // The classification applies on BOTH page modes: a painted fill
            // bar is the same pixels either way, so a proven fill artifact
            // folds to the informational note regardless of the page's mode.
            // A non-proven in-region hit on a Searchable page keeps the
            // textInRegion WARN path above.
            return .fillArtifactInRegion
        case .sensitiveTermOutsideRegions:
            // A term the user redacted is still readable outside every
            // region — the redaction itself is intact, but an un-redacted
            // occurrence survives (one the user did not select or detection
            // missed). Its own bucket on BOTH page modes: the fold reports
            // ATTENTION with the term texts, the tier Layer 3 and the Search
            // Re-check give the same condition (a rasterized page has no
            // text layer for them to read, so Layer 2 is the only layer that
            // can see it there). In-region survivors still FAIL above.
            return .sensitiveTermOutsideRegions
        case .sensitiveTermFragmentBesideRegion:
            // The start or the end of a redacted term read right beside a
            // box, on either page mode: the shape a box short of its glyphs
            // leaves. ATTENTION with the term texts; the geometric FAIL for
            // the same box is the Search Re-check's coverage check.
            return .sensitiveTermFragmentBesideRegion
        case .textOutsideRegionsOnly:
            return .textOutsideRegionsOnly
        case .none:
            return .clean
        }
    }

    /// OCR every (already-downsampled) image on one page and fold the
    /// result into a single Layer-2 bucket. No PDFKit — so the bounded task group
    /// runs pages concurrently. Mirrors the per-page body of the original
    /// sequential loop exactly; only the dispatch shape changed. The Vision
    /// perform itself hops to the serial `visionPerformQueue` (see
    /// `layer2OCRHits`) so no cooperative-pool thread blocks inside Vision.
    private static func classifyPageImages(
        _ work: PageOCRWork,
        sensitiveTerms: [SensitiveTerm]
    ) async throws -> PageOCRResult {
        // Run OCR on EVERY image with the FROZEN verificationLayer2 preset
        // (.fast, no language correction) at the moderate confidence threshold
        // — 0.50 reduces bitmap-artifact noise while detecting
        // leaked text; Layers 1 and 3 give independent coverage. Later OCR
        // tuning work must not retune the verifier. An OCR error on ANY of the
        // page's images means the page was not fully checked — fold it into the
        // `.unchecked` WARN rather than letting the missing image read as clean.
        var hits: [OCRHit] = []
        for pageImage in work.images {
            try Task.checkCancellation()
            guard let imageHits = await Self.layer2OCRHits(in: pageImage) else {
                return PageOCRResult(work.page, .unchecked)
            }
            hits.append(contentsOf: imageHits)
        }

        if work.coordinatesTrusted {
            // Part A: enrich the hits with in-region-portion, full-RGB fill samples so the
            // classifier can tell a fill artifact (Vision reading tokens off the
            // SOLID bar) from readable in-region ink. coordinatesTrusted ⇒ a single
            // full-page image, so sample that one image.
            let enriched = work.images.first.map {
                Self.enrichWithFillSamples(hits, image: $0, regions: work.pageRegions)
            } ?? hits
            let classification = Self.classifyPageOCR(
                hits: enriched, pageRegions: work.pageRegions, sensitiveTerms: sensitiveTerms)
            // Only a term-outside page carries term texts, read from the
            // SAME hits, regions and terms the classifier saw, so the names
            // the results row shows are exactly the matches behind the
            // verdict.
            let bucket = Self.pageBucket(for: classification, effectiveMode: work.effectiveMode)
            let reviewTermTexts: [String] = switch bucket {
            case .sensitiveTermOutsideRegions:
                Self.outsideRegionTermTexts(
                    hits: enriched, pageRegions: work.pageRegions, sensitiveTerms: sensitiveTerms)
            case .sensitiveTermFragmentBesideRegion:
                Self.fragmentTermTexts(
                    hits: enriched, pageRegions: work.pageRegions, sensitiveTerms: sensitiveTerms)
            default: []
            }
            return PageOCRResult(work.page, bucket, reviewTermTexts: reviewTermTexts)
        } else if !work.pageRegions.isEmpty,
                  hits.contains(where: { !($0.text ?? "").isEmpty }) {
            // Unmappable coordinates with a redaction region present: text might
            // sit inside a region but cannot be confirmed. Conservative WARN
            // (C-B contract: never identity-map unmappable observations).
            return PageOCRResult(work.page, .unmappable)
        } else if work.effectiveMode == .searchableRedaction,
                  hits.contains(where: { !($0.text ?? "").isEmpty }) {
            // No regions to violate — selectable text on a Searchable page is
            // expected; keep the INFO continuity.
            return PageOCRResult(work.page, .textOutsideRegionsOnly)
        }
        return PageOCRResult(work.page, .clean)
    }

    /// Returns (status, affectedPages, reviewTermTexts, couldNotVerify, copy,
    /// reviewIsFragment): the winning fold
    /// bucket's page list, 0-based for the UI's tappable page chips (the
    /// message text keeps its 1-based numbering), the display-only term
    /// texts behind an `.attention` verdict (nil for every other status —
    /// Layer 3's shape), the could-not-verify flag, and the layer's own copy
    /// for a PASS that read something and reports nothing (the outside-text
    /// detail). A clean PASS carries nil for all three.
    func runLayer2OCR(
        _ doc: PDFDocument,
        pipelineMode: PipelineMode,
        regions: [Int: [RedactionRegion]],
        sensitiveTerms: [SensitiveTerm],
        perPageModes: [PipelineMode],
        notLookedFor: WordsNotLookedFor = WordsNotLookedFor()
    ) async throws -> (VerificationStatus, [Int]?, [String]?, Bool, LayerCopy?, Bool, String?, [Int]?) {
        // Entry-level cooperative cancellation, plus a
        // per-page check inside the OCR loop. A 50-page OCR pass that does
        // not check until layer return would exceed the 50 ms p95
        // cancel→surrender budget by ~180×.
        try Task.checkCancellation()

        // Does ANY page carry a redaction region? The out-of-region fold below
        // uses this to tell a rasterized document that HAD regions (surviving
        // out-of-region content is a PASS with the detail) from one with none
        // (the raster's own content → a bare PASS).
        let documentHasRegions = regions.values.contains { !$0.isEmpty }

        // The per-page OCR pass (extract → downsample → Vision →
        // classify) is the layer's dominant cost. Page extraction stays on this
        // task — PDFKit reads are kept single-threaded, since the parallel base
        // batch already gives each layer its own PDFDocument instance —
        // while the expensive Vision OCR runs in a width-bounded task group. Each
        // result carries its 1-based page number and folds into the same priority
        // buckets the sequential loop produced; the page lists are SORTED before
        // they reach any message, so the verdict is independent of completion
        // order. Pages are processed in chunks of `ocrParallelism` so at most that
        // many pages' images are resident at once (memory stays bounded on large
        // scanned documents — the whole point of this entry).
        let pageCount = doc.pageCount
        var pageOutcomes: [PageOutcome] = []
        pageOutcomes.reserveCapacity(pageCount)
        // Term texts behind each `.sensitiveTermOutsideRegions` page, keyed
        // by 1-based page; read only by the fold's ATTENTION arm.
        var reviewTermsByPage: [Int: [String]] = [:]

        var pageIndex = 0
        while pageIndex < pageCount {
            try Task.checkCancellation()
            let chunkEnd = min(pageIndex + Self.ocrParallelism, pageCount)

            // Phase 1 — sequential extraction on this task. A page with no
            // extractable image is bucketed `.unchecked` here and never enters the
            // OCR group. A page PDFKit cannot open (or with no CGPDFPage
            // backing) is bucketed `.unchecked` too — it was never OCR-checked,
            // and the prior silent `continue` let it read as clean.
            var chunkWork: [PageOCRWork] = []
            for i in pageIndex..<chunkEnd {
                try Task.checkCancellation()
                guard let page = doc.page(at: i),
                      let cgPage = page.pageRef else {
                    pageOutcomes.append((i + 1, .unchecked))
                    continue
                }

                // Gather ALL embedded JPEG/JPEG2000 images on the page
                // (was: the first only — additional images went unverified).
                // Any image whose bounded decode produced no CGImage
                // (over-cap or corrupt data) means this page was not fully
                // checked — `.unchecked`, mirroring the OCR-error path in
                // `classifyPageImages`.
                let extraction = Self.extractPageImages(from: cgPage)
                guard extraction.failedDecodeCount == 0 else {
                    pageOutcomes.append((i + 1, .unchecked))
                    continue
                }
                var images = extraction.images

                // Identity contract (C-B binding): Vision's
                // normalized observation coordinates equal page-normalized
                // coordinates ONLY for a single full-page image. With multiple
                // image XObjects, per-image Vision space does not map to page space.
                var coordinatesTrusted = images.count == 1

                if images.isEmpty {
                    // Non-JPEG pages (CCITT / JBIG2 / Flate /
                    // inline-only XObjects) get a PDFPage.thumbnail fallback before
                    // joining uncheckedPages. Request the DISPLAYED (effective)
                    // aspect — dims swapped for 90°/270° rotation — and trust the
                    // observation coordinates only when the returned render is
                    // unpadded at that aspect; a letterboxed thumbnail shifts
                    // Vision-normalized coords off page-normalized space.
                    let raw = page.bounds(for: .cropBox).size
                    let r = ((page.rotation % 360) + 360) % 360
                    let displayedSize = (r == 90 || r == 270)
                        ? CGSize(width: raw.height, height: raw.width) : raw
                    #if canImport(UIKit)
                    if displayedSize.width > 0, displayedSize.height > 0,
                       let thumb = page.thumbnail(of: displayedSize, for: .cropBox).cgImage {
                        images = [thumb]
                        coordinatesTrusted = Self.aspectMatches(
                            CGSize(width: thumb.width, height: thumb.height),
                            displayedSize)
                    }
                    #else
                    // macOS tooling destination: thumbnail returns NSImage.
                    if displayedSize.width > 0, displayedSize.height > 0,
                       let thumb = page.thumbnail(of: displayedSize, for: .cropBox)
                        .cgImage(forProposedRect: nil, context: nil, hints: nil) {
                        images = [thumb]
                        coordinatesTrusted = Self.aspectMatches(
                            CGSize(width: thumb.width, height: thumb.height),
                            displayedSize)
                    }
                    #endif
                }

                guard !images.isEmpty else {
                    pageOutcomes.append((i + 1, .unchecked))
                    continue
                }

                // Downsample to the OCR pixel cap before Vision. The
                // normalized observation coordinates are scale-invariant, so the
                // identity contract above is unaffected by the resize.
                let ocrImages = images.map(Self.downsampleForOCR)

                // Scope against the SAME region set the fill path used.
                let pageRegions = Self.layer2RegionSnapshot(regions[i] ?? [])
                chunkWork.append(PageOCRWork(
                    page: i + 1,
                    images: ocrImages,
                    coordinatesTrusted: coordinatesTrusted,
                    pageRegions: pageRegions,
                    effectiveMode: i < perPageModes.count ? perPageModes[i] : pipelineMode))
            }

            // Phase 2 — bounded-concurrent OCR + classify (width ≤ ocrParallelism).
            if !chunkWork.isEmpty {
                let chunkResults = try await withThrowingTaskGroup(
                    of: PageOCRResult.self
                ) { group in
                    for work in chunkWork {
                        group.addTask {
                            // Per-page cooperative cancellation inside the
                            // group body — the discipline the sequential loop kept
                            // at the top of each iteration now lives here.
                            try Task.checkCancellation()
                            return try await Self.classifyPageImages(
                                work,
                                sensitiveTerms: sensitiveTerms)
                        }
                    }
                    var acc: [PageOCRResult] = []
                    for try await result in group { acc.append(result) }
                    return acc
                }
                for result in chunkResults {
                    pageOutcomes.append(result.outcome)
                    if !result.reviewTermTexts.isEmpty {
                        reviewTermsByPage[result.outcome.page] = result.reviewTermTexts
                    }
                }
            }

            pageIndex = chunkEnd
        }

        return Self.foldLayer2PageOutcomes(
            pageOutcomes,
            pipelineMode: pipelineMode,
            documentHasRegions: documentHasRegions,
            reviewTermsByPage: reviewTermsByPage,
            notLookedFor: notLookedFor)
    }

    /// The outside-text PASS detail: pages carrying only their own content
    /// outside every region were read and are not reported (both modes).
    static let layer2OutsideTextDetail =
        "OCR read every page; content outside every redacted region is the page's own and is not reported."

    /// Cross-page fold: collapses the per-page Layer-2 buckets into the layer's
    /// single (status, pageReferences, reviewTermTexts, couldNotVerify, copy)
    /// verdict — the fourth element is true for the two WARN arms that say
    /// the check did not fully run (unmappable coordinates, unchecked
    /// pages) and false for every note; the fifth is the layer's own copy
    /// for the outside-text PASS and nil for every other arm. `static` and
    /// OCR-free so arm precedence has a direct unit test
    /// (`Layer2FoldOrderTests`); `runLayer2OCR` feeds it the real buckets.
    /// `reviewTermsByPage` (1-based) carries the term texts behind each
    /// `.sensitiveTermOutsideRegions` page and is read only by the ATTENTION
    /// arm; every other arm returns nil for the third element. The sixth
    /// element is true for the fragment arm alone (`LayerResult
    /// .reviewIsFragment`): the results row picks its sentence by it. The
    /// seventh and eighth carry, beside an issue, the pages the check could
    /// not map or run (`CheckRowComposition`); nil otherwise.
    static func foldLayer2PageOutcomes(
        _ pageOutcomes: [PageOutcome],
        pipelineMode: PipelineMode,
        documentHasRegions: Bool,
        reviewTermsByPage: [Int: [String]] = [:],
        notLookedFor: WordsNotLookedFor = WordsNotLookedFor()
    ) -> (VerificationStatus, [Int]?, [String]?, Bool, LayerCopy?, Bool, String?, [Int]?) {
        // Fold the per-page buckets into the per-bucket page lists, SORTED
        // ascending so the message text is byte-identical regardless of OCR
        // completion order (the sequential loop appended in page order; the
        // sort restores that invariant under the task group). The
        // identity contract: pages whose OCR images cannot be
        // coordinate-mapped to page space are surfaced as a conservative WARN,
        // never identity-mapped.
        func pages(in bucket: PageOCRBucket) -> [Int] {
            pageOutcomes.filter { $0.bucket == bucket }.map(\.page).sorted()
        }
        let pagesWithSensitiveTermInRegion = pages(in: .sensitiveTermInRegion)
        let pagesWithTextInRegionSecureRaster = pages(in: .textInRegionSecureRaster)
        let pagesWithTextInRegionSearchable = pages(in: .textInRegionSearchable)
        let pagesWithSensitiveTermOutsideRegions = pages(in: .sensitiveTermOutsideRegions)
        let pagesWithSensitiveTermFragmentBesideRegion = pages(in: .sensitiveTermFragmentBesideRegion)
        let pagesWithFillArtifactInRegion = pages(in: .fillArtifactInRegion)
        let pagesWithTextOutsideRegionsOnly = pages(in: .textOutsideRegionsOnly)
        let pagesWithUnmappableImages = pages(in: .unmappable)
        let uncheckedPages = pages(in: .unchecked)

        // The could-not-verify conditions, in order: pages whose OCR
        // coordinates could not be mapped (multi-image or padded thumbnail),
        // then pages whose OCR could not run, then covered words this check's
        // reading does not return, which names no page. The fold has every
        // page, so every issue carries them.
        var conditions: [UnverifiedCondition] = []
        if !pagesWithUnmappableImages.isEmpty {
            let list = pagesWithUnmappableImages.map(String.init).joined(separator: ", ")
            conditions.append(UnverifiedCondition(
                sentence: "OCR coordinates could not be mapped to page space on \(pagePhrase(pagesWithUnmappableImages, list: list)) — text could not be confirmed inside or outside a redacted region",
                pages: pagesWithUnmappableImages.map { $0 - 1 }))
        }
        if !uncheckedPages.isEmpty {
            conditions.append(UnverifiedCondition(
                sentence: "OCR could not be run on \(pageCountPhrase(uncheckedPages.count))",
                pages: uncheckedPages.map { $0 - 1 }))
        }
        if !notLookedFor.covered.isEmpty {
            conditions.append(UnverifiedCondition(sentence: WordsNotLookedForCopy.covered, pages: []))
        }
        // The in-region text warning on a Searchable page: joined after the
        // conditions, beside an issue or alone.
        var inRegion: [CheckWarning] = []
        if !pagesWithTextInRegionSearchable.isEmpty {
            let list = pagesWithTextInRegionSearchable.map(String.init).joined(separator: ", ")
            inRegion.append(CheckWarning(
                sentence: "OCR detected text within a redacted region on \(pagePhrase(pagesWithTextInRegionSearchable, list: list))",
                pages: pagesWithTextInRegionSearchable.map { $0 - 1 }))
        }
        func found(
            _ status: VerificationStatus, _ onePagesBased: [Int], terms: [String]? = nil, fragment: Bool = false
        ) -> (VerificationStatus, [Int]?, [String]?, Bool, LayerCopy?, Bool, String?, [Int]?) {
            let row = CheckRowComposition.compose(
                issue: (status, onePagesBased.map { $0 - 1 }), conditions: conditions, warnings: inRegion)
                ?? CheckRow(status: status, pages: onePagesBased.map { $0 - 1 }, couldNotVerify: false)
            return (row.status, row.pages, terms, false, nil, fragment, row.partSentence, row.partPages)
        }

        // Page numbers only, never document content, in any message.
        // Priority fold: FAIL (term in region) > FAIL (text in region on a
        // rasterized page) > ATTENTION (a redacted term readable outside
        // every region) > WARN (text in region on a Searchable page) > WARN
        // (unmappable) > WARN (unchecked) > INFO (Part A fill artifact in
        // region) > PASS with the outside-text detail > PASS. The layer
        // reports its single most specific outcome. ATTENTION sits above the
        // whole WARN tier because the report aggregate ranks attention above
        // warn (`aggregateStatus`): a document carrying both a term-outside
        // page and any warning page reports the attention, exactly as a FAIL
        // page masks every lower arm. The could-not-verify conditions
        // (unmappable, unchecked, words not looked for) ride beside every
        // issue, the in-region text warning joined after them, and below the
        // issues lead the row
        // — a note beside a page whose check did not run would read as a
        // pass in the aggregate and drop the could-not-verify flag. The fill
        // note stays ahead of the outside-text PASS (it says something).
        if !pagesWithSensitiveTermInRegion.isEmpty {
            let list = pagesWithSensitiveTermInRegion.map(String.init).joined(separator: ", ")
            // An OCR hit inside a redacted region means readable text inside the
            // black box — a leak in EITHER mode. Region scoping already
            // excludes Searchable Redaction's expected surviving text.
            return found(.fail("Sensitive text detected within a redacted region on \(pagePhrase(pagesWithSensitiveTermInRegion, list: list))"),
                         pagesWithSensitiveTermInRegion)
        }
        // On a rasterized page the region is a destroyed-pixel box that
        // holds NO readable text by construction, so ANY in-region OCR hit is a
        // leak regardless of term match — FAIL. Keyed to the PAGE's mode (not
        // the document's): a Searchable-mode run's fallback-rasterized page has
        // the same no-readable-text construction, and Layer 2 is the only layer
        // that inspects its pixels. Searchable pages retain a glyph layer behind
        // the fill, so a non-term in-region hit there stays the existing WARN
        // (term hits already FAILed above via .sensitiveTermInRegion).
        if !pagesWithTextInRegionSecureRaster.isEmpty {
            let list = pagesWithTextInRegionSecureRaster.map(String.init).joined(separator: ", ")
            return found(.fail("Readable text detected within a redacted region on \(pagePhrase(pagesWithTextInRegionSecureRaster, list: list))"),
                         pagesWithTextInRegionSecureRaster)
        }
        // A term the user redacted is still readable outside every region —
        // read by OCR off the rendered page, so it is reported on BOTH page
        // modes (on a rasterized page Layer 2 is the only layer that can see
        // it; on a Searchable page Layers 3/10 read the same text and the
        // results masthead names each text once). The message is
        // mechanism-only and content-free; the term texts ride the third
        // element for the results row, in page order, deduplicated across
        // pages. The remedy is the user's — a text search — so the tier is
        // attention, never a FAIL: the redacted output itself is intact.
        if !pagesWithSensitiveTermOutsideRegions.isEmpty {
            var seen = Set<String>()
            var reviewTerms: [String] = []
            for page in pagesWithSensitiveTermOutsideRegions {
                for text in reviewTermsByPage[page] ?? [] where seen.insert(text).inserted {
                    reviewTerms.append(text)
                }
            }
            return found(.attention(Self.termReadableOutsideSentence(onPages: pagesWithSensitiveTermOutsideRegions)),
                         pagesWithSensitiveTermOutsideRegions,
                         terms: reviewTerms.isEmpty ? nil : reviewTerms)
        }
        // The start or the end of a redacted term read right beside a box:
        // the uncovered glyphs a box placed short of its text leaves on the
        // page. Same tier and shape as the whole-term arm above (ATTENTION,
        // content-free message, the term texts on the results row); below
        // it, since a whole surviving occurrence says more.
        if !pagesWithSensitiveTermFragmentBesideRegion.isEmpty {
            let list = pagesWithSensitiveTermFragmentBesideRegion.map(String.init).joined(separator: ", ")
            var seen = Set<String>()
            var reviewTerms: [String] = []
            for page in pagesWithSensitiveTermFragmentBesideRegion {
                for text in reviewTermsByPage[page] ?? [] where seen.insert(text).inserted {
                    reviewTerms.append(text)
                }
            }
            return found(.attention("Part of a redacted term is readable beside a redaction box on \(pagePhrase(pagesWithSensitiveTermFragmentBesideRegion, list: list)) — read by OCR at the box's edge"),
                         pagesWithSensitiveTermFragmentBesideRegion,
                         terms: reviewTerms.isEmpty ? nil : reviewTerms, fragment: true)
        }
        // Unmappable-coordinate pages (multi-image or padded thumbnail)
        // that carry OCR text near a region — the identity check that would
        // FAIL/PASS them is unsound — and pages whose OCR could not run:
        // the check did not fully run, so they lead every note, the
        // in-region text warning joined after them. With neither, that
        // warning stands alone, mark clear.
        if let row = CheckRowComposition.compose(issue: nil, conditions: conditions, warnings: inRegion) {
            return (row.status, row.pages, nil, row.couldNotVerify, nil, false, nil, nil)
        }
        if !pagesWithFillArtifactInRegion.isEmpty {
            let list = pagesWithFillArtifactInRegion.map(String.init).joined(separator: ", ")
            // Part A: Vision hallucinated tokens out of the SOLID redaction fill
            // itself — every in-region box was full-RGB fill-consistent on its in-region portion,
            // so no readable text was recovered. Demote-never-silence: an
            // informational note, never a FAIL (a real in-region leak carries
            // readable contrast → it is classified textInRegion above, not
            // here). Reached on both page modes — a proven fill artifact reads
            // the same off a Searchable page's painted bar as off a
            // secure-raster one. Returns below the warnable out-of-region arms
            // — on a multi-signal document the warning sets the layer status —
            // and above the outside-text PASS (it says something).
            return (.info("OCR detected likely fill artifacts within a redacted region on \(pagePhrase(pagesWithFillArtifactInRegion, list: list)) — no readable text recovered"),
                    pagesWithFillArtifactInRegion.map { $0 - 1 }, nil, false, nil, false, nil, nil)
        }
        if !pagesWithTextOutsideRegionsOnly.isEmpty {
            // Out-of-region OCR text is the page's own un-redacted content:
            // on a Searchable page by construction, on a rasterized page
            // because nearly every real document keeps readable content
            // outside its regions. The displaced-fill leak this arm once
            // chased as a WARN is carried by the in-region arms above (a
            // displaced fill leaves the region's own text readable in-region
            // → FAIL); a redacted term surviving out-of-region is the
            // ATTENTION arm above. So the check read these pages and
            // reports nothing: a PASS whose detail says what was read — on
            // both document modes — never a note the summary has to count.
            // A rasterized document with NO regions had nothing to violate →
            // the raster's own content → a bare PASS.
            switch pipelineMode {
            case .searchableRedaction:
                return (.pass, nil, nil, false,
                        LayerCopy(short: "No issues found.", detail: Self.layer2OutsideTextDetail), false, nil, nil)
            case .secureRasterization:
                if documentHasRegions {
                    return (.pass, nil, nil, false,
                            LayerCopy(short: "No issues found.", detail: Self.layer2OutsideTextDetail), false, nil, nil)
                }
            }
        }
        return (.pass, nil, nil, false, nil, false, nil, nil)
    }

    /// The sentence for a whole redacted term still readable outside every
    /// box, for this fold and for the terms the accurate reading is asked for
    /// (`AccentedTerms`). `pages` are 1-based.
    static func termReadableOutsideSentence(onPages pages: [Int]) -> String {
        let list = pages.map(String.init).joined(separator: ", ")
        return "Text matching your redactions is still readable on \(pagePhrase(pages, list: list)) — read by OCR outside every redacted region"
    }
}
