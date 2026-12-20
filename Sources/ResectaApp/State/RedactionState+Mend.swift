import Foundation
import CoreGraphics
import RedactionEngine

// Mend as you go: in the Search or Scan walk on the small card, the box a
// result has is the box that is selected. An Apply from the card selects
// the box it made, and every focus that parks the sheet selects the
// current result's boxes on the page in view (or nothing), so the person
// can move or resize the box under the card and step on. A result's boxes
// are found piece by piece: an applied piece's own region while it still
// covers the piece, else the region the app's coverage rule says covers it.

extension RedactionState {

    // MARK: - A result's boxes

    /// Each piece of the result `id` on `page` that has a box, mapped to
    /// that box: the region its own Apply made while that region still
    /// covers it by the app's rule, else its covering region. A piece with
    /// neither is left out. A mend that pulls the own box off its word
    /// leaves the word to a box that still covers it, or to none, so while
    /// the pulled box is selected the word's highlight and the ring are drawn.
    func walkPieceBoxes(forResult id: UUID, in search: SearchState, onPage page: Int) -> [UUID: UUID] {
        let pageRegions = regions[page] ?? []
        var boxes: [UUID: UUID] = [:]
        for piece in search.pieces(of: id) where piece.pageIndex == page && piece.hasBox {
            let own = pageRegions.first { region in
                appliedMatchAudit[region.id]?.resultID == piece.id
                    && resultIsCovered(piece, paints: [region.normalizedRect],
                                       strips: region.textLayerRect.map { [$0] } ?? [])
            }
            if let box = own?.id ?? coveringRegionID(of: piece, onPage: page) {
                boxes[piece.id] = box
            }
        }
        return boxes
    }

    /// The result's boxes on `page`: the union over its pieces.
    func walkBoxes(forResult id: UUID, in search: SearchState, onPage page: Int) -> Set<UUID> {
        Set(walkPieceBoxes(forResult: id, in: search, onPage: page).values)
    }

    /// The region that covers `piece` by the app's own rule (its paint and,
    /// when it has one, its hidden glyphs' strip, over the regions that may
    /// cover it: `regionsThatMayCover(_:onPage:)`), nil when none does. Of
    /// several, the smallest by area that holds the piece's rectangle.
    func coveringRegionID(of piece: SearchResult, onPage page: Int) -> UUID? {
        let pageRegions = regionsThatMayCover(piece, onPage: page)
        guard resultIsCovered(piece, paints: pageRegions.map(\.normalizedRect),
                              strips: pageRegions.compactMap(\.textLayerRect)) else { return nil }
        return pageRegions
            .filter { resultIsCovered(piece.normalizedRect, by: [$0.normalizedRect]) }
            .min { $0.normalizedRect.width * $0.normalizedRect.height
                < $1.normalizedRect.width * $1.normalizedRect.height }?
            .id
    }

    // MARK: - The walk's focus on the canvas

    /// For the canvas on `page`: each piece of the walk's current result
    /// there that has a box, mapped to it (empty with no walk or no
    /// current result).
    func walkFocusBoxes(onPage page: Int) -> [UUID: UUID] {
        guard let search = activeSearch, let current = search.currentResult else { return [:] }
        return walkPieceBoxes(forResult: current.id, in: search, onPage: page)
    }

    /// For the canvas on `page`: every piece of the walk's current result
    /// there, boxed or not.
    func walkFocusPieceIDs(onPage page: Int) -> Set<UUID> {
        guard let search = activeSearch, let current = search.currentResult else { return [] }
        return Set(search.pieces(of: current.id).filter { $0.pageIndex == page }.map(\.id))
    }

    // MARK: - The selection follows the walk

    /// The selection a parking focus leaves: the current result's boxes on
    /// the page in view, or nothing.
    func walkSelectionTarget(_ search: SearchState, pageInView: Int) -> Set<UUID> {
        guard let current = search.currentResult else { return [] }
        return walkBoxes(forResult: current.id, in: search, onPage: pageInView)
    }

    /// Every focus that parks the sheet (the chevrons, Command-G, a row
    /// tap, the page chip) selects the walk's target.
    func followWalk(_ search: SearchState, pageInView: Int) {
        let target = walkSelectionTarget(search, pageInView: pageInView)
        guard target != selectedRegionIDs else { return }
        holdSelectionLine(for: target)
        selectedRegionIDs = target
    }

    // MARK: - After an Apply from the card

    /// An Apply from the card selects only when it made a region for some
    /// piece of the result, and the result is still the current one.
    static func selectsAfterCardApply(
        resultID: UUID, pieceIDs: Set<UUID>, appliedResultIDs: Set<UUID>, currentResultID: UUID?
    ) -> Bool {
        !pieceIDs.isDisjoint(with: appliedResultIDs) && resultID == currentResultID
    }

    /// After the card's Apply of `resultID`: the result's boxes on the page
    /// in view become the selection, or the selection is left as it was.
    func selectAfterCardApply(resultID: UUID, outcome: ApplyOutcome, in search: SearchState, pageInView: Int) {
        guard Self.selectsAfterCardApply(
            resultID: resultID, pieceIDs: Set(search.pieces(of: resultID).map(\.id)),
            appliedResultIDs: outcome.appliedResultIDs, currentResultID: search.currentResult?.id)
        else { return }
        let target = walkBoxes(forResult: resultID, in: search, onPage: pageInView)
        guard !target.isEmpty, target != selectedRegionIDs else { return }
        holdSelectionLine(for: target)
        selectedRegionIDs = target
    }

    // MARK: - One spoken line, not two

    /// A selection write that changes the count fires the spoken selection
    /// line; one that keeps it fires nothing, so it must not hold a line.
    static func holdsSelectionLine(currentCount: Int, nextCount: Int) -> Bool {
        currentCount != nextCount
    }

    /// Called just before a walk's selection write (and the Apply's undo):
    /// the next selection line is held when this write fires one.
    func holdSelectionLine(for next: Set<UUID>) {
        if Self.holdsSelectionLine(currentCount: selectedRegionIDs.count, nextCount: next.count) {
            walkSelection = next
        }
    }
}
