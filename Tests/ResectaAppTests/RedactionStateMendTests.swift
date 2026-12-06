import Testing
import Foundation
import CoreGraphics
@testable import ResectaApp
import RedactionEngine

// Mend as you go: in the walk on the small card, a result's box is the box
// that is selected. A result's boxes are found piece by piece (an applied
// piece's own region, else the region that covers it by the app's rule);
// every parking focus selects them; an Apply from the card selects the box
// it made; the selected box stands in for its piece's highlight and, when
// every piece is shown so, for the ring; and the selection line a walk's
// write would speak is held once.
@Suite("Mend as you go", .tags(.search))
@MainActor
struct RedactionStateMendTests {

    /// A search on a document with a box list, the editor's undo, and the
    /// walk's current result.
    @MainActor
    final class Desk {
        let redaction = RedactionState()
        let search = SearchState(defaults: makeScratchDefaults().0)
        let undo = makeUndoManager()

        init(_ results: [SearchResult]) {
            search.results = results
            redaction.activeSearch = search
        }

        func current(_ result: SearchResult) {
            search.currentResultIndex = search.index(of: result.id)
        }

        @discardableResult
        func apply(_ result: SearchResult) async -> RedactionState.ApplyOutcome? {
            undo.beginUndoGrouping()
            let outcome = await redaction.applyFindings(.searchResult(id: result.id), undoManager: undo)
            undo.endUndoGrouping()
            return outcome
        }

        /// The card's Apply on the current result, as the sheet's Task runs it.
        func cardApply(_ result: SearchResult, pageInView: Int = 0) async {
            guard let outcome = await apply(result) else { return }
            redaction.selectAfterCardApply(resultID: result.id, outcome: outcome, in: search, pageInView: pageInView)
        }

        /// A box drawn by hand.
        @discardableResult
        func box(_ rect: CGRect, page: Int = 0) -> UUID {
            let region = RedactionRegion(id: UUID(), normalizedRect: rect, source: .manual)
            redaction.addRegion(region, page: page, undoManager: nil)
            return region.id
        }

        /// The region the Apply of `piece` made.
        func region(of piece: SearchResult) -> UUID? {
            redaction.appliedMatchAudit.first { $0.value.resultID == piece.id }?.key
        }

        /// The page-change notice's prune, as the coordinator runs it
        /// (`PDFViewCoordinator.setupObservers`): the selection keeps only
        /// the boxes on the page in view, written only when that changes it.
        func prune(toPage index: Int) {
            let visible = redaction.selectedRegionIDs.filter { redaction.pageIndex(for: $0) == index }
            if visible != redaction.selectedRegionIDs {
                redaction.selectedRegionIDs = visible
            }
        }

        func facts() -> EditorAnnouncementObservers.SelectionFacts {
            .init(selected: redaction.selectedRegionIDs.count,
                  regions: redaction.regions.values.reduce(0) { $0 + $1.count })
        }

        /// One change as the observer sees it: nil when the facts did not
        /// change (no fire); else the fire's line, after reading and
        /// clearing the hold first, as the observer does.
        func observe(voiceOver: Bool = true, _ change: () async -> Void) async -> String?? {
            let old = facts()
            await change()
            let new = facts()
            guard new != old else { return .none }
            let held = redaction.walkSelection
            redaction.walkSelection = nil
            return .some(EditorAnnouncementObservers.selectionLine(
                old: old, new: new, held: held, selected: redaction.selectedRegionIDs,
                voiceOverRunning: voiceOver, editing: true))
        }
    }

    static func line(_ x: CGFloat, _ y: CGFloat, page: Int = 0, occurrence: UUID? = nil,
                     strip: CGRect? = nil, hasBox: Bool = true) -> SearchResult {
        SearchResult(pageIndex: page, normalizedRect: hasBox ? CGRect(x: x, y: y, width: 0.2, height: 0.03) : .zero,
                     matchedText: "Amount", contextSnippet: "…Amount…", source: .textLayer, term: "Amount",
                     occurrenceID: occurrence, textLayerRect: strip, hasBox: hasBox)
    }

    /// A match wrapped over two lines of one page.
    static func wrapped(page2: Int = 0) -> (SearchResult, SearchResult) {
        let occurrence = UUID()
        return (line(0.6, 0.5, occurrence: occurrence), line(0.1, 0.46, page: page2, occurrence: occurrence))
    }

    static func around(_ result: SearchResult, by margin: CGFloat = 0.01) -> CGRect {
        result.normalizedRect.insetBy(dx: -margin, dy: -margin)
    }

    // MARK: - Host 1: a result's boxes

    @Test("A result's boxes: its own region, both lines of a wrapped match, a half-applied one, this page of a seam, none")
    func walkBoxesPieceByPiece() async throws {
        let one = Self.line(0.1, 0.8)
        let desk = Desk([one])
        await desk.apply(one)
        #expect(desk.redaction.walkBoxes(forResult: one.id, in: desk.search, onPage: 0) == [try #require(desk.region(of: one))])

        let (lead, next) = Self.wrapped()
        let wrap = Desk([lead, next])
        await wrap.apply(lead)
        let both = Set([try #require(wrap.region(of: lead)), try #require(wrap.region(of: next))])
        #expect(wrap.redaction.walkBoxes(forResult: lead.id, in: wrap.search, onPage: 0) == both)

        let (coveredLead, appliedNext) = Self.wrapped()
        let half = Desk([coveredLead, appliedNext])
        let drawn = half.box(Self.around(coveredLead))
        await half.apply(coveredLead)
        #expect(half.region(of: coveredLead) == nil, "the covered piece made no region")
        #expect(half.redaction.walkBoxes(forResult: coveredLead.id, in: half.search, onPage: 0)
                == [drawn, try #require(half.region(of: appliedNext))])

        let (seamLead, seamNext) = Self.wrapped(page2: 1)
        let seam = Desk([seamLead, seamNext])
        await seam.apply(seamLead)
        #expect(seam.redaction.walkBoxes(forResult: seamLead.id, in: seam.search, onPage: 0) == [try #require(seam.region(of: seamLead))])
        #expect(seam.redaction.walkBoxes(forResult: seamLead.id, in: seam.search, onPage: 1) == [try #require(seam.region(of: seamNext))])

        let bare = Desk([Self.line(0.1, 0.2)])
        #expect(bare.redaction.walkBoxes(forResult: bare.search.results[0].id, in: bare.search, onPage: 0).isEmpty)
    }

    // MARK: - Host 2: a piece's covering region

    @Test("A piece's covering region: one box, the smaller of two, never a box that misses the strip or only overlaps")
    func coveringRegionByTheAppsRule() throws {
        let piece = Self.line(0.3, 0.5)
        let desk = Desk([piece])
        let large = desk.box(Self.around(piece, by: 0.05))
        #expect(desk.redaction.coveringRegionID(of: piece, onPage: 0) == large)
        let small = desk.box(Self.around(piece, by: 0.01))
        #expect(desk.redaction.coveringRegionID(of: piece, onPage: 0) == small, "the smaller of two")

        let stripped = Self.line(0.3, 0.5, strip: CGRect(x: 0.3, y: 0.44, width: 0.2, height: 0.12))
        let strip = Desk([stripped])
        strip.box(Self.around(stripped, by: 0.005))
        #expect(strip.redaction.coveringRegionID(of: stripped, onPage: 0) == nil,
                "a box that holds the rectangle but not the text-layer strip does not cover")

        let beside = Desk([piece])
        beside.box(CGRect(x: 0.35, y: 0.49, width: 0.4, height: 0.05))
        #expect(beside.redaction.coveringRegionID(of: piece, onPage: 0) == nil, "overlapping, not holding")
    }

    // MARK: - Host 3: the follow

    @Test("The follow selects the current result's box, its covering box, or nothing")
    func followWalkSelectsTheTarget() async throws {
        let applied = Self.line(0.1, 0.8)
        let covered = Self.line(0.1, 0.6)
        let open = Self.line(0.1, 0.4)
        let other = Self.line(0.1, 0.7, page: 1)
        let desk = Desk([applied, covered, open, other])
        await desk.apply(applied)
        let appliedBox = try #require(desk.region(of: applied))
        let coveringBox = desk.box(Self.around(covered))
        let otherBox = desk.box(Self.around(other), page: 1)

        desk.current(applied)
        desk.redaction.followWalk(desk.search, pageInView: 0)
        #expect(desk.redaction.selectedRegionIDs == [appliedBox], "case 1: an applied result's box")
        desk.current(covered)
        desk.redaction.followWalk(desk.search, pageInView: 0)
        #expect(desk.redaction.selectedRegionIDs == [coveringBox], "case 2: the covering box")
        desk.current(open)
        desk.redaction.followWalk(desk.search, pageInView: 0)
        #expect(desk.redaction.selectedRegionIDs.isEmpty, "case 3: the last box let go")
        desk.current(other)
        desk.redaction.followWalk(desk.search, pageInView: 1)
        #expect(desk.redaction.selectedRegionIDs == [otherBox], "case 10: across pages, the new page's box")
        desk.search.currentResultIndex = nil
        desk.redaction.followWalk(desk.search, pageInView: 1)
        #expect(desk.redaction.selectedRegionIDs.isEmpty, "no current result: nothing")
    }

    @Test("With the unapplied filter on, the step lands in scope and the selection follows it")
    func followWalkUnderTheFilter() async throws {
        let first = Self.line(0.1, 0.8)
        let second = Self.line(0.1, 0.6)
        let desk = Desk([first, second])
        desk.current(first)
        await desk.cardApply(first)
        desk.redaction.refreshSearchMarkers(on: desk.search)
        desk.search.appliedFilter = .unapplied
        desk.search.walkToNext(fromPage: 0)
        #expect(desk.search.currentResult?.id == second.id, "case 13: the first match in scope")
        desk.redaction.followWalk(desk.search, pageInView: 0)
        #expect(desk.redaction.selectedRegionIDs.isEmpty, "the unapplied match has no box")
    }

    @Test("With the applied filter on, pulling the current box off its word takes it out of scope, and the step lands in scope")
    func appliedFilterAfterAPull() async throws {
        let results = [Self.line(0.1, 0.8), Self.line(0.1, 0.6), Self.line(0.1, 0.4)]
        let desk = Desk(results)
        for result in results {
            desk.current(result)
            await desk.cardApply(result)
        }
        desk.redaction.refreshSearchMarkers(on: desk.search)
        desk.search.appliedFilter = .applied
        desk.current(results[1])
        let pulled = try #require(desk.region(of: results[1]))
        let word = results[1].normalizedRect
        desk.redaction.resizeRegion(pulled, page: 0, newRect: CGRect(x: word.minX, y: word.minY, width: word.width / 2,
                                                                    height: word.height), undoManager: nil)
        desk.redaction.refreshSearchMarkers(on: desk.search)
        #expect(desk.search.appliedResultIDs == [results[0].id, results[2].id], "the pulled one leaves the scope")

        desk.search.walkToNext(fromPage: 0)
        let landed = try #require(desk.search.currentResult)
        #expect(desk.search.appliedResultIDs.contains(landed.id), "the step lands on a match in scope")
        desk.redaction.followWalk(desk.search, pageInView: 0)
        #expect(desk.redaction.selectedRegionIDs == [try #require(desk.region(of: landed))], "and selects its box")
    }

    // MARK: - Host 4: after an Apply from the card

    @Test("The rule: a region made for some piece, and the result still current")
    func selectsAfterCardApplyRule() {
        let id = UUID(), next = UUID(), later = UUID()
        #expect(RedactionState.selectsAfterCardApply(resultID: id, pieceIDs: [id, next], appliedResultIDs: [next], currentResultID: id))
        #expect(RedactionState.selectsAfterCardApply(resultID: id, pieceIDs: [id], appliedResultIDs: [id], currentResultID: id))
        #expect(!RedactionState.selectsAfterCardApply(resultID: id, pieceIDs: [id], appliedResultIDs: [], currentResultID: id))
        #expect(!RedactionState.selectsAfterCardApply(resultID: id, pieceIDs: [id], appliedResultIDs: [id], currentResultID: later))
    }

    @Test("A card Apply selects its box, both of a wrapped match, both of a half-covered one either way")
    func selectAfterCardApplySelects() async throws {
        let one = Self.line(0.1, 0.8)
        let desk = Desk([one])
        desk.current(one)
        await desk.cardApply(one)
        #expect(desk.redaction.selectedRegionIDs == [try #require(desk.region(of: one))], "case 4")

        let (lead, next) = Self.wrapped()
        let wrap = Desk([lead, next])
        wrap.current(lead)
        await wrap.cardApply(lead)
        #expect(wrap.redaction.selectedRegionIDs.count == 2, "case 9: both lines")

        for coveredIsLead in [true, false] {
            let (a, b) = Self.wrapped()
            let half = Desk([a, b])
            let drawn = half.box(Self.around(coveredIsLead ? a : b))
            half.current(a)
            await half.cardApply(a)
            let made = try #require(half.region(of: coveredIsLead ? b : a))
            #expect(half.redaction.selectedRegionIDs == [drawn, made], "case 3d, the covered piece the lead: \(coveredIsLead)")
        }
    }

    @Test("A card Apply leaves the selection when nothing was made or the walk moved on, and keeps to the page in view")
    func selectAfterCardApplyLeaves() async throws {
        let bare = Self.line(0, 0, hasBox: false)
        let picked = Self.line(0.1, 0.2)
        let none = Desk([bare, picked])
        let held = none.box(Self.around(picked))
        none.redaction.selectedRegionIDs = [held]
        none.current(bare)
        let outcome = await none.apply(bare)
        #expect(outcome?.appliedResultIDs.isEmpty ?? true, "case 4c: no region")
        if let outcome {
            none.redaction.selectAfterCardApply(resultID: bare.id, outcome: outcome, in: none.search, pageInView: 0)
        }
        #expect(none.redaction.selectedRegionIDs == [held], "case 4c: the selection unchanged")

        let first = Self.line(0.1, 0.8)
        let second = Self.line(0.1, 0.6)
        let moved = Desk([first, second])
        moved.current(first)
        let applied = try #require(await moved.apply(first))
        moved.current(second)
        moved.redaction.followWalk(moved.search, pageInView: 0)
        moved.redaction.selectAfterCardApply(resultID: first.id, outcome: applied, in: moved.search, pageInView: 0)
        #expect(moved.redaction.selectedRegionIDs.isEmpty, "case 4b: the step's follow stands")

        let (seamLead, seamNext) = Self.wrapped(page2: 1)
        let seam = Desk([seamLead, seamNext])
        seam.current(seamLead)
        await seam.cardApply(seamLead, pageInView: 0)
        #expect(seam.redaction.selectedRegionIDs == [try #require(seam.region(of: seamLead))], "case 9b: the page in view only")
    }

    @Test("A one-for-one Apply replaces the selection and writes no hold")
    func oneForOneApplyHoldsNothing() async throws {
        let mine = Self.line(0.1, 0.8)
        let other = Self.line(0.1, 0.4)
        let desk = Desk([mine, other])
        let tapped = desk.box(Self.around(other))
        desk.redaction.selectedRegionIDs = [tapped]
        desk.current(mine)
        await desk.cardApply(mine)
        #expect(desk.redaction.selectedRegionIDs == [try #require(desk.region(of: mine))], "case 4d: 1 -> 1")
        #expect(desk.redaction.walkSelection == nil, "case 4d: no hold")
    }

    // MARK: - Host 5: the counter

    @Test("With no filter, the counter's place is unchanged across a card Apply and a resize")
    func counterUnchangedAcrossApplyAndResize() async throws {
        let first = Self.line(0.1, 0.8)
        let second = Self.line(0.1, 0.6)
        let desk = Desk([first, second])
        desk.current(first)
        let before = (desk.search.currentOccurrenceIndex, desk.search.totalCount, desk.search.filteredCount)
        await desk.cardApply(first)
        let box = try #require(desk.region(of: first))
        withUndoGroup(desk.undo) {
            desk.redaction.resizeRegion(box, page: 0, newRect: Self.around(first, by: 0.03), undoManager: desk.undo)
        }
        #expect(desk.search.currentOccurrenceIndex == before.0)
        #expect(desk.search.totalCount == before.1)
        #expect(desk.search.filteredCount == before.2)
        #expect(desk.redaction.liveAppliedSearchResultIDs.contains(first.id), "case 5: still applied after the edit")
    }

    // MARK: - Host 6: the selected box is the indicator

    @Test("The highlight and ring skips, line by line")
    func focusSkipsLineByLine() throws {
        let a = UUID(), b = UUID(), boxA = UUID(), boxB = UUID()
        typealias View = RedactionOverlayView
        // One line, its box selected: both skipped.
        #expect(View.searchFocusSkipsHighlight(pieceID: a, focusedPieceBoxes: [a: boxA], selectedIDs: [boxA]))
        #expect(View.searchFocusSkipsRing(focusedPieceIDs: [a], focusedPieceBoxes: [a: boxA], selectedIDs: [boxA]))
        // Case 3e: one piece boxed and selected, one not boxed.
        #expect(View.searchFocusSkipsHighlight(pieceID: a, focusedPieceBoxes: [a: boxA], selectedIDs: [boxA]))
        #expect(!View.searchFocusSkipsHighlight(pieceID: b, focusedPieceBoxes: [a: boxA], selectedIDs: [boxA]))
        #expect(!View.searchFocusSkipsRing(focusedPieceIDs: [a, b], focusedPieceBoxes: [a: boxA], selectedIDs: [boxA]))
        // Both boxed, one selected.
        #expect(!View.searchFocusSkipsHighlight(pieceID: b, focusedPieceBoxes: [a: boxA, b: boxB], selectedIDs: [boxA]))
        #expect(!View.searchFocusSkipsRing(focusedPieceIDs: [a, b], focusedPieceBoxes: [a: boxA, b: boxB], selectedIDs: [boxA]))
        // Case 11: both boxed and selected.
        #expect(View.searchFocusSkipsRing(focusedPieceIDs: [a, b], focusedPieceBoxes: [a: boxA, b: boxB], selectedIDs: [boxA, boxB]))
        // An empty focus skips nothing.
        #expect(!View.searchFocusSkipsHighlight(pieceID: a, focusedPieceBoxes: [:], selectedIDs: [boxA]))
        #expect(!View.searchFocusSkipsRing(focusedPieceIDs: [], focusedPieceBoxes: [:], selectedIDs: [boxA]))

        let draw = try Self.loadRepoFile("Sources/ResectaApp/Overlay/RedactionOverlayView+Draw.swift")
        let layer = try Self.slice(draw, from: "func drawSearchLayer(", to: "func drawInProgressShapes(")
        let loop = try #require(layer.range(of: "for highlight in searchHighlights {"))
        let skip = try #require(layer.range(of: "searchFocusSkipsHighlight("))
        let ring = try #require(layer.range(of: "searchHighlights.first(where:"))
        #expect(loop.upperBound <= skip.lowerBound && skip.upperBound <= ring.lowerBound,
                "the highlight skip lives in the highlight loop, before the ring's lookup")
        #expect(!layer.contains("searchHighlights.filter") && !layer.contains("searchHighlights ="),
                "the ring looks up the unfiltered highlights")
    }

    @Test("The canvas's focus on a page: the boxed pieces and every piece of the current result there")
    func walkFocusOnAPage() async throws {
        let (lead, next) = Self.wrapped(page2: 1)
        let desk = Desk([lead, next])
        desk.current(lead)
        await desk.apply(lead)
        #expect(desk.redaction.walkFocusBoxes(onPage: 0) == [lead.id: try #require(desk.region(of: lead))])
        #expect(desk.redaction.walkFocusPieceIDs(onPage: 0) == [lead.id])
        #expect(desk.redaction.walkFocusPieceIDs(onPage: 1) == [next.id])
        desk.search.currentResultIndex = nil
        #expect(desk.redaction.walkFocusBoxes(onPage: 0).isEmpty && desk.redaction.walkFocusPieceIDs(onPage: 0).isEmpty)
    }

    @Test("A mend that pulls the box off its word: the word's highlight and the ring are drawn while the box is selected")
    func aBoxPulledOffItsWordShowsTheMark() async throws {
        let one = Self.line(0.1, 0.8)
        let desk = Desk([one])
        desk.current(one)
        await desk.cardApply(one)
        let own = try #require(desk.region(of: one))
        typealias View = RedactionOverlayView
        /// [the word's highlight drawn, the ring drawn]
        func drawn() -> [Bool] {
            let boxes = desk.redaction.walkFocusBoxes(onPage: 0)
            let selected = desk.redaction.selectedRegionIDs
            return [!View.searchFocusSkipsHighlight(pieceID: one.id, focusedPieceBoxes: boxes, selectedIDs: selected),
                    !View.searchFocusSkipsRing(focusedPieceIDs: desk.redaction.walkFocusPieceIDs(onPage: 0),
                                               focusedPieceBoxes: boxes, selectedIDs: selected)]
        }
        #expect(desk.redaction.selectedRegionIDs == [own])
        #expect(desk.redaction.walkFocusBoxes(onPage: 0) == [one.id: own])
        #expect(drawn() == [false, false], "the selected box stands in while it covers its word")

        // Pulled half off: the box no longer holds the whole word.
        let word = one.normalizedRect
        desk.redaction.resizeRegion(own, page: 0, newRect: CGRect(x: word.minX, y: word.minY, width: word.width / 2,
                                                                 height: word.height), undoManager: nil)
        #expect(desk.redaction.selectedRegionIDs == [own], "the pulled box stays selected")
        #expect(desk.redaction.walkFocusBoxes(onPage: 0).isEmpty, "the pulled box is no longer the word's box")
        #expect(drawn() == [true, true], "half off: the highlight and the ring are drawn")

        // Moved clear of the word.
        desk.redaction.resizeRegion(own, page: 0, newRect: CGRect(x: 0.5, y: 0.2, width: 0.2, height: 0.03), undoManager: nil)
        #expect(drawn() == [true, true], "clear of the word: the highlight and the ring are drawn")

        // A box drawn over the word covers it, and it is not the selected one.
        let drawnOver = desk.box(Self.around(one))
        #expect(desk.redaction.walkFocusBoxes(onPage: 0) == [one.id: drawnOver])
        #expect(drawn() == [true, true], "the covering box is not selected: the highlight and the ring are drawn")

        // Back over the word: the own box is the word's box again.
        desk.redaction.resizeRegion(own, page: 0, newRect: Self.around(one, by: 0.005), undoManager: nil)
        #expect(desk.redaction.walkFocusBoxes(onPage: 0) == [one.id: own])
        #expect(drawn() == [false, false], "back over the word: the selected box stands in again")
    }

    // MARK: - Host 7: the hold

    @Test("The hold is written only when the count changes")
    func holdsOnACountChange() {
        #expect(RedactionState.holdsSelectionLine(currentCount: 0, nextCount: 1))
        #expect(RedactionState.holdsSelectionLine(currentCount: 1, nextCount: 0))
        #expect(RedactionState.holdsSelectionLine(currentCount: 1, nextCount: 2))
        #expect(!RedactionState.holdsSelectionLine(currentCount: 0, nextCount: 0))
        #expect(!RedactionState.holdsSelectionLine(currentCount: 1, nextCount: 1))
    }

    @Test("VoiceOver: one line after a card Apply, none on a step")
    func oneLineThenNoneOnASteps() async throws {
        let applied = Self.line(0.1, 0.8)
        let open1 = Self.line(0.1, 0.6)
        let open2 = Self.line(0.1, 0.4)
        let desk = Desk([applied, open1, open2])
        desk.current(applied)
        #expect(await desk.observe { await desk.cardApply(applied) } == .some(nil), "case 12: the Apply's selection is held")
        desk.current(open1)
        #expect(await desk.observe { desk.redaction.followWalk(desk.search, pageInView: 0) } == .some(nil), "a step: held")
        desk.current(open2)
        #expect(await desk.observe { desk.redaction.followWalk(desk.search, pageInView: 0) } == .none, "nothing to nothing: no fire")
        desk.current(applied)
        #expect(await desk.observe { desk.redaction.followWalk(desk.search, pageInView: 0) } == .some(nil), "back to the box: held")
    }

    @Test("VoiceOver: the person's own taps after the walk's writes are spoken")
    func tapsAfterTheWalkAreSpoken() async throws {
        let open = Self.line(0.1, 0.6)
        let desk = Desk([open, Self.line(0.1, 0.4)])
        let box = desk.box(CGRect(x: 0.6, y: 0.1, width: 0.2, height: 0.1))
        desk.current(open)
        #expect(await desk.observe { desk.redaction.followWalk(desk.search, pageInView: 0) } == .none, "case 12b: nothing to nothing")
        #expect(desk.redaction.walkSelection == nil, "case 12b: no hold")
        #expect(await desk.observe { desk.redaction.selectedRegionIDs = [box] } == .some("1 box selected"))
        #expect(await desk.observe { desk.redaction.selectedRegionIDs = [] } == .some("Selection cleared"))

        let mine = Self.line(0.1, 0.8)
        let other = Self.line(0.1, 0.3)
        let swap = Desk([mine, other])
        let tapped = swap.box(Self.around(other))
        swap.redaction.selectedRegionIDs = [tapped]
        swap.current(mine)
        await swap.cardApply(mine)
        #expect(await swap.observe { swap.redaction.selectedRegionIDs = [] } == .some("Selection cleared"), "case 12c")
        #expect(await swap.observe { swap.redaction.selectedRegionIDs = [tapped] } == .some("1 box selected"), "case 12c")
    }

    @Test("VoiceOver off at the Apply: the first fire still clears the hold, so a later tap is spoken")
    func theFirstFireClearsTheHold() async throws {
        let applied = Self.line(0.1, 0.8)
        let desk = Desk([applied])
        desk.current(applied)
        #expect(await desk.observe(voiceOver: false) { await desk.cardApply(applied) } == .some(nil))
        #expect(desk.redaction.walkSelection == nil, "case 12d: cleared though nothing was posted")
        let box = try #require(desk.region(of: applied))
        #expect(await desk.observe(voiceOver: false) { desk.redaction.selectedRegionIDs = [] } == .some(nil))
        #expect(await desk.observe { desk.redaction.selectedRegionIDs = [box] } == .some("1 box selected"),
                "case 12d: the tap's line is spoken")
    }

    @Test("A step across a page edge: the prune keeps the box on the page in view, the step's one fire takes the hold, and a later tap is spoken")
    func aStepAcrossAPageEdgeLeavesNoHold() async throws {
        let last = Self.line(0.1, 0.84)            // page 1's last row
        let first = Self.line(0.1, 0.25, page: 1)  // page 2's first row
        let desk = Desk([last, first])
        desk.current(last)
        #expect(await desk.observe { await desk.cardApply(last); desk.prune(toPage: 0) } == .some(nil),
                "the Apply at the page's foot: its line held")
        let lastBox = try #require(desk.region(of: last))
        #expect(desk.redaction.selectedRegionIDs == [lastBox], "the prune for the page in view keeps the Apply's box")
        #expect(desk.redaction.walkSelection == nil, "the Apply's fire took the hold")

        await desk.apply(first)
        let firstBox = try #require(desk.region(of: first))
        #expect(await desk.observe { desk.redaction.selectedRegionIDs = [] } == .some("Selection cleared"))

        // From nothing selected, across the edge to page 2's applied first row.
        desk.current(first)
        #expect(await desk.observe { desk.redaction.followWalk(desk.search, pageInView: 1); desk.prune(toPage: 1) } == .some(nil),
                "case 10: the step's line held")
        #expect(desk.redaction.selectedRegionIDs == [firstBox], "case 10: the prune keeps the new page's box")
        #expect(desk.redaction.walkSelection == nil, "case 10: the step's fire took the hold")

        // Back across the edge, box to box: one for one, no hold and no fire.
        desk.current(last)
        #expect(await desk.observe { desk.redaction.followWalk(desk.search, pageInView: 0); desk.prune(toPage: 0) } == .none)
        #expect(desk.redaction.selectedRegionIDs == [lastBox])
        #expect(desk.redaction.walkSelection == nil, "a one-for-one step writes no hold")

        // The person's own taps on the walk's box are spoken: no hold is left to swallow them.
        #expect(await desk.observe { desk.redaction.selectedRegionIDs = [] } == .some("Selection cleared"))
        #expect(await desk.observe { desk.redaction.selectedRegionIDs = [lastBox] } == .some("1 box selected"))
    }

    @Test("The test's prune is the coordinator's: the page-change notice keeps the boxes on the page in view")
    func thePruneIsTheCoordinators() throws {
        let coordinator = try Self.loadRepoFile("Sources/ResectaApp/Overlay/PDFViewCoordinator.swift")
        let notice = try Self.slice(coordinator, from: "forName: .PDFViewPageChanged,", to: "forName: .PDFViewScaleChanged,")
        #expect(notice.contains("let visible = state.selectedRegionIDs.filter { state.pageIndex(for: $0) == index }"))
        #expect(notice.contains("if visible != state.selectedRegionIDs {"))
        #expect(notice.components(separatedBy: "state.selectedRegionIDs =").count == 2, "the prune is the notice's only selection write")
    }

    // MARK: - Host 8: Undo and Redo of an Apply

    @Test("Undo of an Apply whose box is selected holds the line; one not selected writes no hold; Redo leaves both")
    func undoAndRedoOfAnApply() async throws {
        let applied = Self.line(0.1, 0.8)
        let desk = Desk([applied])
        desk.current(applied)
        await desk.cardApply(applied)
        desk.redaction.walkSelection = nil
        #expect(await desk.observe { desk.undo.undo() } == .some(nil), "case 8: Undo speaks its own line only")
        #expect(desk.redaction.selectedRegionIDs.isEmpty)
        let redone = await desk.observe { desk.undo.redo() }
        #expect(redone == .none || redone == .some(nil), "case 8c: no selection line on Redo")
        #expect(desk.redaction.selectedRegionIDs.isEmpty, "case 8c: the box back, not selected")
        #expect(desk.redaction.walkSelection == nil)

        let other = Self.line(0.1, 0.4)
        let plain = Desk([other])
        await plain.apply(other)
        plain.undo.undo()
        #expect(plain.redaction.walkSelection == nil, "an Undo with nothing selected writes no hold")

        let all = Desk([Self.line(0.1, 0.8), Self.line(0.1, 0.6)])
        all.undo.beginUndoGrouping()
        for index in all.search.results.indices { all.search.results[index].isSelected = true }
        _ = await all.redaction.applyFindings(.selectedSearchResults, undoManager: all.undo)
        all.undo.endUndoGrouping()
        let tappedBox = try #require(all.region(of: all.search.results[0]))
        all.redaction.selectedRegionIDs = [tappedBox]
        #expect(await all.observe { all.undo.undo() } == .some(nil), "case 8b: Apply all, a tap on its box, then Undo")
    }

    // MARK: - Host 9: the clears and the box walk

    @Test("The document's reset and the sheet's dismissal clear the hold")
    func theClears() {
        let desk = Desk([Self.line(0.1, 0.8)])
        desk.redaction.walkSelection = [UUID()]
        desk.redaction.activeSearch = nil
        #expect(desk.redaction.walkSelection == nil, "case 16: the sheet dismissed")
        desk.redaction.walkSelection = [UUID()]
        desk.redaction.clearForNewDocument()
        #expect(desk.redaction.walkSelection == nil, "case 16: the document's reset")
    }

    @Test("A box-walk step from nothing selected writes the hold; a step from one box to the next does not")
    func theBoxWalkHolds() throws {
        let pipeline = makeLoadedCoordinator(document: makeMultiPagePDFDocument(pages: 2))
        let redaction = pipeline.redactionState
        for top in [0.1, 0.3] {
            redaction.addRegion(RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.1, y: 1 - top - 0.05, width: 0.3, height: 0.05),
                                                source: .manual), page: 0, undoManager: nil)
        }
        let walk = try #require(BoxWalkSession.start(redaction: redaction, document: pipeline.documentState))
        #expect(redaction.walkSelection == redaction.selectedRegionIDs && redaction.selectedRegionIDs.count == 1)
        redaction.walkSelection = nil
        walk.step(.forward)
        #expect(redaction.walkSelection == nil, "1 -> 1: no hold")
    }

    // MARK: - Helpers (WalkSeamTests' loadRepoFile idiom)

    private struct SliceMissing: Error {}

    private static func slice(_ source: String, from start: String, to end: String) throws -> Substring {
        guard let s = source.range(of: start),
              let e = source.range(of: end, range: s.upperBound..<source.endIndex)
        else { throw SliceMissing() }
        return source[s.lowerBound..<e.lowerBound]
    }

    private static func loadRepoFile(_ relativePath: String, from file: StaticString = #filePath) throws -> String {
        let repoRoot = URL(fileURLWithPath: "\(file)")
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent(relativePath), encoding: .utf8)
    }
}
