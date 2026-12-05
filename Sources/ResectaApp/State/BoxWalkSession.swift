import CoreGraphics
import Foundation
import Observation

/// One walk through every box of the document, in reading order: the state
/// behind the box card's arrows.
///
/// The order is taken once, at the start, from the stored rectangles
/// (`BoxWalk.order(BoxWalk.boxes(_:))`), and does not change while the walk
/// lasts: a box moved or resized keeps its place, a deleted one is skipped,
/// and a box made during the walk (a Duplicate, a new hand box) is not in it.
///
/// A step writes, in this order: the box's page as the page shown, the
/// selection (exactly that box), and a scroll request that frames the box
/// centred at the working zoom, so its handles are live. Deletions and Undo
/// are learnt by reading: a box is alive while `RedactionState` has a page for
/// it. `reconcile()` reads them after every change the card observes.
///
/// Ending changes no box: the selection and the zoom are left as they are.
/// A session lives in `RedactionState.boxWalk`; there is at most one, and
/// never beside a Search session.
@MainActor @Observable final class BoxWalkSession {
    nonisolated enum EndReason: Equatable, Sendable {
        case done, swipe, tool, home, settings, phaseLeft, runStarted, stopShown, reset, noBoxLeft
    }

    /// The card's count: the current box's place among the boxes of the
    /// order that are still alive (k), and how many those are (n).
    nonisolated struct Count: Equatable, Sendable {
        let k: Int
        let n: Int
    }

    // Weak: `RedactionState` holds the session (`boxWalk`).
    @ObservationIgnored private weak var redaction: RedactionState?
    @ObservationIgnored private weak var document: DocumentState?

    private(set) var order: [UUID]
    private(set) var index: Int
    /// The page the walk last saw: the box's page after a step, and the page
    /// shown after each `reconcile()`.
    private(set) var pageSeen: Int
    /// The token of the walk's own last scroll request.
    private(set) var scrollToken: UUID?
    /// The page shown when the walk started, before its first step: Done
    /// and a swipe down return to it, at fit.
    let startPage: Int
    /// Why the walk ended; nil while it lives.
    private(set) var endReason: EndReason?
    /// Whether `reconcile()` has already answered the consumption of the
    /// last step's request, so it re-selects at most once per step.
    @ObservationIgnored private var consumptionAnswered = false

    private init(redaction: RedactionState, document: DocumentState, order: [UUID], index: Int) {
        self.redaction = redaction
        self.document = document
        self.order = order
        self.index = index
        self.pageSeen = document.currentPageIndex
        self.startPage = document.currentPageIndex
    }

    var currentID: UUID? { order.indices.contains(index) ? order[index] : nil }

    var count: Count {
        guard let redaction else { return Count(k: 0, n: 0) }
        let alive = order.map { redaction.pageIndex(for: $0) != nil }
        let n = alive.filter { $0 }.count
        let k = order.indices.contains(index) ? alive[...index].filter { $0 }.count : 0
        return Count(k: k, n: n)
    }

    /// Whether a walk may start: editing, no Search session, no walk live (a
    /// second start never replaces it), and at least one box. Both ways in
    /// (the page bar's count and the … menu's row) read it, and `start`
    /// refuses by it alone.
    nonisolated static func mayStart(
        phaseKind: DocumentState.PhaseKind, searchActive: Bool, walkLive: Bool, boxCount: Int
    ) -> Bool {
        guard case .editing = phaseKind else { return false }
        return !searchActive && !walkLive && boxCount > 0
    }

    /// `mayStart`, read from the editor's state.
    static func mayStart(redaction: RedactionState, document: DocumentState) -> Bool {
        mayStart(phaseKind: document.runChromePhaseKind, searchActive: redaction.activeSearch != nil,
                 walkLive: redaction.boxWalk != nil, boxCount: BoxWalk.boxes(redaction.regions).count)
    }

    /// Starts a walk and takes its first step, or refuses (nil) when
    /// `mayStart` is false.
    ///
    /// The first box is the selected one when exactly one is selected; else
    /// the first in order on the page shown or after it; else the first.
    @discardableResult
    static func start(redaction: RedactionState, document: DocumentState) -> BoxWalkSession? {
        guard mayStart(redaction: redaction, document: document) else { return nil }
        let boxes = BoxWalk.boxes(redaction.regions)
        let order = BoxWalk.order(boxes)
        let pages = Dictionary(uniqueKeysWithValues: boxes.map { ($0.id, $0.page) })
        let first: Int
        if redaction.selectedRegionIDs.count == 1,
           let selected = redaction.selectedRegionIDs.first,
           let at = order.firstIndex(of: selected) {
            first = at
        } else if let at = order.firstIndex(where: { (pages[$0] ?? -1) >= document.currentPageIndex }) {
            first = at
        } else {
            first = 0
        }
        let session = BoxWalkSession(redaction: redaction, document: document, order: order, index: first)
        redaction.boxWalk = session
        session.frame(first)
        return session
    }

    /// One arrow: the next alive box in `direction`, going round at the ends.
    /// It steps from the current box's place, even when that box is gone or
    /// no longer selected.
    func step(_ direction: BoxWalk.Direction) {
        guard endReason == nil, let redaction else { return }
        guard let next = BoxWalk.step(order, from: index, direction, ends: .wrap,
                                      alive: { redaction.pageIndex(for: $0) != nil }) else {
            end(.noBoxLeft)
            return
        }
        frame(next)
    }

    /// Reads what changed since the last step or reconcile: the phase, a
    /// deleted current box, the selection (the walk follows it), and the
    /// canvas's page-change prune.
    func reconcile() {
        guard endReason == nil else { return }
        guard let redaction, let document else { return }
        guard document.runChromePhaseKind == .editing else {
            end(.phaseLeft)
            return
        }
        let alive: (UUID) -> Bool = { redaction.pageIndex(for: $0) != nil }
        guard let current = currentID else { return }
        guard alive(current) else {
            if let next = BoxWalk.afterDelete(order, at: index, alive: alive) {
                frame(next)
            } else {
                end(.noBoxLeft)
            }
            return
        }
        let selection = redaction.selectedRegionIDs
        // The walk follows the selection: exactly one box selected, alive and
        // in the order, and not the current box, becomes the current box,
        // whichever way it came to be selected (a tap, an Undo). Only the
        // index moves: no page, selection or scroll write. A box made during
        // the walk is not in the order and is not followed.
        if selection.count == 1, let picked = selection.first, picked != current, alive(picked),
           let at = order.firstIndex(of: picked) {
            index = at
        }
        let page = document.currentPageIndex
        // The prune: a page change empties the selection of boxes on other
        // pages. When the page shown comes back to the box's page, the box is
        // selected again. An empty selection with no page change (a tap on
        // nothing) is left alone.
        if page != pageSeen, selection.isEmpty, redaction.pageIndex(for: current) == page {
            redaction.holdSelectionLine(for: [current])
            redaction.selectedRegionIDs = [current]
        } else if !consumptionAnswered, scrollToken != nil,
                  document.lastConsumedCanvasScrollToken == scrollToken {
            // The canvas has handled the walk's own request. Near a page's
            // edge PDFKit can leave the neighbour as the page shown, so the
            // page never comes back: the box is selected once, on whatever
            // page is shown, unless the selection was written since the step.
            consumptionAnswered = true
            if selection.isEmpty {
                redaction.holdSelectionLine(for: [current])
                redaction.selectedRegionIDs = [current]
            }
        }
        pageSeen = document.currentPageIndex
    }

    /// Ends the walk: records why and lets go of it. Changes no box. Done
    /// and a swipe down return to where the walk began: nothing selected,
    /// the start page shown, at fit (written in that order). Every other end
    /// leaves the page, the zoom and the selection where they are.
    func end(_ reason: EndReason) {
        guard endReason == nil else { return }
        if reason == .done || reason == .swipe, let redaction, let document {
            redaction.holdSelectionLine(for: [])
            redaction.selectedRegionIDs = []
            document.currentPageIndex = startPage
            document.requestCanvasScroll(toPageIndex: startPage, normalizedRect: CGRect(x: 0, y: 0, width: 1, height: 1),
                                         zoom: .fit, anchor: .center)
        }
        endReason = reason
        if let redaction, redaction.boxWalk === self {
            redaction.boxWalk = nil
        }
    }

    /// The step's writes, in order: the page, the selection, the request.
    private func frame(_ at: Int) {
        guard let redaction, let document,
              order.indices.contains(at),
              let page = redaction.pageIndex(for: order[at]),
              let region = redaction.regions[page]?.first(where: { $0.id == order[at] }) else { return }
        index = at
        document.currentPageIndex = page
        redaction.holdSelectionLine(for: [region.id])
        redaction.selectedRegionIDs = [region.id]
        document.requestCanvasScroll(toPageIndex: page, normalizedRect: region.normalizedRect,
                                     zoom: .working, anchor: .center)
        scrollToken = document.pendingCanvasScrollTarget?.token
        consumptionAnswered = false
        pageSeen = page
    }
}
