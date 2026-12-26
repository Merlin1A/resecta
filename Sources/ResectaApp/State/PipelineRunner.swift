import Foundation
import PDFKit
import UIKit
import RedactionEngine

// MARK: - Kinds, events, outcomes

/// What `PipelineRunner.run(kind:)` performs — one case per product entry
/// point, carrying the values the entry point snapshots at launch.
enum PipelineRunKind: Sendable {
    /// Redact → Verify → Results (`runFullPipeline`).
    case full(effectiveMode: PipelineMode, runSettings: PipelineCoordinator.RunSettings)
    /// Verify the existing output again without re-rasterizing (`runVerifyOnly`).
    case verifyOnly(outputURL: URL, effectiveMode: PipelineMode)
}

/// What the runner reports to its sink. The runner performs no
/// `DocumentState` / `RedactionState` write, toast or accessibility post
/// itself: every state change a run causes is one of these, handed to the
/// coordinator (the MainActor adapter, `PipelineCoordinator.apply(_:)`) at
/// the point the run reaches it, in the order the run scaffolds fired them.
enum PipelineRunEvent {
    /// Drive a `DocumentState` phase transition (the progress ticks and
    /// the `.failed` landings a run publishes itself).
    case phase(DocumentState.Phase)
    /// Post a VoiceOver announcement.
    case announce(String)
    /// `runFullPipeline` entry: the run's effective mode is recorded.
    case runStarted(effectiveMode: PipelineMode)
    /// The output URL is registered BEFORE rasterization (a stale
    /// registration is cleared first — see `PipelineCoordinator.apply`).
    case outputRegistered(URL)
    /// `processDocument` returned: the URL is re-published, the extraction
    /// buffer cleared and the run's verification inputs — one value —
    /// retained beside the output.
    case redactionFinished(outputURL: URL, inputs: RedactionState.LastRunInputs)
    /// Auto-verify is off for this run: the skipped report is published.
    /// `burnedRegionVersion` is the region version the run redacted (the
    /// entry snapshot's); the stale flag clears only while it is still the
    /// live one (`RedactionState.markVerificationCurrent(burnedRegionVersion:)`).
    case verificationSkipped(burnedRegionVersion: Int)
    /// A verification report to publish, with the region version the
    /// verified output was built from (see `verificationSkipped`).
    case verified(VerificationReport, burnedRegionVersion: Int)
}

/// How a run ended when it did not throw. Informational: the launcher's
/// bookkeeping is the same for every case (the scaffolds' early `return`s).
enum PipelineRunOutcome: Sendable {
    case completed
    /// Sub-threshold guard — no page carried an effective redaction.
    case noEffectiveRegions
    /// The redacted output could not be opened for verification.
    case verificationLoadFailed
}

/// A non-cancellation error thrown out of a run, with the stage marker
/// the full run's generic recovery needs: `redactionSucceeded` is false
/// until `processDocument` returns, so a non-`PipelineError` throw can be
/// attributed to the redaction stage vs. the verification stage. The
/// published `outputURL` cannot serve as that discriminator — it is
/// registered eagerly, BEFORE `processDocument` runs.
struct PipelineRunFailure: Error {
    let underlying: any Error
    let redactionSucceeded: Bool
}

// MARK: - The runner

/// The one run path behind the coordinator's two entry points. UI-free:
/// it reads the document, redaction and settings state through the
/// coordinator, performs the pipeline work, and reports every state change
/// as a `PipelineRunEvent` to `sink` — it writes no `DocumentState` /
/// `RedactionState` itself, posts no toast and no accessibility
/// announcement. MainActor-isolated by the app target's default (the sink
/// is called synchronously between suspension points); the layers,
/// rasterization and the detached loads run where they ran before.
struct PipelineRunner {
    let coordinator: PipelineCoordinator
    let sink: @MainActor (PipelineRunEvent) -> Void

    /// The source copy the verification's coverage check reads: the search
    /// path's copy, unlocked with the session's password. nil for no
    /// document, bytes PDFKit could not emit, or a copy that stayed locked
    /// — never a locked copy that would read as a document with no text.
    nonisolated static func verificationSourceCopy(
        of source: SendablePDFDocument?, unlockingWith holder: DocumentPasswordHolder
    ) -> SendablePDFDocument? {
        source.flatMap { SearchCopy.make(of: $0, unlockingWith: holder) }
    }

    /// Perform `kind`. Throws `CancellationError` on cancellation,
    /// `PlanNotShownAtEntry` when the capture refuses the plan, and
    /// `PipelineRunFailure` on any other error.
    func run(kind: PipelineRunKind) async throws -> PipelineRunOutcome {
        do {
            switch kind {
            case .full(let effectiveMode, let runSettings):
                return try await runFull(effectiveMode: effectiveMode, runSettings: runSettings)
            case .verifyOnly(let outputURL, let effectiveMode):
                return try await runVerifyOnly(outputURL: outputURL, effectiveMode: effectiveMode)
            }
        } catch let cancellation as CancellationError { // LegalPhrases:safe (Swift keyword)
            throw cancellation
        } catch let refusal as PlanNotShownAtEntry { // LegalPhrases:safe (Swift keyword)
            throw refusal
        } catch let failure as PipelineRunFailure { // LegalPhrases:safe (Swift keyword)
            throw failure
        } catch { // LegalPhrases:safe (Swift keyword)
            throw PipelineRunFailure(underlying: error, redactionSucceeded: false)
        }
    }

    // MARK: - Full run

    /// Redact → Verify → Results.
    ///
    /// The stops a run meets from the Redact tap to its first page, in the
    /// one order they are met; a run that meets two is stopped by the first.
    /// 1. The funnel (`DocumentState.redactRefusal(with:)`), before a run
    ///    exists, each mended with no run: the notices (selected matches,
    ///    boxes the run cannot paint, no boxes, busy), then the sheet (pages
    ///    not read), then a plan not shown (`planNotShown`: the preview is
    ///    drawn again, with no notice and no sheet).
    /// 2. The capture (`captureRunEntry`), still editing: a finger held on
    ///    the canvas ends the run silently, as busy would; then a plan not
    ///    shown (`PlanNotShownAtEntry`); then a box the run cannot show at its
    ///    length (`boxCannotShowLength`).
    /// 3. No box left once the pages are built: the run ends with nothing to
    ///    redact (`noEffectiveRegions`), before any output is named.
    /// 4. Once redacting, before `processDocument`: boxes not in the plan
    ///    (`boxesNotPainted`), then boxes not where they were drawn
    ///    (`boxPlaceUnconfirmed`). No page is drawn and no file is written.
    /// 5. Per page, in its own rasterizing, among that page's own refusals:
    ///    a page whose sides are not as recorded (`pageSidesNotAsRecorded`);
    ///    `thePagesStop` only checks that it is thrown there.
    /// The funnel's order is pinned by `RedactStopRefusalTests`, the place of
    /// `planNotShown` in it by `PlanShownRefusalTests`, the rest by
    /// `RunEntryStopOrderTests`.
    private func runFull(
        effectiveMode: PipelineMode, runSettings: PipelineCoordinator.RunSettings
    ) async throws -> PipelineRunOutcome {
        // Stage marker for the generic error handler: false until
        // `processDocument` returns (see `PipelineRunFailure`).
        var redactionSucceeded = false
        do {
            sink(.runStarted(effectiveMode: effectiveMode))
            // The run-entry snapshot — the burned pages, the term set, the
            // deselection facts and the output re-check requests — read
            // from ONE region state (`captureRunEntry`): the manual-term
            // capture is the prefix's only suspension and runs FIRST; from
            // the snapshot to the `.redacting` transition below this
            // scaffold does not suspend, so no region can change between
            // what is burned and what is verified.
            let capture: @MainActor () async -> SensitiveTermSet = {
                await coordinator.collectSensitiveTermSet(planInk: effectiveMode == .searchableRedaction)
            }
            let entry = try await Self.captureRunEntry(
                coordinator: coordinator, effectiveMode: effectiveMode, runSettings: runSettings, capture: capture)
            let pages = entry.pages
            let sensitiveTerms = entry.sensitiveTerms
            let deselectionSnapshot = entry.deselectionSnapshot
            let appliedSearches = entry.appliedSearches

            // Sub-threshold guard — no pages with effective redactions
            guard !pages.allSatisfy({ $0.regions.isEmpty }) else {
                return .noEffectiveRegions
            }

            // Route all session temp writes through the
            // backup-excluded per-session subdirectory. childURL throws
            // on directory-creation failure (e.g., disk full); the
            // outer error path wraps unknown throws as .redactionError.
            let outputURL = try coordinator.tempExportDirectory.childURL(
                named: "redacted_\(UUID().uuidString).pdf")

            // Register `outputURL` BEFORE the `processDocument` →
            // `replaceItemAt` race window. If the pipeline throws
            // (cancellation, reconstruction failure) after `replaceItemAt`
            // has already promoted the file but before this run completes,
            // the recovery calls `clearOutput()`, which reads the published
            // `outputURL` and removes the file from disk. Registering the
            // URL eagerly closes the leak where a post-rename failure would
            // otherwise orphan the file in the per-session temp
            // subdirectory until tear-down. A Stop invalidates the run
            // before any of this: then `processDocument` refuses the
            // promotion itself, since this run's recovery no longer runs.
            sink(.outputRegistered(outputURL))

            // --- Rasterization + Reconstruction ---
            sink(.phase(.redacting(
                progress: .init(currentPage: 0, totalPages: pages.count,
                                currentStep: "Starting\u{2026}")
            )))
            // Every region drawn is in the run's plan, or the run stops here,
            // before any file is written, naming the first page where one is
            // not (`RunRecord.Confirmed.pagesWithBoxesNotPainted`, read at the
            // entry). It is thrown once the run is redacting: editing has no
            // way to a failure.
            if let page = entry.confirmed.pagesWithBoxesNotPainted.first {
                throw PipelineError.redactionError(.boxesNotPainted(pageIndex: page))
            }
            // The box-place check refuses here: the phase table leaves
            // editing only for redacting, and no page has been drawn yet.
            if let page = entry.unconfirmedBoxPage {
                throw PipelineError.redactionError(.boxPlaceUnconfirmed(pageIndex: page))
            }

            let runContext = try await coordinator.processDocument(
                pages, outputURL: outputURL,
                sensitiveTerms: sensitiveTerms,
                appliedSearches: appliedSearches
            ) { progress in
                sink(.phase(.redacting(progress: progress)))
            }
            redactionSucceeded = true

            // Re-apply `.complete` to the promoted output URL.
            // `replaceItemAt` rewrites the protection class of the
            // destination, so the engine-side `.complete` on the temp
            // file does not survive the rename. Best-effort: errors are
            // non-fatal — a failure here leaves the file at the
            // filesystem default, which is no worse than the prior
            // contract.
            try? TempFileHardening.applyProtection(outputURL, level: .complete)
            // The size of the file this run made, read once, here.
            let outputBytes = (try? FileManager.default.attributesOfItem(atPath: outputURL.path))?[.size]
                .flatMap { $0 as? NSNumber }?.int64Value

            #if DEBUG
            FitFlooredPDFView.keepRun(file: outputURL, record: RunRecord(confirmed: entry.confirmed, produced: runContext.produced))
            #endif
            sink(.redactionFinished(
                outputURL: outputURL,
                inputs: RedactionState.LastRunInputs(
                    pageCount: runContext.perPageModes.count,
                    perPageModes: runContext.perPageModes,
                    perPageFallbackReasons: runContext.perPageFallbackReasons,
                    sensitiveTerms: runContext.sensitiveTerms,
                    appliedSearches: runContext.appliedSearches,
                    deselection: deselectionSnapshot,
                    ocrSkippedPages: entry.ocrSkippedPages,
                    degradeFailures: entry.degradeFailures,
                    burnedRegionVersion: entry.burnedRegionVersion,
                    burnedRegions: runContext.burnedRegions,
                    record: RunRecord(confirmed: entry.confirmed, produced: runContext.produced),
                    pagesNotSearchedInFull: entry.pagesNotSearchedInFull,
                    smallPicturePages: entry.smallPicturePages,
                    outputBytes: outputBytes)))

            // --- Verification ---
            // Paranoid-mode override #2: paranoid
            // mode forces verification to run on every export. The
            // settings toggle is also UI-disabled while paranoid is on
            // (see SettingsView), so this branch is the runtime
            // counterpart of that constraint.
            //
            // Read from the run-entry snapshot so a mid-run
            // SettingsView toggle of `autoVerify` cannot divert the
            // verify-or-skip decision after the run is already in flight.
            let verifyForRun =
                runSettings.paranoidMode
                || runSettings.autoVerify
            if verifyForRun {
                return try await verify(
                    runContext: runContext, effectiveMode: effectiveMode,
                    burnedRegionVersion: entry.burnedRegionVersion,
                    record: RunRecord(confirmed: entry.confirmed, produced: runContext.produced))
            } else {
                sink(.verificationSkipped(burnedRegionVersion: entry.burnedRegionVersion))
                return .completed
            }
        } catch let cancellation as CancellationError { // LegalPhrases:safe (Swift keyword)
            throw cancellation
        } catch let refusal as PlanNotShownAtEntry { // LegalPhrases:safe (Swift keyword)
            throw refusal
        } catch { // LegalPhrases:safe (Swift keyword)
            throw PipelineRunFailure(underlying: error, redactionSucceeded: redactionSucceeded)
        }
    }

    // MARK: - Run entry (one region state)

    /// What the full run reads from the region state at entry, read from
    /// ONE state: the burned pages, the term set, the deselection facts,
    /// the two strip facts and the output re-check requests, with the
    /// region version they describe.
    struct RunEntry {
        let pages: [PDFPageData]
        let sensitiveTerms: SensitiveTermSet
        let deselectionSnapshot: RedactionState.DeselectionSnapshot?
        let ocrSkippedPages: Set<Int>
        let degradeFailures: [String]?
        let appliedSearches: [SearchRecheckRequest]
        /// `RedactionState.regionVersion` when `pages` were built — the
        /// version the run burns and verifies. The stale flag clears at
        /// `.verified` only while it is still the live one.
        let burnedRegionVersion: Int
        /// How many times the capture ran: 1, or 2 after a re-run.
        let captureRuns: Int
        /// The confirmed part of the run's record, read from the same
        /// region state as `pages`.
        let confirmed: RunRecord.Confirmed
        /// The first page whose boxes are not all confirmed where they were
        /// drawn (`RunRecord.Confirmed.firstPageWithUnconfirmedBoxPlace`);
        /// nil when every page's are.
        let unconfirmedBoxPage: Int?
        /// The pages the stop at Redact named, answered or not, and the pages
        /// whose only gap is small pictures, from the closed runs as they
        /// stand at entry (after the Redact tap closed any running search).
        let pagesNotSearchedInFull: Set<Int>
        let smallPicturePages: Set<Int>
    }

    /// Read the full run's entry snapshot. The manual-term capture
    /// (`capture`, detached PDFKit work) suspends the run while the phase
    /// is still `.editing` and the canvas live, so it runs FIRST; when the
    /// region version moved while it ran, it runs ONCE more — bounded: a
    /// region drawn during the second run is burned, its words simply not
    /// captured. After the last suspension the pages, the deselection
    /// snapshot, the strip facts and the requests are built synchronously
    /// on the MainActor, so they describe one region state and the caller
    /// reaches `.redacting` without suspending again. Cancellation is
    /// honoured after each capture: a session closed during the window
    /// ends the run before it reads or writes any further state.
    static func captureRunEntry(
        coordinator: PipelineCoordinator,
        effectiveMode: PipelineMode,
        runSettings: PipelineCoordinator.RunSettings,
        capture: @MainActor () async -> SensitiveTermSet
    ) async throws -> RunEntry {
        let redactionState = coordinator.redactionState
        let versionBeforeCapture = redactionState.regionVersion
        var sensitiveTerms = await capture()
        try Task.checkCancellation()
        var captureRuns = 1
        if redactionState.regionVersion != versionBeforeCapture {
            sensitiveTerms = await capture()
            try Task.checkCancellation()
            captureRuns = 2
        }
        // The plan's words: each page holding a box is read once per
        // document, and only while the plan reads words. A box placed while
        // the read ran is read on a second pass; a page whose read still
        // fails is planned with no words.
        if RunRecord.planReadsWords {
            for _ in 0..<2 {
                let version = redactionState.regionVersion
                await coordinator.documentState.fillPageReads(
                    for: Set(redactionState.regions.filter { !$0.value.isEmpty }.keys))
                try Task.checkCancellation()
                if redactionState.regionVersion == version { break }
            }
        }
        // A finger that came down on the canvas while the capture ran holds a
        // box away from its stored place: the run ends here, silently, as the
        // funnel's refusal would have (`DocumentState.redactRefusal(with:)`).
        if redactionState.canvasHoldsATouch { throw CancellationError() }
        // The plan read again, here, from the one region state the pages are
        // built from: a box or a setting can change between the funnel's
        // read and this one. A refusal renders, writes and clears nothing.
        if !coordinator.planShown(under: runSettings) { throw PlanNotShownAtEntry() }

        // Synchronous from here: one region state.
        // The record's confirmed part first, from the live regions as drawn
        // (the pages below hold them clamped and floor-filtered).
        let confirmed = RunInputs.confirmedRecord(
            pageCount: coordinator.documentState.pageCount,
            geometry: coordinator.documentState.sourceDocument.map(RunInputs.pageGeometry(of:)) ?? [:],
            geometryAtStore: redactionState.geometryAtStore,
            // The quality each page was last drawn at, whatever its version
            // (a page changed while off screen still holds boxes the person
            // saw at it), kept apart from the plans: a change of the cap
            // makes an off-screen page's plan again but does not move it.
            shownDPIs: redactionState.shownDPIs,
            regions: redactionState.regions, reads: coordinator.documentState.pageReads, settings: runSettings)
        // A box the release cannot apply as planned refuses the run here,
        // before any page is built or rasterised.
        if let page = confirmed.firstPageWithBoxThatCannotShowLength {
            throw PipelineError.redactionError(.boxCannotShowLength(pageIndex: page))
        }
        // The box-place check, read from the same region state: the first
        // page whose boxes are not all where they were drawn, by the run's
        // own frame. The run refuses it once it enters redacting, before any
        // page is drawn.
        let unconfirmedBoxPage = confirmed.firstPageWithUnconfirmedBoxPlace(
            canvasFailures: redactionState.canvasProbeFailuresAtRunEntry())
        let pages = coordinator.buildPDFPageData(
            effectiveMode: effectiveMode, runSettings: runSettings, inkPlans: sensitiveTerms.inkPlans,
            record: confirmed)
        let burnedRegionVersion = redactionState.regionVersion
        // The run's deselection facts. The value is recorded onto
        // RedactionState only after `processDocument` returns (inside the
        // run inputs), but reading it HERE pins the items the user saw
        // when they pressed Redact — a programmatic or user re-selection
        // during `.redacting` / `.verifying` cannot drift what the results
        // screen reports. `runEntryDeselectionSnapshot()` prefers the
        // apply-commit snapshot (set when the user last applied selected
        // search results, even if the sheet has since dismissed and nil'd
        // `activeSearch`) and falls back to the live search session's
        // snapshot — nil only when neither source has one.
        let deselectionSnapshot = redactionState.runEntryDeselectionSnapshot()
        // The degrade flags the results strip states, read here because they
        // describe the session, and a scan after this run must not move what
        // the strip says about it. The too-large pages are read below, at the
        // same entry, from the accounts the applied searches name.
        let degradeFailures: [String]? = redactionState.autoDetectionDegraded
            ? redactionState.autoDetectionDegradeFailures : nil
        // The output re-check requests, from the same region set: the
        // applied searches (typed and Scan — the Search Re-check and the
        // Detection Sweep re-run exactly the queries whose regions this
        // run redacts) and the run's sweep request, at the settings as
        // they stand at entry. The deselected items ride the Scan
        // requests and the sweep request; the engine subtracts them on the
        // applied scans.
        let deselectedItems = deselectionSnapshot?.items ?? []
        let appliedSearches = coordinator.collectAppliedSearches(deselected: deselectedItems)
            + [coordinator.collectSweepRequest(deselected: deselectedItems)]
        sensitiveTerms = sensitiveTerms.naming(coordinator.collectRunWords(requests: appliedSearches))
        // The pages too large for recognition in the accounts that matter:
        // each applied search's, and the latest run's, typed or Scan, at the
        // result limit or stopped. Not the last completed Scan's record alone.
        let ocrSkippedPages = redactionState.pagesTooLarge(
            applied: appliedSearches.compactMap { $0.record.accountToken })
        // What the results screen says was not read before Redact, from the
        // runs the stop at Redact reads, as they stand in this region state.
        let closedRuns = redactionState.closedSearchRuns
        return RunEntry(
            pages: pages, sensitiveTerms: sensitiveTerms,
            deselectionSnapshot: deselectionSnapshot,
            ocrSkippedPages: ocrSkippedPages, degradeFailures: degradeFailures,
            appliedSearches: appliedSearches,
            burnedRegionVersion: burnedRegionVersion, captureRuns: captureRuns,
            confirmed: confirmed, unconfirmedBoxPage: unconfirmedBoxPage,
            pagesNotSearchedInFull: RedactStop.pagesNotSearchedInFull(runs: closedRuns),
            smallPicturePages: RedactStop.smallPicturePages(runs: closedRuns))
    }

    // MARK: - Verify-only re-run

    /// Re-run verification against the existing `outputURL` without
    /// re-rasterizing. Per-page rasterize artifacts (`filterDigests`)
    /// cannot be reconstructed from the output PDF alone.
    private func runVerifyOnly(
        outputURL: URL, effectiveMode: PipelineMode
    ) async throws -> PipelineRunOutcome {
        // Prefer the retained inputs of the run that produced the
        // output (recorded beside `outputURL` when `processDocument`
        // returned): the terms snapshot keeps the re-verify checking
        // what the artifact was built with even if regions changed
        // since, and the retained mode array preserves a mixed run's
        // per-page fallback record in the report. Fall back to
        // re-synthesis when absent (resumed old session).
        let retained = coordinator.redactionState.lastRunInputs
        // The output re-verified here was built from the live regions (the
        // resume banner offers Re-verify only while none changed since);
        // the version read now is the one the report describes.
        let burnedRegionVersion = coordinator.redactionState.regionVersion
        var sensitiveTerms: SensitiveTermSet
        if let retainedTerms = retained?.sensitiveTerms {
            sensitiveTerms = retainedTerms
        } else {
            sensitiveTerms = await coordinator.collectSensitiveTermSet(planInk: effectiveMode == .searchableRedaction)
        }
        // Same retention contract for the output re-check requests:
        // the retained set when the run recorded one, else the same
        // derivation from the live audit plus a sweep at the current
        // settings (nothing is persisted; no relaunch-restore path exists
        // to consume a serialized copy).
        let appliedSearches: [SearchRecheckRequest]
        if let retainedRequests = retained?.appliedSearches {
            appliedSearches = retainedRequests
        } else {
            let deselectedItems = coordinator.redactionState.runEntryDeselectionSnapshot()?.items ?? []
            appliedSearches = coordinator.collectAppliedSearches(deselected: deselectedItems)
                + [coordinator.collectSweepRequest(deselected: deselectedItems)]
        }
        if retained == nil {
            sensitiveTerms = sensitiveTerms.naming(coordinator.collectRunWords(requests: appliedSearches))
        }
        let pageCount = coordinator.documentState.pageCount
        // Per-page rasterize artifacts are not available on this
        // path.
        // Digests stay all-nil even with retained inputs — they
        // cannot be rebuilt from the output PDF, by design.
        let filterDigests: [PageFilterDigest?] = Array(
            repeating: nil, count: pageCount)
        let perPageModes: [PipelineMode] = retained?.perPageModes
            ?? Array(repeating: effectiveMode, count: pageCount)
        // Same retention contract as the mode array — the
        // retained reasons preserve a mixed run's fallback record on
        // re-verify; the all-nil synthesis matches the digest
        // fallback (per-page rasterize artifacts are unavailable).
        let perPageFallbackReasons: [TextLayerDetector.FallbackReason?] =
            retained?.perPageFallbackReasons
            ?? Array(repeating: nil, count: pageCount)

        let runContext = PipelineCoordinator.PipelineRunContext(
            outputURL: outputURL,
            filterDigests: filterDigests,
            perPageModes: perPageModes,
            perPageFallbackReasons: perPageFallbackReasons,
            sensitiveTerms: sensitiveTerms,
            appliedSearches: appliedSearches,
            // The regions the run that made this output burned, as it
            // burned them (clamped, floor-filtered, with its ink strips).
            // Verify-only runs only on an output that is not stale, so the
            // live regions are the same regions in their drawn form: they
            // stand in only where no inputs were kept (the debug seed).
            burnedRegions: retained?.burnedRegions ?? coordinator.redactionState.regions
        )
        // The record of the run that made this output, as on the run; nil
        // only where no inputs were kept (the debug seed).
        return try await verify(
            runContext: runContext, effectiveMode: effectiveMode,
            burnedRegionVersion: burnedRegionVersion, record: retained?.record)
    }

    // MARK: - Verification

    /// The first verifying step: the layers the verifier schedules for
    /// `mode`, the first one current, so the progress shows the right
    /// total from frame 0. One home for the verify-only entry and the full
    /// run's hand-off from redacting.
    static func initialVerifyingProgress(for mode: PipelineMode) -> DocumentState.VerificationProgress {
        let layers = VerificationEngine().layers(for: mode)
        return .init(
            currentLayer: 1,
            totalLayers: layers.count,
            layerName: layers.first?.name ?? "",
            completedLayers: [])
    }

    /// Run every verification layer and publish the report. The schedule —
    /// the page-count gate, the phase partition, the parallel base batch,
    /// the sequential phases, the canonical assembly and the aggregate
    /// verdict — is the engine's `VerificationOrchestrator.run`; this
    /// method loads the output, snapshots the MainActor-isolated inputs,
    /// adapts the orchestrator's events to the `.verifying` transitions and
    /// the VoiceOver announcements, and publishes the report.
    ///
    /// `record` is the run's record, handed to Box Fill.
    private func verify(
        runContext: PipelineCoordinator.PipelineRunContext, effectiveMode: PipelineMode,
        burnedRegionVersion: Int, record: RunRecord?
    ) async throws -> PipelineRunOutcome {
        // The first verifying step goes out before the loads below suspend.
        // The redacted copy is built and its inputs recorded, so from here a
        // Stop or a background pause keeps the copy, never the redacting
        // cancel that discards it: a Stop lands on the skipped report, a
        // background pause on the editor's paused banner; a load
        // failure is the legal `.verifying → .failed` pair. The full run's
        // `(.redacting, .verifying)` and verify-only's `(.verifying,
        // .verifying)` are both legal.
        sink(.phase(.verifying(progress: Self.initialVerifyingProgress(for: effectiveMode))))
        #if DEBUG
        coordinator.beforeVerificationLoadsSeam?()
        #endif
        // `PDFDocument(url:)` is CPU-bound on large outputs; routing
        // through `Task.detached` keeps the MainActor-isolated run free
        // to drive the progress UI.
        let outputURL = runContext.outputURL
        let wrappedDoc: SendablePDFDocument
        do {
            wrappedDoc = try await Task.detached {
                try PipelineCoordinator.loadOutputDocumentOffMainActor(outputURL)
            }.value
        } catch { // LegalPhrases:safe (Swift keyword)
            sink(.phase(.failed(
                error: .verificationError(.engineCrash(check: nil)),
                returnPhase: .verified(report: .skipped(reason: .error))
            )))
            return .verificationLoadFailed
        }

        // Snapshot MainActor-isolated inputs once so the @concurrent
        // runLayer calls inside the batch do not re-cross the actor
        // boundary on every fan-out. Both source phases of the
        // `.verified` transition below, (.redacting,.verified) and
        // (.verifying,.verified), are legal transitions (no table change).
        let sourcePageCount = coordinator.documentState.pageCount
        // The Search Re-check's coverage check re-runs each applied search
        // on the ORIGINAL pages: it reads its own copy of the source (the
        // per-consumer discipline of the search path — the live instance
        // stays the view's), built off MainActor and unlocked with the
        // session's password the way the search path's copy is (a 128-bit
        // password document's bytes re-emit encrypted). nil — no document,
        // bytes PDFKit could not emit, or a copy that stayed locked — ⇒ the
        // check cannot run, and the layer reports that it did not.
        let liveSource = coordinator.documentState.sourceDocument.map(SendablePDFDocument.init)
        let passwordHolder = coordinator.documentState.documentPassword
        let sourceCopy: SendablePDFDocument? = await Task.detached {
            Self.verificationSourceCopy(of: liveSource, unlockingWith: passwordHolder)
        }.value
        // The words no check can look for, with what that copy's pages say of
        // themselves: the Detection Sweep names the pages a term could be on.
        let notLookedFor = await runContext.sensitiveTerms.notLookedFor.withTextPages(of: sourceCopy)

        #if DEBUG
        coordinator.verificationRegionsSeam?(runContext.burnedRegions)
        coordinator.verificationRecordSeam?(record)
        #endif
        let began = Date()
        var progress = DocumentState.VerificationProgress(
            currentLayer: 0, totalLayers: 0, layerName: "", completedLayers: [],
            typedSearchApplied: Self.appliedTypedSearch(runContext.appliedSearches),
            checksBegan: began, lastChange: began)
        var lastAnnounced: Date?
        let report = try await VerificationOrchestrator().run(
            outputDocument: wrappedDoc,
            sourcePageCount: sourcePageCount,
            regions: runContext.burnedRegions,
            sensitiveTerms: runContext.sensitiveTerms.terms,
            pipelineMode: effectiveMode,
            filterDigests: runContext.filterDigests,
            perPageModes: runContext.perPageModes,
            perPageFallbackReasons: runContext.perPageFallbackReasons,
            appliedSearches: runContext.appliedSearches,
            manualRegionsWithoutText: runContext.sensitiveTerms.manualRegionsWithoutText,
            notLookedFor: notLookedFor,
            sourceDocument: sourceCopy,
            record: record,
            provisionLayerDocuments: { layers in
                // Provision one PDFDocument instance per parallel layer off
                // MainActor. nil ⇒ at least one re-open failed.
                await PipelineCoordinator.provisionLayerDocumentsOffMainActor(
                    outputURL, layers: layers)
            },
            events: { event in
                // A finish publishes progress as a start does, so the
                // figure is never one short.
                progress = Self.verificationProgress(after: event, previous: progress, now: Date())
                sink(.phase(.verifying(progress: progress)))
                if case .layerFinished(_, _, let result) = event, let words = result.runningAnnouncement,
                   Self.announcementDue(lastAnnounced: lastAnnounced, now: Date()) {
                    lastAnnounced = Date()
                    sink(.announce(words))
                }
            }
        )

        sink(.verified(report, burnedRegionVersion: burnedRegionVersion))
        // VoiceOver overall announcement: the status, and on a PASS with
        // rows that did not pass, the header's counts. The masthead's label
        // quotes the review terms on a needs-review result, and an
        // announcement speaks document text aloud.
        sink(.announce(VerificationResultsView.completionAnnouncement(report: report)))
        return .completed
    }

    // MARK: - The running checks' progress

    /// The progress after one engine event: a start names the check, whether
    /// it opened the group that runs at once, and when; a finish adds its
    /// result and clears the running check. Every event is a change.
    static func verificationProgress(after event: VerificationRunEvent,
                                     previous: DocumentState.VerificationProgress,
                                     now: Date) -> DocumentState.VerificationProgress {
        var next = previous
        switch event {
        case .layerStarted(let layer, let ordinal, let totalLayers, let completedLayers):
            next.currentLayer = ordinal
            next.totalLayers = totalLayers
            next.layerName = layer.name
            next.completedLayers = completedLayers
            next.running = .init(layer: layer, opensGroup: layer.phase == .parallelBase, since: now)
        case .layerFinished(_, let ordinal, let result):
            next.currentLayer = ordinal
            next.completedLayers.append(result)
            next.running = nil
        }
        next.lastChange = now
        return next
    }

    /// Whether a finish may be spoken: at most one announcement in
    /// `LayerResult.runningAnnouncementGap` seconds.
    static func announcementDue(lastAnnounced: Date?, now: Date) -> Bool {
        lastAnnounced.map { now.timeIntervalSince($0) >= LayerResult.runningAnnouncementGap } ?? true
    }

    /// Whether the run has a typed search to ask again: one the user applied,
    /// or one that listed no match; not a Scan.
    static func appliedTypedSearch(_ requests: [SearchRecheckRequest]) -> Bool {
        requests.contains { request in
            guard request.origin != .sweep else { return false }
            if case .piiScan = request.record.query.kind { return false }
            return true
        }
    }
}
