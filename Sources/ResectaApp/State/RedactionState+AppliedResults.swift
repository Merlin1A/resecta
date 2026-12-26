import Foundation
import RedactionEngine

// The join between the applied-match audit and the live regions: which
// search results are applied NOW. The sheet's `appliedResultIDs` is a
// view-state copy that a later region mutation wipes (the ✓ markers); the
// Redact gate, the Home dialog, the sheet's dismiss rule and the run's
// deselection facts read this join instead, so an undone apply uncovers
// its rows and nothing else does.

extension RedactionState {

    /// The result ids whose applied region is still on its page, wherever
    /// on the page it now lies.
    var liveAppliedSearchResultIDs: Set<UUID> {
        let live = Set(regions.values.joined().map(\.id))
        return Set(appliedMatchAudit.values.lazy
            .filter { live.contains($0.regionID) }
            .map(\.resultID))
    }

    /// One search session's deselection facts in the pending set, keyed
    /// by the session's id.
    typealias RunDeselectionPart = (session: UUID, snapshot: DeselectionSnapshot)

    /// The pending deselection parts after an apply of `taken` from
    /// `search`: its facts replace its own earlier part (its unchecked list
    /// is that session's current view) or join as a new part; a session with
    /// no facts (a typed search) adds none, so a later apply keeps an
    /// earlier Scan's unchecked results. A later Scan lists each print again
    /// under a new id, so parts are compared by print (`PrintedMatches`): one
    /// in `taken` leaves the earlier parts, and an unchecked one a box already
    /// held joins only where an earlier part names it, for it is unchecked
    /// because of that box. (A print left open stays named under a neighbour's
    /// box, which may not speak for it: `RegionCoverage.vouches`.)
    func runDeselectionParts(after search: SearchState, applying taken: [SearchResult]) -> [RunDeselectionPart] {
        let takenValues = PrintedMatches(taken)
        let parts = pendingRunDeselectionParts.map { part in
            (session: part.session, snapshot: part.snapshot.keeping { !takenValues.contains($0, halfOf: .smaller) })
        }
        guard let snapshot = search.deselectionSnapshotForRun() else { return parts }
        let leftOpen = PrintedMatches(parts.flatMap(\.snapshot.items))
        let (paints, strips, beside) = coveringRectsByPage(regions, audit: appliedMatchAudit)
        let own = snapshot.keeping { item in
            leftOpen.contains(item, halfOf: .both)
                || !resultIsCovered(item, paints: paints[item.pageIndex] ?? [], strips: strips[item.pageIndex] ?? [],
                                    beside: beside[item.pageIndex] ?? [])
        }
        return parts.filter { $0.session != search.id } + [(search.id, own)]
    }

    /// The snapshot pipeline entry should record for this run: the
    /// apply-commit snapshot when one is pending (the common path — see
    /// `pendingRunDeselection`), else the live search session's, less
    /// every result a box was placed for, live or deleted since, and every
    /// later listing of its print. A delete leaves its box's record in the
    /// audit; an undone apply removes it. The strip's single Apply and
    /// the nudge's accept leave a result unticked by design, so the
    /// session's un-checked list still names it; filtering at read time
    /// keeps it off the list after its box is deleted (the user did not
    /// leave it unticked), whichever Scan's list is applied after the
    /// delete, and puts an undone apply's result back. A print
    /// two Scans left open is named once, so that its second copy excuses no
    /// other print of the same words.
    func runEntryDeselectionSnapshot() -> DeselectionSnapshot? {
        guard let snapshot = pendingRunDeselection ?? activeSearch?.deselectionSnapshotForRun() else {
            return nil
        }
        let placed = appliedMatchAudit.values
        let ids = Set(placed.map(\.resultID)), prints = PrintedMatches(boxedIn: placed)
        var named = PrintedMatches([])
        return snapshot.keeping { !ids.contains($0.id) && !prints.contains($0, halfOf: .smaller) && named.insert($0, halfOf: .smaller) }
    }

    /// The sheet's markers, derived from the live document: the results
    /// one of whose own applied regions still covers them, and the results
    /// a live region covers (`resultIsCovered`, the apply's own skip rule,
    /// over the regions that may cover them: `regionsThatMayCover(_:onPage:)`).
    /// A result whose own region was moved or resized off it reads as one
    /// never applied: covered if the page's regions cover it, else neither,
    /// so its Apply is live again. The own region's test is the one the
    /// walk uses to pick a piece's box (`walkPieceBoxes`), so the card and
    /// the highlight agree. The gates read `liveAppliedSearchResultIDs`,
    /// which still counts such a result as applied. Never stored apart
    /// from the regions, so an unrelated edit cannot wipe a marker and an
    /// undo or a redo moves it with its region.
    func derivedSearchMarkers(for results: [SearchResult]) -> (applied: Set<UUID>, covered: Set<UUID>) {
        var applied: Set<UUID> = []
        var covered: Set<UUID> = []
        for result in results {
            let pageRegions = regions[result.pageIndex] ?? []
            let ownRegionCovers = pageRegions.contains { region in
                appliedMatchAudit[region.id]?.resultID == result.id
                    && resultIsCovered(result, paints: [region.normalizedRect],
                                       strips: region.textLayerRect.map { [$0] } ?? [])
            }
            if ownRegionCovers {
                applied.insert(result.id)
            } else {
                let counted = regionsThatMayCover(result, onPage: result.pageIndex)
                if resultIsCovered(result, paints: counted.map(\.normalizedRect), strips: counted.compactMap(\.textLayerRect)) {
                    covered.insert(result.id)
                }
            }
        }
        return (applied, covered)
    }

    /// The regions of `page` that may cover `result`: all but those placed for
    /// a result listed beside the rest that may not (`BesideBox.mayCover`).
    func regionsThatMayCover(_ result: SearchResult, onPage page: Int) -> [RedactionRegion] {
        (regions[page] ?? []).filter { region in
            guard let record = appliedMatchAudit[region.id], record.addedBeside else { return true }
            return BesideBox(paint: region.normalizedRect, strip: region.textLayerRect,
                             words: record.matchedText, listedRect: record.listedRect).mayCover(result)
        }
    }

    /// Write the derived markers onto `search`, only where they changed.
    func refreshSearchMarkers(on search: SearchState) {
        let markers = derivedSearchMarkers(for: search.results)
        if search.appliedResultIDs != markers.applied { search.appliedResultIDs = markers.applied }
        if search.coveredResultIDs != markers.covered { search.coveredResultIDs = markers.covered }
    }
}

extension RedactionState.DeselectionSnapshot {
    /// Several sessions' facts as one: every part's unchecked results over
    /// the sum of the parts' result counts. Nil when there is no part.
    init?(merging parts: [Self]) {
        guard !parts.isEmpty else { return nil }
        self.init(items: parts.flatMap(\.items), totalCount: parts.reduce(0) { $0 + $1.totalCount })
    }

    /// The facts with only the items `kept` names; the total is the session's.
    func keeping(_ kept: (SearchResult) -> Bool) -> Self {
        Self(items: items.filter(kept), totalCount: totalCount)
    }
}

/// Results told apart by print, whichever run listed them: the same page and
/// words, in boxes that share half. The same words elsewhere on the page are
/// another print, and so are the lines of one match, each listed with its words.
struct PrintedMatches {
    /// What two boxes share half of when they are one print's.
    enum Share {
        /// All the two cover (the checks' own share, `DetectionSweep.subtractionOverlap`).
        case both
        /// The smaller of them. On a scanned page one Scan can list a print in
        /// the box fitted to its ink and another in the wide box the ink must
        /// lie in (`SearchResult.inkFitDegraded`), which holds the fitted one
        /// and is many times its size. Asked where a print leaves the list: a
        /// value taken off wrongly is reported, one kept wrongly goes unreported.
        case smaller
    }

    private struct Words: Hashable {
        let page: Int
        let text: String
    }

    private var listed: [Words: [(box: CGRect, match: UUID?)]] = [:]

    init(_ results: [SearchResult]) {
        for result in results { insert(result, halfOf: .both) }
    }

    init(boxedIn audit: some Sequence<MatchAuditSnapshot>) {
        for record in audit {
            guard let text = record.matchedText, let rect = record.listedRect else { continue }
            listed[Words(page: record.pageIndex, text: text), default: []].append((rect, nil))
        }
    }

    func contains(_ result: SearchResult, halfOf share: Share) -> Bool {
        let box = result.normalizedRect, size = box.width * box.height
        return (listed[Words(page: result.pageIndex, text: result.matchedText)] ?? []).contains { held in
            if let match = held.match, match == result.occurrenceID, held.box != box { return false }
            let shared = held.box.intersection(box)
            guard !shared.isNull else { return false }
            let common = shared.width * shared.height, heldSize = held.box.width * held.box.height
            let whole = switch share {
            case .both: heldSize + size - common
            case .smaller: min(heldSize, size)
            }
            return whole > 0 && common / whole >= 0.5
        }
    }

    /// Adds `result`; false when it was there already.
    @discardableResult
    mutating func insert(_ result: SearchResult, halfOf share: Share) -> Bool {
        guard !contains(result, halfOf: share) else { return false }
        listed[Words(page: result.pageIndex, text: result.matchedText), default: []].append((result.normalizedRect, result.occurrenceID))
        return true
    }
}

/// A typed search applied while a box already held every result it selected:
/// no region carries its record, so the run's re-check reads it from here
/// (`PipelineCoordinator.appliedSearches(fromRegions:audit:deselected:covered:)`).
struct CoveredSearchRecord: Equatable {
    let record: AppliedSearchRecord
    let appliedAt: Date
    let pages: Set<Int>
}

extension RedactionState {

    /// Keep the record of a search whose apply created nothing because a box
    /// already held every selected result, so the verifier still re-runs it.
    /// Noted again, the same search keeps the pages it had: they say which
    /// pages the coverage check reads.
    func noteCoveredSearch(_ record: AppliedSearchRecord?, selected: [SearchResult],
                           covered: Set<UUID>, at appliedAt: Date) {
        guard let record, !covered.isEmpty else { return }
        var pages = Set(selected.filter { covered.contains($0.id) }.map(\.pageIndex))
        for earlier in coveredSearchRecords where earlier.record.query == record.query { pages.formUnion(earlier.pages) }
        coveredSearchRecords.removeAll { $0.record.query == record.query }
        coveredSearchRecords.append(CoveredSearchRecord(record: record, appliedAt: appliedAt, pages: pages))
    }
}
