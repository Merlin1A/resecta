import Foundation
import RedactionEngine

// Apply's one home: the one apply seam (`applyFindings` and the two types
// it speaks in), the gate that runs applies one at a time, the lasso's
// batch apply, and the detached prepare step the search origin runs off
// the MainActor. Moved out of `RedactionState.swift` along its
// `// MARK: - The one apply seam`, `// MARK: - Apply serialization`,
// `// MARK: - Lasso Multi-Select Batch Apply` and
// `// MARK: - Apply prepare helper` seams. The search origins, the shared
// commit and the manual-draw nudge stay in `RedactionState.swift`: they
// write state only that file may write. The gate's two stored flags stay
// there too (an extension adds no storage) and are read from here.

extension RedactionState {

    // MARK: - The one apply seam

    /// Which staged work an `applyFindings` call promotes to regions.
    enum ApplyOrigin {
        /// The selected rows of `activeSearch.results` — the search
        /// side and the Scan interface's in-sheet run results.
        case selectedSearchResults
        /// One result of `activeSearch.results`, addressed by id — the
        /// compact handle's per-item Apply. Selection state is not
        /// consulted: the tap IS the accept for that one result.
        /// Resolved against the live results at call time, so a result
        /// the search has since re-flushed refuses with zero mutations
        /// instead of applying by index.
        case searchResult(id: UUID)
    }

    /// What one `applyFindings` call did. Counts feed the shared
    /// commit-toast copy (`CommitFeedback`), which reports regions
    /// actually created — never the raw detection or selection total.
    struct ApplyOutcome: Equatable {
        /// Regions actually created (overlap skips excluded).
        let applied: Int
        /// Search origin only: selected results skipped because an existing
        /// or just-created region covers them whole. Skipped results earn no
        /// applied badge and no audit entry.
        let skippedOverlaps: Int
        /// Search origin only: the `SearchResult.id`s that produced a
        /// region this pass.
        let appliedResultIDs: Set<UUID>
        /// Search origin only: the `SearchResult.id`s
        /// dedup-skipped as already covered. No badge, no audit entry
        /// — consumed only by the Apply-graying gate.
        var coveredResultIDs: Set<UUID> = []

        static let zero = ApplyOutcome(
            applied: 0, skippedOverlaps: 0,
            appliedResultIDs: [])
    }

    /// The one apply path for BOTH result origins. Every origin creates
    /// its regions AND writes the audit records — `RegionMetadata` plus
    /// `MatchAuditSnapshot` with `regionID` populated — through the one
    /// commit transaction, with one undo implementation
    /// (`commitApply`). Returns nil when the call is refused (no active
    /// search for the search origins, a single-result apply whose
    /// result is no longer on board, or the pipeline owns `regions`);
    /// otherwise an outcome whose counts feed the shared commit toast.
    ///
    /// Serialization: applies run one at a time, in call order (see
    /// `waitForApplyTurn()` below). A call that arrives while another
    /// apply is in flight waits for that apply to commit — or to be
    /// refused — before it reads any state, so the search origin's
    /// overlap test always runs against the regions every earlier apply
    /// created. Two overlapping applies of the same selection therefore
    /// create each region once: the later one skips every match as
    /// already covered.
    ///
    /// Mutation guard: when `documentState` is passed, the call refuses
    /// to mutate `regions` / `regionMetadata` while the pipeline owns
    /// them (`!canMutateRegions`) — re-checked HERE, inside the action
    /// and after the wait for the apply turn, so a caller racing a
    /// pipeline start cannot slip a mutation in behind a button-level
    /// `.disabled` gate. The search origin checks again after its
    /// detached prepare step resumes, closing the window a pipeline
    /// start opens during that suspension. The parameter stays optional
    /// for source compatibility and test seams; the sheet entry points
    /// pass it.
    @discardableResult
    func applyFindings(
        _ origin: ApplyOrigin,
        undoManager: UndoManager?,
        documentState: DocumentState? = nil
    ) async -> ApplyOutcome? {
        await waitForApplyTurn()
        defer { endApplyTurn() }
        if let documentState, !documentState.canMutateRegions {
            return nil
        }
        switch origin {
        case .selectedSearchResults:
            return await applySelectedSearchResultsOrigin(
                undoManager: undoManager, documentState: documentState)
        case .searchResult(let id):
            return applySearchResultOrigin(id: id, undoManager: undoManager)
        }
    }
    // MARK: - Apply serialization

    // The apply contract is snapshot → prepare → commit. The search
    // origin snapshots the existing region rects on the MainActor,
    // prepares its regions off the actor (`prepareApply`, a real
    // suspension), then commits on the MainActor by appending the
    // prepared set. The commit does not re-run the overlap test against
    // the live `regions`, so two applies whose snapshot→commit windows
    // overlapped would each commit the full prepared set — every match
    // twice. The gate below closes that window: an apply owns the path
    // from its first state read to the end of its commit, and every
    // later caller waits its turn in arrival order. The other origins
    // never suspend between their reads and their commit, so for them
    // the gate only orders them behind an in-flight search-origin apply.
    //
    // An uncontended call takes the gate without suspending, which keeps
    // the synchronous origins' timing unchanged. The sheet's `isApplying`
    // flag still stops a second tap at the UI; this gate is the path's
    // own contract, independent of any caller.

    /// Take the apply path: at once when it is free, otherwise after
    /// every earlier caller's apply has finished.
    func waitForApplyTurn() async {
        if !applyInProgress {
            applyInProgress = true
            return
        }
        await withCheckedContinuation { continuation in
            applyWaiters.append(continuation)
        }
        // Resumed by `endApplyTurn()`: the path is ours, and
        // `applyInProgress` stayed true through the hand-off.
    }

    /// Release the apply path, handing it to the next waiter if any.
    func endApplyTurn() {
        if applyWaiters.isEmpty {
            applyInProgress = false
        } else {
            applyWaiters.removeFirst().resume()
        }
    }

    // MARK: - Lasso Multi-Select Batch Apply

    /// Maximum number of regions a single lasso-marquee apply may select.
    /// Defensive cap against accidental select-all on huge documents; the
    /// cut is said once, so the user can re-target: as a warning while Add
    /// to Selection is on, or on the selection bar's second line when the
    /// bar is showing.
    static let lassoSelectionCap: Int = 500

    /// The warning, or the selection bar's second line, when a lasso
    /// marquee would select more regions than `lassoSelectionCap` permits. Mechanism-description
    /// language — "Selection limited to 500 boxes"
    /// names the truncation observably without making a promise claim.
    static let lassoSelectionCapToastMessage: String =
        "Selection limited to \(lassoSelectionCap) boxes"

    /// Apply a precomputed batch of regions as the new multi-select set.
    ///
    /// Peer to `applyFindings` — distinct shipping unit. Where
    /// `applyFindings` creates new regions from either result origin,
    /// `applyBatch` selects already-resident regions: the
    /// caller has resolved a rect-marquee against `regions` and produced
    /// the intersecting subset.
    ///
    /// Selecting is never an undo step: Undo after a marquee undoes the
    /// last edit to the regions, and Redo is left as it was.
    ///
    /// Enforces the 500-region cap (`lassoSelectionCap`) inside this
    /// method so any caller route — the overlay marquee path today,
    /// hypothetical future select-all-by-detector routes — inherits the
    /// same defense automatically. On truncation the cut is said once:
    /// with the bar showing, it is recorded in `lassoCut`, which the bar
    /// shows as its second line; otherwise (Add to Selection on, whose
    /// capsule holds the slot) the warning is queued, shown and spoken at
    /// the cut. A batch that is not cut clears the record.
    ///
    /// - Parameters:
    ///   - regions: Regions to mark selected. Order is preserved across
    ///     the truncation — the first `lassoSelectionCap` entries are
    ///     kept; later entries are dropped.
    ///   - now: The time of the cut (a test seam).
    ///   - barShowing: Whether the selection bar holds the slot.
    ///   - toastManager: Where the warning is queued when the bar is not
    ///     showing; nil queues nothing (a test seam).
    /// - Returns: A tuple naming the count actually selected and a flag
    ///   recording whether the cap truncated the input.
    @MainActor
    @discardableResult
    func applyBatch(
        _ regions: [RedactionRegion],
        now: Date = .now,
        barShowing: Bool = false,
        toastManager: ToastQueueManager? = nil
    ) -> (selected: Int, truncated: Bool) {
        let truncated = regions.count > Self.lassoSelectionCap
        let kept = truncated
            ? Array(regions.prefix(Self.lassoSelectionCap))
            : regions
        let newSelection = Set(kept.map(\.id))

        selectedRegionIDs = newSelection

        lassoCut = truncated && barShowing ? LassoCut(at: now, selection: newSelection) : nil
        if truncated && !barShowing {
            toastManager?.post(.selectionLimit)
        }

        return (selected: newSelection.count, truncated: truncated)
    }
}

/// A lasso cut at the selection limit: when it was cut and the selection it
/// left. The selection bar's second line lasts while the selection is still
/// this one, for a few seconds.
nonisolated struct LassoCut: Equatable, Sendable {
    let at: Date
    let selection: Set<UUID>
}

// MARK: - Apply prepare helper

/// The one coverage rule the apply's skip, the sheet's covered markers (and
/// the gates they feed) and the draw nudge share: a result is covered only
/// when one rect holds the whole of it, within `coverageEdgeTolerance`. A box
/// that stops a letter short of the word leaves that letter printed, so the
/// result is applied and the two regions overlap.
nonisolated func resultIsCovered(_ resultRect: CGRect, by rects: [CGRect]) -> Bool {
    guard resultRect.width > 0, resultRect.height > 0 else { return false }
    return rects.contains { $0.insetBy(dx: -coverageEdgeTolerance, dy: -coverageEdgeTolerance).contains(resultRect) }
}

/// The slack (page-normalized) on a covering rect's edges: floating-point
/// noise only, under a thousandth of a point on any page, so no printed part
/// of a character can sit outside a box that counts as covering it.
nonisolated let coverageEdgeTolerance: CGFloat = 0.000_001

/// A box placed for a result listed beside the rest
/// (`MatchAuditSnapshot.addedBeside`), with that result's print: its words and
/// the rectangle it was listed in.
nonisolated struct BesideBox: Sendable, Equatable {
    let paint: CGRect
    let strip: CGRect?
    let words: String?
    let listedRect: CGRect?

    /// Whether the box may cover `result`: one listed beside the rest too, or
    /// one of its own print, whose words its record already names. Any other
    /// result is judged as if the box were not there, so it gets the box,
    /// record and words it gets without the results listed beside the rest,
    /// however many Applies came before and in whatever order.
    func mayCover(_ result: SearchResult) -> Bool {
        result.isAddedBeside || (words == result.matchedText && listedRect == result.normalizedRect)
    }
}

/// The regions' covering snapshot per page, taken on MainActor before the
/// detached prepare: the painted boxes and hidden glyphs' boxes of the
/// regions that may cover any result, and apart from them the boxes placed
/// for results listed beside the rest (`BesideBox`).
nonisolated func coveringRectsByPage(_ regions: [Int: [RedactionRegion]], audit: [UUID: MatchAuditSnapshot])
    -> (paints: [Int: [CGRect]], strips: [Int: [CGRect]], beside: [Int: [BesideBox]]) {
    var paints: [Int: [CGRect]] = [:], strips: [Int: [CGRect]] = [:], beside: [Int: [BesideBox]] = [:]
    for (page, pageRegions) in regions {
        paints[page] = []
        strips[page] = []
        for region in pageRegions {
            if let record = audit[region.id], record.addedBeside {
                beside[page, default: []].append(BesideBox(paint: region.normalizedRect, strip: region.textLayerRect,
                                                           words: record.matchedText, listedRect: record.listedRect))
            } else {
                paints[page]?.append(region.normalizedRect)
                if let strip = region.textLayerRect { strips[page]?.append(strip) }
            }
        }
    }
    return (paints, strips, beside)
}

/// The coverage rule for a search result: its box held whole by one of the
/// regions' painted boxes alone (the rule above), and its hidden glyphs' box,
/// when it has one, held whole by one painted or stripped box, by the same rule.
/// A stripped box never counts toward paint (on a drifted layer it can lie over
/// the next word's ink), and a part of the hidden glyphs' box left outside could
/// hold a whole glyph.
nonisolated func resultIsCovered(_ result: SearchResult, paints: [CGRect], strips: [CGRect]) -> Bool {
    guard resultIsCovered(result.normalizedRect, by: paints) else { return false }
    guard let strip = result.textLayerRect else { return true }
    return resultIsCovered(strip, by: paints + strips)
}

/// The same rule, with the boxes placed for results listed beside the
/// rest counted only where they may cover `result` (`BesideBox.mayCover`).
nonisolated func resultIsCovered(_ result: SearchResult, paints: [CGRect], strips: [CGRect], beside: [BesideBox]) -> Bool {
    let counted = beside.filter { $0.mayCover(result) }
    return resultIsCovered(result, paints: paints + counted.map(\.paint), strips: strips + counted.compactMap(\.strip))
}

/// The confidence a region stores for the result it came from, for the
/// apply and the nudge accept alike: the detector's score when the result
/// has one, else its source's (1.0 for the text layer, the recognizer's
/// for OCR).
nonisolated func regionConfidence(for result: SearchResult) -> Double {
    if let piiConfidence = result.piiConfidence { return piiConfidence }
    return switch result.source {
    case .textLayer: 1.0
    case .ocr(let conf): Double(conf)
    }
}

/// Sendable bundle returned by the detached `prepareApply` step.
struct PreparedApply: Sendable {
    let createdRegions: [Int: [RedactionRegion]]
    let createdMetadata: [UUID: RegionMetadata]
    let createdAudit: [UUID: MatchAuditSnapshot]
    let appliedCount: Int
    let skippedOverlaps: Int
    /// The `SearchResult.id`s that actually produced a
    /// region this pass. Overlap-skipped results are absent, so the
    /// sheet's `appliedResultIDs` union (the green "applied" badge state)
    /// matches the audit-backed set instead of the full selection.
    let appliedResultIDs: Set<UUID>
    /// The `SearchResult.id`s dedup-SKIPPED: one single box, of an existing
    /// region or of one this pass created, holds the whole of the result
    /// (`resultIsCovered`). These are kept out of
    /// `appliedResultIDs` (no badge, no audit entry); the sheet unions
    /// them into `SearchState.coveredResultIDs` so `selectionFullyApplied`
    /// can gray Apply on a fully covered selection.
    let coveredResultIDs: Set<UUID>
    /// This Apply, as its words name it (`WordsUnderBox.apply`).
    let id: UUID
    /// The words this Apply puts under boxes not placed for them, by the
    /// box's id: a skipped result's, under every box that holds it, and those
    /// of the matches an applied one took in.
    let wordsUnderBoxes: [UUID: [WordsUnderBox]]
}

/// Pure-function detached prepare step for the search origin of
/// `RedactionState.applyFindings`.
/// Runs the overlap rejection against a snapshot of existing region
/// rects per page, grown by each region the pass creates, and constructs the per-result region / metadata /
/// audit-snapshot trio. No actor state is read; the result is re-merged
/// on MainActor by the caller. File-level (not a static method) so the
/// detached task body captures no implicit `Self`, which keeps the
/// Swift 6 region-based isolation checker happy.
///
/// `nonisolated`: under the SE-0466 MainActor-default flip an unannotated
/// global function would become MainActor-isolated, but this is INTENTIONALLY
/// dispatched off MainActor via `Task.detached` (the search-origin apply) so a
/// large apply does not freeze the actor — so it must stay nonisolated. No
/// actor state is read; all inputs are Sendable snapshots passed by value.
///
/// `searchRecord` is the session's applied-search record
/// (`SearchState.appliedSearchRecord()`, read on MainActor by the caller),
/// stamped on every audit snapshot this pass creates so the Search
/// Re-check can re-run the query on the output; nil for a `.piiScan`
/// session. It rides the snapshot through `commitApply`'s two-leg undo
/// untouched — the snapshot is the undo unit.
///
/// A result an earlier box covers is skipped, and its words go with every box
/// that holds it, those made later in the same pass too (`WordsUnderBox`). A
/// box placed for a result listed beside the rest
/// (`SearchResult.isAddedBeside`), in this Apply or an earlier one
/// (`existingBesideByPage`), covers only results listed beside the rest and
/// one of its own print (`BesideBox.mayCover`): a phone number inside a wide
/// address listed beside it keeps its own box and is looked for after the
/// export, whatever was applied first. The results go in their order, those
/// listed beside the rest after all the others, so that one of them that
/// another's box covers is not boxed again.
nonisolated func prepareApply(
    selected: [SearchResult],
    existingRectsByPage: [Int: [CGRect]],
    existingStripRectsByPage: [Int: [CGRect]] = [:],
    existingBesideByPage: [Int: [BesideBox]] = [:],
    existingBoxesByPage: [Int: [CoveringBox]] = [:],
    appliedAt: Date,
    searchRecord: AppliedSearchRecord?
) -> PreparedApply {
    var createdRegions: [Int: [RedactionRegion]] = [:]
    var createdMetadata: [UUID: RegionMetadata] = [:]
    // Snapshot the rationale + category + matchedText at apply
    // time, before the live SearchResult is lost. Keyed by region.id.
    var createdAudit: [UUID: MatchAuditSnapshot] = [:]
    var skippedOverlaps = 0
    var appliedResultIDs: Set<UUID> = []
    var coveredResultIDs: Set<UUID> = []
    // The covering rects grow with each region this pass creates, so two
    // results over the same text make one region.
    var coveringRectsByPage = existingRectsByPage
    var coveringStripRectsByPage = existingStripRectsByPage
    var besideByPage = existingBesideByPage
    var boxesByPage = existingBoxesByPage
    var skipped: [SearchResult] = []
    let id = UUID()
    var wordsUnderBoxes: [UUID: [WordsUnderBox]] = [:]

    // A match with no box never becomes a region (it is listed, not applied).
    let inOrder = selected.filter { !$0.isAddedBeside } + selected.filter(\.isAddedBeside)
    for result in inOrder where result.hasBox {
        // Skip results an existing or just-created region already covers.
        if resultIsCovered(result, paints: coveringRectsByPage[result.pageIndex] ?? [],
                           strips: coveringStripRectsByPage[result.pageIndex] ?? [], beside: besideByPage[result.pageIndex] ?? []) {
            skippedOverlaps += 1
            coveredResultIDs.insert(result.id)
            skipped.append(result)
            continue
        }

        // Thread the SearchResult rationale into
        // the region's Source so downstream surfaces (RegionInfoPopover
        // disclosure, canvas long-press action sheet) can
        // read it without re-querying MatchAuditSnapshot.
        // A found box under the page floor is grown to it, centred on the
        // match and kept on the page, so the run paints it
        // (`RedactionRegion.grownToEditFloor`).
        var region = RedactionRegion(placing: result)
        region.normalizedRect = RedactionRegion.grownToEditFloor(region.normalizedRect)
        createdRegions[result.pageIndex, default: []].append(region)
        let taken = WordsUnderBox.of(takenInBy: result, by: id)
        if !taken.isEmpty { wordsUnderBoxes[region.id] = taken }
        if result.isAddedBeside {
            let beside = BesideBox(
                paint: region.normalizedRect, strip: result.textLayerRect, words: result.matchedText, listedRect: result.normalizedRect)
            besideByPage[result.pageIndex, default: []].append(beside)
            boxesByPage[result.pageIndex, default: []].append(CoveringBox(id: region.id, paint: region.normalizedRect, beside: beside))
        } else {
            boxesByPage[result.pageIndex, default: []].append(CoveringBox(id: region.id, paint: region.normalizedRect))
            coveringRectsByPage[result.pageIndex, default: []].append(region.normalizedRect)
            if let strip = result.textLayerRect { coveringStripRectsByPage[result.pageIndex, default: []].append(strip) }
        }
        appliedResultIDs.insert(result.id)

        // A PII-scan result carries its detected category —
        // stamp the region with it, so downstream surfaces (info popover,
        // long-press row, verifier term collection) see the category the
        // detector reported. Typed text/regex results have no category and
        // keep the search-match kind, where `term` is the user's query.
        let piiKind: DetectionResult.Kind = result.piiCategory
            .map { .pii($0.piiKind) } ?? .searchMatch(term: result.term)
        createdMetadata[region.id] = RegionMetadata(
            piiKind: piiKind,
            confidence: regionConfidence(for: result),
            matchedText: result.matchedText,
            recognitionLevel: result.source == .textLayer ? .fast : .accurate
        )
        createdAudit[region.id] = MatchAuditSnapshot(
            origin: .search,
            resultID: result.id,
            regionID: region.id,
            pageIndex: result.pageIndex,
            matchedText: result.matchedText,
            source: result.source,
            piiCategory: result.piiCategory,
            piiConfidence: result.piiConfidence,
            rationale: result.rationale,
            term: result.term,
            appliedAt: appliedAt,
            searchRecord: searchRecord, inkFitDegraded: result.inkFitDegraded,
            uncorrectedReadingAddition: result.isUncorrectedReadingAddition,
            additionPlacedRect: region.normalizedRect, listedRect: result.normalizedRect,
            addedBeside: result.isAddedBeside
        )
    }

    // After the loop: a box made after a result was skipped can hold it too.
    for result in skipped {
        let words = WordsUnderBox.of(skipped: result, by: id, query: searchRecord?.query.kind)
        for box in boxesByPage[result.pageIndex] ?? [] where box.holds(result) {
            wordsUnderBoxes[box.id, default: []] += words
        }
    }

    let appliedCount = createdRegions.values.reduce(0) { $0 + $1.count }
    return PreparedApply(
        createdRegions: createdRegions,
        createdMetadata: createdMetadata,
        createdAudit: createdAudit,
        appliedCount: appliedCount,
        skippedOverlaps: skippedOverlaps,
        appliedResultIDs: appliedResultIDs,
        coveredResultIDs: coveredResultIDs,
        id: id,
        wordsUnderBoxes: wordsUnderBoxes
    )
}
