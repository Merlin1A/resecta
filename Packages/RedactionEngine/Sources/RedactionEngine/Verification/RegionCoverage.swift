import Foundation
import PDFKit

// The coverage check of the Search Re-check layer: every match an applied
// search or scan produces on the ORIGINAL page must be fully covered by the
// redaction boxes applied over it. A box that touches a match but leaves
// part of it uncovered — a box placed off its glyphs by any cause — is a
// shortfall the layer reports as a FAIL. A match no box touches is left
// unselected only when it is one of the results the user left unticked; a
// Scan match no box touches that the user did not leave unticked has no
// box (`unboxedScanMatches`), which the layer reports as ATTENTION; a typed
// search's own re-run on the output reports its untouched matches. The comparison is geometric, so it reads a
// glyph OCR cannot (a lone digit beside a black box) and is independent of
// the output's rebuilt text layer, which drops the glyphs a box clips.
// A match that wraps onto a second line is one occurrence, judged whole:
// once a search's box touches one of its line pieces, a piece left bare is
// a shortfall, not a match left unselected (`RegionCoverage+Occurrences`).

struct RegionCoverage: Sendable {

    /// One match the page's boxes cover only in part.
    struct Shortfall: Sendable, Equatable {
        let pageIndex: Int
        /// Index into the FULL request list the check ran.
        let requestIndex: Int
        /// The fraction of the match's area under the page's boxes.
        let coveredFraction: CGFloat
    }

    /// A match counts as covered at this fraction of its area: a rounding
    /// slack of two per cent, well under the fill's own safety margin on a
    /// line of ordinary height; a single uncovered glyph of an eleven-glyph
    /// term is nine per cent.
    static let coveredThreshold: CGFloat = 0.98

    /// A match under less than this fraction was not applied (no box
    /// touches it beyond a sliver).
    static let touchedThreshold: CGFloat = 0.02

    /// The sampling grid over a match rect: columns along the run of the
    /// text, rows across it — the longer side of the rect is the run, so a
    /// match set vertically is sampled along its glyphs too. Coverage by the
    /// UNION of the page's boxes, so two boxes that share one match are read
    /// together.
    static let gridColumns = 48
    static let gridRows = 6

    /// Fraction of `match` (normalized page space) under the union of
    /// `regions` on the same page. 0 for a degenerate match.
    static func coveredFraction(of match: CGRect, by regions: [RedactionRegion]) -> CGFloat {
        guard match.width > 0, match.height > 0, !regions.isEmpty else { return 0 }
        let vertical = match.height > match.width
        let along = gridColumns
        let across = gridRows
        var covered = 0
        for a in 0..<across {
            let acrossOffset = (CGFloat(a) + 0.5) / CGFloat(across)
            for b in 0..<along {
                let alongOffset = (CGFloat(b) + 0.5) / CGFloat(along)
                let point = vertical
                    ? CGPoint(x: match.minX + match.width * acrossOffset, y: match.minY + match.height * alongOffset)
                    : CGPoint(x: match.minX + match.width * alongOffset, y: match.minY + match.height * acrossOffset)
                if regions.contains(where: { contains(point, $0) }) { covered += 1 }
            }
        }
        return CGFloat(covered) / CGFloat(gridRows * gridColumns)
    }

    /// A box the search placed (a typed search's match or a scan's item);
    /// a manual box or a face box is the user's own placement.
    static func isSearchPlaced(_ region: RedactionRegion) -> Bool {
        switch region.source {
        case .searchMatch, .detectedPII: true
        case .manual, .detectedFace: false
        }
    }

    /// One re-run match on a page: the request it came from, its rect,
    /// and the term the searcher reported for it (a typed search's term, a
    /// scan's category name) — the term an applied box records — and the
    /// occurrence it is a line piece of, for a match that wraps.
    struct PageMatch: Equatable {
        let requestIndex: Int
        let rect: CGRect
        var term: String = ""
        var occurrence: UUID? = nil
        /// A Scan result the user left unselected at the apply (one of the
        /// request's `deselected`): no box was placed for it.
        var unselected: Bool = false
        /// A match of an applied Scan (not a typed search): untouched and
        /// not unselected, it has no box (`unboxedScanMatches`).
        var isScan: Bool = false
        /// A line of the match that holds a printed character got no box
        /// (`SearchResult.dropsALine`).
        var dropsALine: Bool = false
    }

    /// Whether `region` is a box a search or scan placed for a match of
    /// `term` (a re-run match's term: a typed search's term, a scan's
    /// category name): a search box records its term, a detected item its
    /// kind. A manual or face box was placed by no search.
    static func placed(_ region: RedactionRegion, forTerm term: String) -> Bool {
        switch region.source {
        case .searchMatch(let placed, _):
            return placed.lowercased() == term.lowercased()
        case .detectedPII(let kind, _):
            return PIICategory(rawValue: term)?.piiKind == kind
        case .manual, .detectedFace:
            return false
        }
    }

    /// Whether `match` can speak for `region` in the two excuses below: a
    /// box a search or scan placed speaks only through a match of the term
    /// or category it records, and never through a match the user left
    /// unselected (no box was placed for it), so neither another category's
    /// match nor an unticked one lying under it makes it a neighbour's box
    /// or keeps it from reading as drifted; a manual or face box records no
    /// term and any match it covers speaks for it.
    static func vouches(_ match: PageMatch, for region: RedactionRegion) -> Bool {
        isSearchPlaced(region) ? placed(region, forTerm: match.term) && !match.unselected : true
    }

    /// Marks, one to one, the re-run matches the request's unselected Scan
    /// results stand for, by the Detection Sweep's pairing: same page and
    /// category, the same text, else a box overlap of at least
    /// `DetectionSweep.subtractionOverlap`; text first, then the larger
    /// overlap. `read` lists this request's matches as (page, index into
    /// that page's matches, category, text).
    static func markUnselected(
        _ deselected: [SearchResult], read: [(page: Int, index: Int, category: PIICategory?, text: String)],
        in matchesByPage: inout [Int: [PageMatch]]
    ) {
        var taken = Set<Int>()
        // An addition of Scan's uncorrected reading is not in the re-run, so
        // it stands for none of its matches.
        for left in deselected where !left.isUncorrectedReadingAddition {
            let leftText = DetectionSweep.pairingText(left.matchedText)
            var best: (position: Int, byText: Bool, overlap: CGFloat)?
            for (position, item) in read.enumerated()
            where !taken.contains(position) && item.page == left.pageIndex && item.category == left.piiCategory {
                guard let match = matchesByPage[item.page]?[item.index] else { continue }
                let overlap = DetectionSweep.intersectionOverUnion(match.rect, left.normalizedRect)
                let byText = DetectionSweep.pairingText(item.text) == leftText
                guard byText || overlap >= DetectionSweep.subtractionOverlap else { continue }
                if let current = best,
                   !((byText && !current.byText) || (byText == current.byText && overlap > current.overlap)) {
                    continue
                }
                best = (position, byText, overlap)
            }
            if let best {
                taken.insert(best.position)
                let item = read[best.position]
                matchesByPage[item.page]?[item.index].unselected = true
            }
        }
    }

    /// The shortfalls on one page, from every applied request's matches
    /// there and the boxes on the page. A match the boxes cover at least
    /// `coveredThreshold` is covered. A match touched between the two
    /// thresholds is a shortfall — unless the boxes on it that are not
    /// neighbours' boxes cover, read together, less than `touchedThreshold`
    /// of it, so many thin boxes drawn over one match count as one. A
    /// neighbour's box covers another match on the page at
    /// `coveredThreshold` that `vouches` for it (grazing a match left
    /// unselected, it is not a box placed for it). A match no box touches
    /// is not a shortfall — unless the page also carries a search-placed
    /// box that touches no match of its own term or category (`vouches`): a
    /// box placed for a match and drifted clear of it; each such box pairs with
    /// one untouched match OF THE TERM IT RECORDS, in request then page
    /// order, as a shortfall — a box placed for one term never vouches for
    /// another term's match left unselected. The `settled` line pieces of
    /// occurrences the occurrence rule judged are not judged again, but
    /// still count as the matches a box touches or covers.
    static func pageShortfalls(
        page: Int, matches: [PageMatch], boxes: [RedactionRegion], settled: [PageMatch] = []
    ) -> [Shortfall] {
        pageJudgement(page: page, matches: matches, boxes: boxes, settled: settled).shortfalls
    }

    /// One page's judgement: its shortfalls (`pageShortfalls`), how many of
    /// its matches no box touches, and the Scan matches among those that no
    /// drifted box paired with and the user did not leave unticked — matches
    /// with no box at all.
    struct PageJudgement: Equatable {
        var shortfalls: [Shortfall] = []
        var untouched = 0
        var unboxedScan = 0
        /// Those matches: a wrapped match, and one both of two scans' re-runs return,
        /// is counted once (`tallyUnboxed`).
        var unboxedScanMatches: [PageMatch] = []
        /// Matches the boxes graze that only neighbours' boxes touch (any
        /// others under `touchedThreshold` together): excused as no
        /// shortfall, never counted as covered.
        var excused = 0
    }

    static func pageJudgement(
        page: Int, matches: [PageMatch], boxes: [RedactionRegion], settled: [PageMatch] = []
    ) -> PageJudgement {
        guard !boxes.isEmpty, !matches.isEmpty else { return PageJudgement() }
        var found: [Shortfall] = []
        var untouched: [(Int, PageMatch, CGFloat)] = []
        var excused: [PageMatch] = []
        let all = matches + settled
        let touches: [[Bool]] = all.map { match in boxes.map { coveredFraction(of: match.rect, by: [$0]) >= touchedThreshold } }
        let covers: [[Bool]] = all.map { match in boxes.map { coveredFraction(of: match.rect, by: [$0]) >= coveredThreshold } }
        var droppedOccurrences = Set<UUID>()
        for (m, match) in matches.enumerated() {
            let fraction = coveredFraction(of: match.rect, by: boxes)
            if fraction >= coveredThreshold {
                // Its boxed lines are covered, but a line of it that holds a
                // printed character has no box: short once per match.
                if match.dropsALine, !match.unselected, match.occurrence.map({ droppedOccurrences.insert($0).inserted }) ?? true {
                    found.append(Shortfall(pageIndex: page, requestIndex: match.requestIndex, coveredFraction: fraction))
                }
                continue
            }
            if fraction >= touchedThreshold {
                let own = boxes.indices.filter { b in
                    !all.indices.contains { $0 != m && covers[$0][b] && vouches(all[$0], for: boxes[b]) }
                }
                if coveredFraction(of: match.rect, by: own.map { boxes[$0] }) >= touchedThreshold {
                    found.append(Shortfall(pageIndex: page, requestIndex: match.requestIndex, coveredFraction: fraction))
                } else {
                    excused.append(match)
                }
            } else {
                untouched.append((m, match, fraction))
            }
        }
        let driftedBoxes = boxes.indices.filter { b in
            isSearchPlaced(boxes[b]) && !all.indices.contains { touches[$0][b] && vouches(all[$0], for: boxes[b]) }
        }
        var ordered = untouched.sorted {
            ($0.1.requestIndex, $0.1.rect.minY, $0.1.rect.minX) < ($1.1.requestIndex, $1.1.rect.minY, $1.1.rect.minX)
        }
        for b in driftedBoxes {
            guard let pick = ordered.firstIndex(where: { placed(boxes[b], forTerm: $0.1.term) }) else { continue }
            let (_, match, fraction) = ordered.remove(at: pick)
            found.append(Shortfall(pageIndex: page, requestIndex: match.requestIndex, coveredFraction: fraction))
        }
        // A Scan match only neighbours' boxes graze has no box of its own:
        // the excuse holds for it only when it was left unticked.
        let unboxed = ordered.map(\.1).filter { $0.isScan && !$0.unselected }
            + excused.filter { $0.isScan && !$0.unselected }
        return PageJudgement(shortfalls: found, untouched: untouched.count, unboxedScan: unboxed.count,
                             unboxedScanMatches: unboxed, excused: excused.count)
    }

    private static func contains(_ point: CGPoint, _ region: RedactionRegion) -> Bool {
        region.normalizedRect.contains(point)
    }

    /// What the re-run found: the partly covered matches, and the pages the
    /// searcher could not read for a request whose boxes they carry — an
    /// unread page is never a page with no match.
    struct Outcome: Sendable, Equatable {
        let shortfalls: [Shortfall]
        /// 0-based, sorted, deduplicated: a page with boxes (within the
        /// request's `appliedPages` when it names any) that the searcher
        /// reported it could not read — a render over the OCR pixel caps,
        /// OCR that did not run, an OCR read that returned no line over ink,
        /// a scanned page left unread with OCR off, a text page whose
        /// counted picture is left unread with OCR off, a page it could not
        /// open, a pattern that ran out of time on it, or a pattern the
        /// safety gate refused.
        let unreadPages: [Int]
        /// How many re-run matches on pages with boxes were compared.
        let comparedMatches: Int
        /// How many of those no box touches (unticked, paired with a
        /// drifted box, or with no box): compared, but never covered.
        var untouchedMatches = 0
        /// How many of those only neighbours' boxes graze (excused as no
        /// shortfall): compared, but never covered.
        var excusedMatches = 0
        /// Applied Scan matches with no box of their own that the user did
        /// not leave unticked: no box touches them and no drifted box paired
        /// with them, or only neighbours' boxes graze them; on a page the
        /// compare skips, no box touches them.
        var unboxedScanMatches = 0
        /// Their pages: 0-based, sorted.
        var unboxedPages: [Int] = []
    }

    /// Re-run every applied request (never the run's sweep) on `source` with
    /// the request's own options and compare each result's rect, clamped to
    /// the page, with the boxes applied on its page. Pages outside a
    /// request's `appliedPages` (when it names any) are not read. A page the
    /// searcher could not read is reported in `unreadPages`, never passed
    /// by silence: the searcher's own coverage and timeout sinks say which
    /// pages it read and why it could not read one, and a re-run that
    /// reached the searcher's result cap leaves the page before the one it
    /// stopped on, that page and every later page unread. A cancellation
    /// throws: a re-run cut short is never an outcome.
    static func check(
        source: SendablePDFDocument,
        requests: [SearchRecheckRequest],
        regions: [Int: [RedactionRegion]]
    ) async throws -> Outcome {
        // The boxes placed for results Scan's uncorrected reading added are
        // left out: the re-run does not read that way, so no match speaks for
        // them, and on their own they could excuse a neighbour's match or keep
        // a drifted box from pairing with it. What is judged is the page with
        // the boxes Scan would have placed without that reading. For the same
        // reason the check never sees the text such a box was placed for: a
        // box moved off that text leaves it bare, and no re-run match is
        // there to say so. Every box is still painted, so the occurrence
        // rule measures a line piece against all of them (`painted`).
        let painted = regions
        let placedForAdditions = requests.reduce(into: Set<UUID>()) { $0.formUnion($1.placedForAdditions) }
        let regions = placedForAdditions.isEmpty ? regions
            : regions.mapValues { $0.filter { !placedForAdditions.contains($0.id) } }
        var unread = Set<Int>()
        // The pages' text-layer status as the search read it, so a page is
        // re-run the way the search that placed its boxes ran: a scanned or
        // header-only page through OCR, not through its sparse text layer,
        // and a page whose text layer the search cannot read (garbled, or
        // with no geometry: `unreadableForSearch`) as `.sparse` too, as the
        // search routes it, not through the layer that holds none of its
        // words.
        var status: [Int: TextLayerStatus] = [:]
        for index in 0..<source.document.pageCount {
            if let page = source.document.page(at: index) {
                let detected = TextLayerDetector.detectTextLayer(page)
                status[index] = detected == .rich && TextLayerDetector.unreadableForSearch(page) ? .sparse : detected
            }
        }
        let searcher = DocumentSearcher(textLayerStatusByPage: status)
        let pagesWithRegions = Set(regions.filter { !$0.value.isEmpty }.keys)
        var matchesByPage: [Int: [PageMatch]] = [:]
        // Every line piece of a wrapping occurrence, across pages: a piece
        // off the pages compared still counts when another piece of its
        // occurrence is compared, so the occurrence is judged whole.
        var pieces: [PlacedPiece] = []
        // An applied Scan's matches the compare skips (a page that is not
        // one of the request's applied pages, or that has no box): a box
        // deleted after the apply takes its page out of the applied pages
        // when it was that scan's only box there, so these are still judged
        // for a box (`unboxedOffPage`): only one the boxes there cover is
        // left alone.
        var skippedScan: [PlacedPiece] = []
        var unselectedOccurrences = Set<UUID>()
        for (index, request) in requests.enumerated() where request.origin == .applied {
            try Task.checkCancellation()
            let configuration = request.record.scanConfiguration
            await searcher.setThresholdVector(configuration?.thresholdVector)
            await searcher.setUserTerms(configuration?.userTermsIndex)
            // The re-run lists the matches Scan listed before its uncorrected
            // reading: a match only that reading lists could excuse a box that
            // drifted off its own match, and its extra results could move the
            // result limit past a later page's match.
            await searcher.setReadsUncorrectedOCRLine(false)
            // The pages this request's boxes sit on: where an unread page
            // means a match may be uncovered.
            let candidates = request.appliedPages.isEmpty
                ? pagesWithRegions : pagesWithRegions.intersection(request.appliedPages)
            // The searcher reports per page how it read the page or why it
            // could not; a timeout or a refused pattern reports through its
            // own sink. Installed fresh per request so nothing crosses over.
            let reads = PageReadLog()
            await searcher.setPageCoverageSink { coverage in reads.record(coverage) }
            // A scanned page (`.sparse`/`.none`) re-run with OCR off is read
            // by nothing and reports only through this sink: unread. So does
            // a text page carrying a picture the image census counts: its
            // text layer is read, but the picture, which may hold words the
            // layer does not, is read by nothing (`hybridOCRLeg`).
            await searcher.setScannedRegionNotAnalyzedSink { page in reads.notAnalysed(page) }
            await searcher.setRegexTimeoutSink { page in reads.timedOut(page) }
            await searcher.setUserTermsTimeoutSink { page, _ in reads.timedOut(page) }
            await searcher.setRegexRejectionSink { _ in reads.refused() }
            let stream = searcher.search(source, mode: request.record.query.searchMode, progress: { _, _ in })
            var strays: [PlacedPiece] = []
            var comparedOccurrences = Set<UUID>()
            // Every match the re-run yields counts toward the searcher's
            // cap, boxed or not, on any page, once however many lines it
            // runs over (the searcher counts matches, `emitCapped`); the
            // last page one came from is where a capped re-run stopped. The
            // results Scan lists beside the rest have a limit of their own.
            var yielded: [SearchResult.ScanLimit: Set<UUID>] = [:]
            var lastPage: [SearchResult.ScanLimit: Int] = [:]
            // This request's compared matches, for its unselected results.
            var read: [(page: Int, index: Int, category: PIICategory?, text: String)] = []
            var skippedByPage: [Int: [PageMatch]] = [:]
            var skippedRead: [(page: Int, index: Int, category: PIICategory?, text: String)] = []
            for await result in stream {
                try Task.checkCancellation()
                yielded[result.scanLimit, default: []].insert(DocumentSearcher.occurrenceKey(result))
                lastPage[result.scanLimit] = max(lastPage[result.scanLimit, default: 0], result.pageIndex)
                // A match with no box has nothing to measure a box's cover
                // against; the Search Re-check counts it as remaining.
                guard result.hasBox else { continue }
                let match = PageMatch(
                    requestIndex: index, rect: result.normalizedRect.clampedToNormalized(),
                    term: result.term, occurrence: result.occurrenceID,
                    isScan: request.record.query.isScan, dropsALine: result.dropsALine)
                let onAppliedPage = request.appliedPages.isEmpty || request.appliedPages.contains(result.pageIndex)
                guard onAppliedPage, !(regions[result.pageIndex] ?? []).isEmpty else {
                    if result.occurrenceID != nil { strays.append(PlacedPiece(page: result.pageIndex, match: match)) }
                    if match.isScan {
                        skippedByPage[result.pageIndex, default: []].append(match)
                        skippedRead.append((result.pageIndex, skippedByPage[result.pageIndex]!.count - 1,
                                            result.piiCategory, result.matchedText))
                    }
                    continue
                }
                matchesByPage[result.pageIndex, default: []].append(match)
                read.append((result.pageIndex, matchesByPage[result.pageIndex]!.count - 1, result.piiCategory, result.matchedText))
                if let occurrence = result.occurrenceID {
                    comparedOccurrences.insert(occurrence)
                    pieces.append(PlacedPiece(page: result.pageIndex, match: match))
                }
            }
            pieces.append(contentsOf: strays.filter { $0.match.occurrence.map(comparedOccurrences.contains) ?? false })
            // A match the user left unselected speaks for no box (`vouches`).
            markUnselected(request.deselected, read: read, in: &matchesByPage)
            // The skipped pages' matches pair with the same list, one to one:
            // a page's matches are all compared or all skipped, and a result
            // pairs only on its own page.
            markUnselected(request.deselected, read: skippedRead, in: &skippedByPage)
            for (page, matches) in skippedByPage {
                skippedScan.append(contentsOf: matches.map { PlacedPiece(page: page, match: $0) })
            }
            for match in Array(matchesByPage.values.joined()) + Array(skippedByPage.values.joined())
            where match.requestIndex == index && match.unselected {
                if let occurrence = match.occurrence { unselectedOccurrences.insert(occurrence) }
            }
            await searcher.setPageCoverageSink(nil)
            await searcher.setScannedRegionNotAnalyzedSink(nil)
            await searcher.setRegexTimeoutSink(nil)
            await searcher.setUserTermsTimeoutSink(nil)
            await searcher.setRegexRejectionSink(nil)
            unread.formUnion(reads.unreadPages(among: candidates))
            // A re-run that reached the cap stopped part-way: the page it
            // stopped on and every page after it were not read whole, and a
            // page never reached reports nothing to the sinks. The page
            // before is not read whole either: a phrase that runs from it
            // into the page the re-run stopped on is listed after that page's
            // own matches, so its piece there is never yielded. The searcher
            // walks pages in order, so the pages before those were read.
            // So does one that reached its other limit, for those results.
            for (limit, matches) in yielded where matches.count >= DocumentSearcher.resultCap {
                unread.formUnion(candidates.filter { $0 >= lastPage[limit, default: 0] - 1 })
            }
        }
        let occurrences = occurrenceShortfalls(pieces: pieces, regions: regions, painted: painted)
        var found = occurrences.shortfalls
        var untouched = 0
        var excused = 0
        var unboxedPieces: [(page: Int, occurrence: UUID?, rect: CGRect)] = []
        for page in matchesByPage.keys.sorted() {
            let onPage = matchesByPage[page] ?? []
            let isSettled = { (match: PageMatch) in match.occurrence.map(occurrences.settled.contains) ?? false }
            let judged = pageJudgement(
                page: page, matches: onPage.filter { !isSettled($0) }, boxes: regions[page] ?? [],
                settled: onPage.filter(isSettled))
            found.append(contentsOf: judged.shortfalls)
            untouched += judged.untouched
            excused += judged.excused
            unboxedPieces += judged.unboxedScanMatches.map { (page, $0.occurrence, $0.rect) }
        }
        unboxedPieces += unboxedOffPage(skippedScan, regions: regions, settled: occurrences.settled)
            .map { ($0.page, $0.match.occurrence, $0.match.rect) }
        let (unboxed, unboxedPages) = tallyUnboxed(unboxedPieces, unselected: unselectedOccurrences)
        let compared = matchesByPage.values.reduce(0) { $0 + $1.count }
        return Outcome(shortfalls: found, unreadPages: unread.sorted(), comparedMatches: compared,
                       untouchedMatches: untouched, excusedMatches: excused,
                       unboxedScanMatches: unboxed, unboxedPages: unboxedPages)
    }

    /// The skipped Scan matches with no box: not left unticked, not covered
    /// by the boxes on their page at the covered threshold (any box judged
    /// there: a hand-drawn box over a match is a box; a box that only grazes
    /// it is not), and not a line piece of an occurrence the occurrence rule
    /// settled (one judged there for how far it is covered).
    static func unboxedOffPage(
        _ skipped: [PlacedPiece], regions: [Int: [RedactionRegion]], settled: Set<UUID>
    ) -> [PlacedPiece] {
        skipped.filter { piece in
            !piece.match.unselected
                && !(piece.match.occurrence.map(settled.contains) ?? false)
                && coveredFraction(of: piece.match.rect, by: regions[piece.page] ?? []) < coveredThreshold
        }
    }

    /// The count of matches with no box and their pages, from their line
    /// pieces: a wrapped match (pieces sharing an occurrence id) counts once,
    /// none whose occurrence has a piece left unticked counts, and one match
    /// both of two applied scans' re-runs return counts once per place on the page
    /// (pieces overlapping by half or more).
    static func tallyUnboxed(
        _ pieces: [(page: Int, occurrence: UUID?, rect: CGRect)], unselected: Set<UUID>
    ) -> (count: Int, pages: [Int]) {
        var seen = Set<UUID>()
        var places: [(page: Int, rect: CGRect)] = []
        var count = 0
        var pages = Set<Int>()
        for piece in pieces {
            if let occurrence = piece.occurrence {
                guard !unselected.contains(occurrence) else { continue }
                guard seen.insert(occurrence).inserted else { pages.insert(piece.page); continue }
            }
            let samePlace = places.contains {
                $0.page == piece.page && DetectionSweep.intersectionOverUnion($0.rect, piece.rect) >= 0.5
            }
            places.append((piece.page, piece.rect))
            pages.insert(piece.page)
            if !samePlace { count += 1 }
        }
        return (count, pages.sorted())
    }

    /// The per-request record of what the searcher said about each page.
    /// A page may report more than once (the multi-term OCR path runs per
    /// term); one unread report makes the page unread.
    private final class PageReadLog: @unchecked Sendable {
        private let lock = NSLock()
        private var unread = Set<Int>()
        private var patternRefused = false

        func record(_ coverage: PageSearchCoverage) {
            switch coverage.route {
            case .textLayer:
                break
            case .ocr:
                // An accurate read that returned no line over ink read
                // nothing the check can compare: unread, as the search's own
                // account counts it (`AccountOfWhatWasRead`). A blank read
                // (no ink) is a page with nothing on it.
                if coverage.emptyRead == .ink {
                    lock.lock(); unread.insert(coverage.pageIndex); lock.unlock()
                }
            case .ocrSkippedOversize, .ocrUnavailable, .unopenable:
                lock.lock(); unread.insert(coverage.pageIndex); lock.unlock()
            }
        }

        func timedOut(_ page: Int) {
            lock.lock(); unread.insert(page); lock.unlock()
        }

        func notAnalysed(_ page: Int) {
            lock.lock(); unread.insert(page); lock.unlock()
        }

        func refused() {
            lock.lock(); patternRefused = true; lock.unlock()
        }

        /// The candidate pages the request could not be re-run on: every
        /// one when the pattern was refused, else those reported unread.
        func unreadPages(among candidates: Set<Int>) -> Set<Int> {
            lock.lock(); defer { lock.unlock() }
            return patternRefused ? candidates : unread.intersection(candidates)
        }
    }
}
