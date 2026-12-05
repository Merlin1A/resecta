import Testing
import Foundation
import CoreGraphics
import Observation
import PDFKit
@testable import ResectaApp
import RedactionEngine

/// The names of the observed writes, in the order they came. Appended from
/// the observation's change handler, on the thread that writes.
private nonisolated final class WriteLog: @unchecked Sendable {
    var names: [String] = []
}

/// The walk through every box, at state level: the order taken once, the
/// steps, the refusals, the ends, the page-change prune and its answers,
/// deletions and Undo, and the count. Against the real `RedactionState` and
/// `DocumentState`; the canvas's part is played by writing what it writes.
@Suite("Box walk session")
@MainActor
struct BoxWalkSessionTests {

    /// A loaded five-page document with no box, in the editing phase.
    @MainActor
    final class Desk {
        let pipeline = makeLoadedCoordinator(document: makeMultiPagePDFDocument(pages: 5))
        let undo = makeUndoManager()
        var redaction: RedactionState { pipeline.redactionState }
        var document: DocumentState { pipeline.documentState }

        /// Adds one box on `page`, its top at `top` (a share from the page's
        /// top), and returns its id.
        @discardableResult
        func box(page: Int, top: CGFloat, left: CGFloat = 0.1, height: CGFloat = 0.05) -> UUID {
            let rect = CGRect(x: left, y: 1 - top - height, width: 0.3, height: height)
            let region = RedactionRegion(id: UUID(), normalizedRect: rect, source: .manual)
            redaction.addRegion(region, page: page, undoManager: nil)
            return region.id
        }

        /// `count` boxes stacked down `page`, in reading order.
        func column(_ count: Int, page: Int = 0) -> [UUID] {
            (0..<count).map { box(page: page, top: 0.05 + CGFloat($0) * 0.1) }
        }

        func stored(_ id: UUID) -> CGRect? {
            redaction.pageIndex(for: id).flatMap { page in
                redaction.regions[page]?.first { $0.id == id }?.normalizedRect
            }
        }

        /// One undoable step, as the editor groups it.
        func undoable(_ body: () -> Void) {
            undo.beginUndoGrouping()
            body()
            undo.endUndoGrouping()
        }

        func start() throws -> BoxWalkSession {
            try #require(BoxWalkSession.start(redaction: redaction, document: document))
        }
    }

    // MARK: - Starting and stepping

    @Test("Start with seven boxes, none selected: the first, framed centred at the working zoom")
    func startFramesTheFirstBox() throws {
        let desk = Desk()
        let ids = desk.column(7)
        let walk = try desk.start()
        #expect(walk.index == 0)
        #expect(walk.currentID == ids[0])
        #expect(desk.redaction.selectedRegionIDs == [ids[0]])
        #expect(desk.redaction.boxWalk === walk)
        let target = try #require(desk.document.pendingCanvasScrollTarget)
        #expect(target.zoom == .working)
        #expect(target.anchor == .center)
        #expect(target.pageIndex == 0)
        #expect(target.normalizedRect == desk.stored(ids[0]))
        #expect(walk.scrollToken == target.token, "the walk keeps its own request's token")
    }

    @Test("Start with exactly one box selected: the walk starts at it")
    func startAtTheSelectedBox() throws {
        let desk = Desk()
        let ids = desk.column(7)
        desk.redaction.selectedRegionIDs = [ids[3]]
        let walk = try desk.start()
        #expect(walk.currentID == ids[3])
        #expect(desk.redaction.selectedRegionIDs == [ids[3]])
    }

    @Test("Start on page 3 with boxes on pages 1, 3 and 5: the first box of page 3")
    func startOnThePageShown() throws {
        let desk = Desk()
        desk.box(page: 0, top: 0.1)
        let third = desk.box(page: 2, top: 0.4)
        desk.box(page: 2, top: 0.6)
        desk.box(page: 4, top: 0.1)
        desk.document.currentPageIndex = 2
        let walk = try desk.start()
        #expect(walk.currentID == third)
    }

    @Test("At the ends the arrows go round; with one box each arrow lands on it again")
    func theEndsWrap() throws {
        let desk = Desk()
        let ids = desk.column(3)
        let walk = try desk.start()
        walk.step(.back)
        #expect(walk.currentID == ids[2], "back from the first: the last")
        walk.step(.forward)
        #expect(walk.currentID == ids[0], "forward from the last: the first")

        let single = Desk()
        let only = single.box(page: 1, top: 0.3)
        let one = try single.start()
        one.step(.forward)
        #expect(one.currentID == only)
        one.step(.back)
        #expect(one.currentID == only)
        #expect(single.redaction.selectedRegionIDs == [only])
    }

    @Test("A step to another page writes the page, then the selection, then the request")
    func aStepWritesInOrder() throws {
        let desk = Desk()
        desk.box(page: 0, top: 0.2)
        desk.box(page: 3, top: 0.2)
        let walk = try desk.start()
        let log = WriteLog()
        let document = desk.document, redaction = desk.redaction
        withObservationTracking { _ = document.currentPageIndex } onChange: { log.names.append("page") }
        withObservationTracking { _ = redaction.selectedRegionIDs } onChange: { log.names.append("selection") }
        withObservationTracking { _ = document.pendingCanvasScrollTarget } onChange: { log.names.append("request") }
        walk.step(.forward)
        #expect(log.names == ["page", "selection", "request"])
        #expect(document.currentPageIndex == 3)
    }

    @Test("A box resized mid-walk keeps the order and the index")
    func aResizeKeepsTheOrder() throws {
        let desk = Desk()
        let ids = desk.column(4)
        desk.redaction.selectedRegionIDs = [ids[1]]
        let walk = try desk.start()
        let order = walk.order
        // Grown upward past the box above it: a fresh order would put it first.
        let rect = try #require(desk.stored(ids[1]))
        #expect(desk.redaction.resizeRegion(ids[1], page: 0,
                                            newRect: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 0.2),
                                            undoManager: nil))
        walk.reconcile()
        #expect(walk.order == order)
        #expect(walk.index == 1)
        walk.step(.forward)
        #expect(walk.currentID == ids[2])
        #expect(walk.order == order, "a step does not take the order again")
    }

    // MARK: - Refusals and ends

    @Test("Start is refused beside Search, outside editing, with no box, and while a walk is live")
    func startIsRefused() throws {
        let search = Desk()
        search.column(2)
        search.redaction.activeSearch = SearchState()
        #expect(BoxWalkSession.start(redaction: search.redaction, document: search.document) == nil)
        #expect(search.redaction.boxWalk == nil)

        let notEditing = Desk()
        notEditing.column(2)
        notEditing.document.phase = .exporting
        #expect(BoxWalkSession.start(redaction: notEditing.redaction, document: notEditing.document) == nil)

        let empty = Desk()
        #expect(BoxWalkSession.start(redaction: empty.redaction, document: empty.document) == nil)

        let live = Desk()
        let ids = live.column(3)
        let walk = try live.start()
        walk.step(.forward)
        #expect(BoxWalkSession.start(redaction: live.redaction, document: live.document) == nil)
        #expect(live.redaction.boxWalk === walk, "the live walk is not replaced")
        #expect(walk.currentID == ids[1])
        #expect(walk.endReason == nil)
    }

    @Test("A run's start, the phase leaving editing, and a document reset each end the walk")
    func theStateLevelEnds() async throws {
        let run = Desk()
        run.pipeline.settingsState.paranoidMode = false
        run.pipeline.settingsState.autoVerify = false
        run.pipeline.toastManager = ToastQueueManager()
        run.box(page: 0, top: 0.3)
        let walked = try run.start()
        run.pipeline.runFullPipeline(documentOverride: .secureRasterization)
        let task = try #require(run.document.activePipelineTask, "the run started")
        run.document.cancelActivePipeline(redactionState: run.redaction)
        _ = await task.value
        #expect(walked.endReason == .runStarted)
        #expect(run.redaction.boxWalk == nil)

        let phase = Desk()
        phase.column(2)
        let left = try phase.start()
        phase.document.phase = .exporting
        left.reconcile()
        #expect(left.endReason == .phaseLeft)
        #expect(phase.redaction.boxWalk == nil)

        let reset = Desk()
        reset.column(2)
        let cleared = try reset.start()
        reset.redaction.clearForNewDocument()
        #expect(reset.redaction.boxWalk == nil)
        #expect(cleared.endReason == .reset)
    }

    @Test("The stop's case with a walk live: the walk ends for the stop before it takes the slot, and stays ended")
    func theStopEndsTheWalk() throws {
        let coordinator = RedactStopRefusalTests.stoppedDocument()
        let redaction = coordinator.redactionState, document = coordinator.documentState
        let walk = try #require(BoxWalkSession.start(redaction: redaction, document: document))
        coordinator.runFullPipeline(documentOverride: nil)
        #expect(document.redactRefusalAwaitingAnswer == .pagesNotRead(RedactStopRefusalTests.somePages))
        #expect(walk.endReason == .stopShown)
        #expect(redaction.boxWalk == nil)
        let stopUp = DocumentEditorView.sheetSlotShowsStop(
            stopAwaitsAnswer: DocumentEditorView.stopAwaitsAnswer(document), phaseKind: document.phaseKind)
        #expect(DocumentEditorView.slotItem(stopUp: stopUp, activeSearch: nil, mayPresentSearch: true,
                                            boxWalk: redaction.boxWalk, rationale: nil)?.id == "before-redact")
        // Cancel brings no card back.
        coordinator.cancelRefusalAwaitingAnswer()
        #expect(redaction.boxWalk == nil)
        // Redact Anyway: the run's own end has no walk left to end; the reason stays the stop's.
        coordinator.runFullPipeline(documentOverride: nil)
        coordinator.answerPagesNotReadAndRun(documentOverride: nil)
        #expect(document.activePipelineTask != nil, "the run starts")
        #expect(walk.endReason == .stopShown)
        document.cancelActivePipeline(redactionState: redaction)
    }

    // MARK: - The selection and the page-change prune

    @Test("The prune: nothing while the neighbour is shown; the box selected again when its page returns")
    func thePruneAndTheReturn() throws {
        let desk = Desk()
        desk.box(page: 0, top: 0.2)
        let second = desk.box(page: 1, top: 0.5)
        let walk = try desk.start()
        walk.step(.forward)
        #expect(walk.currentID == second)
        // The coordinator's closure: the selection emptied, then the page moved.
        desk.redaction.selectedRegionIDs = []
        desk.document.currentPageIndex = 2
        walk.reconcile()
        #expect(desk.redaction.selectedRegionIDs.isEmpty, "nothing while the neighbour is shown")
        desk.document.currentPageIndex = 1
        walk.reconcile()
        #expect(desk.redaction.selectedRegionIDs == [second])
    }

    @Test("A selection emptied with no page change is left empty, and the walk lives")
    func aDeselectingTapIsLeft() throws {
        let desk = Desk()
        desk.column(2)
        let walk = try desk.start()
        desk.redaction.selectedRegionIDs = []
        walk.reconcile()
        #expect(desk.redaction.selectedRegionIDs.isEmpty)
        #expect(walk.endReason == nil)
        #expect(desk.redaction.boxWalk === walk)
    }

    @Test("Its own request consumed with the neighbour still shown: the box selected once, the page left")
    func theConsumedRequestReselectsOnce() throws {
        let desk = Desk()
        desk.box(page: 0, top: 0.2)
        let foot = desk.box(page: 1, top: 0.93)
        let walk = try desk.start()
        walk.step(.forward)
        #expect(walk.currentID == foot)
        desk.redaction.selectedRegionIDs = []
        desk.document.currentPageIndex = 2
        walk.reconcile()
        #expect(desk.redaction.selectedRegionIDs.isEmpty)
        desk.document.lastConsumedCanvasScrollToken = walk.scrollToken
        walk.reconcile()
        #expect(desk.redaction.selectedRegionIDs == [foot])
        #expect(desk.document.currentPageIndex == 2, "the page is left where PDFKit put it")
        // Once: a later tap on nothing is left alone.
        desk.redaction.selectedRegionIDs = []
        walk.reconcile()
        #expect(desk.redaction.selectedRegionIDs.isEmpty)
    }

    @Test("The page it saw: the box's page after a step, the page shown after a reconcile")
    func thePageItSaw() throws {
        let desk = Desk()
        desk.box(page: 0, top: 0.2)
        desk.box(page: 3, top: 0.2)
        let walk = try desk.start()
        walk.step(.forward)
        #expect(walk.pageSeen == 3)
        desk.document.currentPageIndex = 4
        walk.reconcile()
        #expect(walk.pageSeen == 4)
    }

    // MARK: - Deletions, Undo and Duplicate

    @Test("The current box deleted: the walk lands on the next and frames it; Undo puts it back in its place")
    func aDeleteAndItsUndo() throws {
        let desk = Desk()
        let ids = desk.column(3)
        desk.redaction.selectedRegionIDs = [ids[1]]
        let walk = try desk.start()
        let order = walk.order
        desk.undoable { _ = desk.redaction.deleteSelected(undoManager: desk.undo) }
        walk.reconcile()
        #expect(walk.currentID == ids[2])
        #expect(desk.redaction.selectedRegionIDs == [ids[2]])
        #expect(desk.document.pendingCanvasScrollTarget?.normalizedRect == desk.stored(ids[2]))
        #expect(walk.scrollToken == desk.document.pendingCanvasScrollTarget?.token)

        desk.undo.undo()
        walk.reconcile()
        #expect(desk.redaction.pageIndex(for: ids[1]) == 0, "alive again")
        #expect(walk.order == order, "in its old place")
        walk.step(.back)
        #expect(walk.currentID == ids[1])

        let last = Desk()
        last.box(page: 2, top: 0.4)
        let ending = try last.start()
        last.undoable { _ = last.redaction.deleteSelected(undoManager: last.undo) }
        ending.reconcile()
        #expect(ending.endReason == .noBoxLeft)
        #expect(last.redaction.boxWalk == nil)
    }

    @Test("An Undo on another page: the walk follows the restored box, and the next arrow steps on from it")
    func anUndoOnAnotherPageIsFollowed() throws {
        let desk = Desk()
        desk.box(page: 0, top: 0.2)
        let restored = desk.box(page: 1, top: 0.2)
        let after = desk.box(page: 2, top: 0.2)
        let next = desk.box(page: 2, top: 0.6)
        desk.redaction.selectedRegionIDs = [restored]
        let walk = try desk.start()
        desk.undoable { _ = desk.redaction.deleteSelected(undoManager: desk.undo) }
        walk.reconcile()
        #expect(walk.currentID == after)
        // The Undo through the real undo manager, then, as the views would,
        // the page it touched shown and the selection kept to that page.
        let undoBefore = desk.redaction.lastUndoRedo
        desk.undo.undo()
        #expect(desk.redaction.lastUndoRedo != undoBefore, "the Undo is seen as one")
        desk.document.currentPageIndex = 1
        desk.redaction.selectedRegionIDs = desk.redaction.selectedRegionIDs
            .filter { desk.redaction.pageIndex(for: $0) == 1 }
        #expect(desk.redaction.selectedRegionIDs == [restored])
        walk.reconcile()
        #expect(walk.currentID == restored, "the walk follows the restored box")
        Self.expectNamesTheSelectedBox(walk, desk.redaction)
        walk.step(.forward)
        #expect(walk.currentID == after, "the next arrow steps on from it")
        _ = next
    }

    @Test("A Duplicate mid-walk: the copy selected, the walk lives, the next arrow steps from the current box")
    func aDuplicateLeavesTheWalk() throws {
        let desk = Desk()
        let ids = desk.column(3)
        let walk = try desk.start()
        desk.redaction.duplicateRegion(ids[0], page: 0, undoManager: nil)
        let copy = try #require(desk.redaction.selectedRegionIDs.first)
        #expect(copy != ids[0])
        walk.reconcile()
        #expect(walk.endReason == nil)
        #expect(desk.redaction.selectedRegionIDs == [copy])
        #expect(!walk.order.contains(copy))
        walk.step(.forward)
        #expect(walk.currentID == ids[1])
    }

    @Test("The count: the boxes of the order still alive, the copy not counted")
    func theCount() throws {
        let desk = Desk()
        let ids = desk.column(7)
        desk.redaction.selectedRegionIDs = [ids[3]]
        let walk = try desk.start()
        #expect(walk.count == .init(k: 4, n: 7))
        // The long-press menu's Delete of a box not selected: by its id.
        desk.undoable { desk.redaction.removeRegion(ids[1], page: 0, undoManager: desk.undo) }
        walk.reconcile()
        #expect(walk.count == .init(k: 3, n: 6))
        desk.undo.undo()
        walk.reconcile()
        // The Undo selects nothing: the box was not selected when it was deleted.
        #expect(walk.count == .init(k: 4, n: 7))
        desk.redaction.duplicateRegion(ids[3], page: 0, undoManager: nil)
        walk.reconcile()
        #expect(walk.count == .init(k: 4, n: 7), "the copy is not counted")
    }

    // MARK: - Following the selection, and the card's Delete

    /// The invariant: after any reconcile, exactly one box selected that is
    /// in the walk's order is the walk's current box.
    static func expectNamesTheSelectedBox(
        _ session: BoxWalkSession, _ redaction: RedactionState,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        guard redaction.selectedRegionIDs.count == 1, let only = redaction.selectedRegionIDs.first,
              session.order.contains(only) else { return }
        #expect(session.currentID == only, "the card names the selected box", sourceLocation: sourceLocation)
    }

    /// The card's Delete: the editor's one delete door, with the notice for one.
    static func cardDelete(_ desk: Desk, _ toasts: ToastQueueManager) {
        desk.undoable {
            _ = RegionDeleteRule.deleteSelection(
                redactionState: desk.redaction, undoManager: desk.undo, toastManager: toasts, noticeForOne: true)
        }
    }

    @Test("A tap on another box of the walk: the walk follows it, and writes no page and no request")
    func theWalkFollowsATap() throws {
        let desk = Desk()
        let ids = desk.column(7)
        desk.redaction.selectedRegionIDs = [ids[3]]
        let walk = try desk.start()
        let page = desk.document.currentPageIndex
        let token = desk.document.pendingCanvasScrollTarget?.token
        desk.redaction.selectedRegionIDs = [ids[5]]
        walk.reconcile()
        #expect(walk.currentID == ids[5])
        #expect(walk.count == .init(k: 6, n: 7))
        #expect(desk.document.currentPageIndex == page)
        #expect(desk.document.pendingCanvasScrollTarget?.token == token, "no scroll request")
        Self.expectNamesTheSelectedBox(walk, desk.redaction)
    }

    @Test("Not followed: a copy made during the walk, several selected, nothing selected")
    func whatTheWalkDoesNotFollow() throws {
        let desk = Desk()
        let ids = desk.column(7)
        desk.redaction.selectedRegionIDs = [ids[3]]
        let walk = try desk.start()
        desk.redaction.duplicateRegion(ids[3], page: 0, undoManager: nil)
        let copy = try #require(desk.redaction.selectedRegionIDs.first)
        walk.reconcile()
        #expect(desk.redaction.selectedRegionIDs == [copy])
        #expect(walk.currentID == ids[3], "a copy is not in the order")
        desk.redaction.selectedRegionIDs = Set(ids)
        walk.reconcile()
        #expect(walk.currentID == ids[3], "seven selected")
        desk.redaction.selectedRegionIDs = []
        walk.reconcile()
        #expect(desk.redaction.selectedRegionIDs.isEmpty)
        #expect(walk.currentID == ids[3], "nothing selected")
        #expect(walk.endReason == nil)
    }

    @Test("The prune after a follow: nothing while the neighbour is shown; the followed box selected again on its page")
    func thePruneAfterAFollow() throws {
        let desk = Desk()
        let ids = desk.column(7)
        desk.redaction.selectedRegionIDs = [ids[3]]
        let walk = try desk.start()
        desk.redaction.selectedRegionIDs = [ids[5]]
        walk.reconcile()
        desk.redaction.selectedRegionIDs = []
        desk.document.currentPageIndex = 1
        walk.reconcile()
        #expect(desk.redaction.selectedRegionIDs.isEmpty)
        #expect(walk.currentID == ids[5])
        desk.document.currentPageIndex = 0
        walk.reconcile()
        #expect(desk.redaction.selectedRegionIDs == [ids[5]])
        Self.expectNamesTheSelectedBox(walk, desk.redaction)
    }

    @Test("The card's Delete: the next box framed and selected, the notice with Undo for one box; the last ends the walk")
    func theCardsDelete() throws {
        let desk = Desk()
        let ids = desk.column(7)
        desk.redaction.selectedRegionIDs = [ids[3]]
        let walk = try desk.start()
        let toasts = ToastQueueManager()
        Self.cardDelete(desk, toasts)
        walk.reconcile()
        #expect(walk.currentID == ids[4])
        #expect(desk.redaction.selectedRegionIDs == [ids[4]])
        #expect(desk.document.pendingCanvasScrollTarget?.normalizedRect == desk.stored(ids[4]))
        #expect(walk.count == .init(k: 4, n: 6))
        let toast = try #require(toasts.activeToasts.first)
        #expect(toast.message == RegionDeleteRule.deletedMessage(count: 1))
        #expect(toast.actionLabel == "Undo")
        Self.expectNamesTheSelectedBox(walk, desk.redaction)

        let last = Desk()
        last.box(page: 2, top: 0.4)
        let ending = try last.start()
        let lastToasts = ToastQueueManager()
        Self.cardDelete(last, lastToasts)
        ending.reconcile()
        #expect(ending.endReason == .noBoxLeft)
        #expect(lastToasts.activeToasts.count == 1, "the notice for the last box too")
    }

    @Test("The card's Delete with a copy selected: the copy goes, the walk stays on its own box")
    func theCardsDeleteOfACopy() throws {
        let desk = Desk()
        let ids = desk.column(7)
        desk.redaction.selectedRegionIDs = [ids[3]]
        let walk = try desk.start()
        desk.redaction.duplicateRegion(ids[3], page: 0, undoManager: nil)
        let copy = try #require(desk.redaction.selectedRegionIDs.first)
        Self.cardDelete(desk, ToastQueueManager())
        walk.reconcile()
        #expect(desk.redaction.pageIndex(for: copy) == nil)
        #expect(walk.currentID == ids[3])
        #expect(walk.endReason == nil)
        #expect(desk.redaction.selectedRegionIDs.isEmpty)
        #expect(walk.count == .init(k: 4, n: 7))
    }

    @Test("The card's Delete is live with exactly one box selected")
    func deleteIsLiveForOne() {
        #expect(!BoxWalkCard.deleteEnabled(selectedCount: 0))
        #expect(BoxWalkCard.deleteEnabled(selectedCount: 1))
        #expect(!BoxWalkCard.deleteEnabled(selectedCount: 2))
        #expect(!BoxWalkCard.deleteEnabled(selectedCount: 500))
    }

    @Test("The card's Delete, then Undo: the box back in its place beside the next, two selected, Delete dimmed")
    func theCardsDeleteUndone() throws {
        let desk = Desk()
        let ids = desk.column(7)
        desk.redaction.selectedRegionIDs = [ids[3]]
        let walk = try desk.start()
        Self.cardDelete(desk, ToastQueueManager())
        walk.reconcile()
        desk.undo.undo()
        walk.reconcile()
        #expect(desk.redaction.pageIndex(for: ids[3]) == 0)
        #expect(desk.redaction.selectedRegionIDs == [ids[3], ids[4]])
        #expect(walk.currentID == ids[4])
        #expect(walk.count == .init(k: 5, n: 7))
        #expect(!BoxWalkCard.deleteEnabled(selectedCount: desk.redaction.selectedRegionIDs.count))
        Self.expectNamesTheSelectedBox(walk, desk.redaction)
    }

    @Test("The walk's line is spoken on a move it did not speak for")
    func speaksOnMove() {
        let a = UUID(), b = UUID()
        #expect(!BoxWalkCard.speaksOnMove(newID: a, lastSpoken: a))
        #expect(BoxWalkCard.speaksOnMove(newID: b, lastSpoken: a))
        #expect(!BoxWalkCard.speaksOnMove(newID: nil, lastSpoken: a))
    }

    // MARK: - Where the walk starts and where Done returns

    @Test("A walk may start only while editing, with no Search session, no walk live, and a box")
    func mayStartTruthTable() {
        for phase in [DocumentState.PhaseKind.editing, .detecting, .verified] {
            for search in [false, true] {
                for live in [false, true] {
                    for boxes in [0, 1] {
                        let expected = phase == .editing && !search && !live && boxes == 1
                        #expect(BoxWalkSession.mayStart(phaseKind: phase, searchActive: search, walkLive: live,
                                                        boxCount: boxes) == expected,
                                "\(phase) search \(search) live \(live) boxes \(boxes)")
                    }
                }
            }
        }
    }

    @Test("Start refuses by mayStart alone")
    func startRefusesByMayStart() throws {
        let file = "Sources/ResectaApp/State/BoxWalkSession.swift"
        let body = try BoxWalkCardLayoutTests.span(file, from: "static func start(redaction", to: "let session = BoxWalkSession(")
        #expect(MessageHostTests.count(body, ["mayStart(redaction: redaction, document: document)"]) == 1)
        #expect(MessageHostTests.count(body, ["guard "]) == 1, "one refusal")
        #expect(MessageHostTests.count(body, ["activeSearch", "boxWalk", "runChromePhaseKind", "isEmpty"]) == 0)
    }

    /// Boxes on pages 1, 3 and 5 (indices 0, 2, 4), the page shown page 2.
    func startOnPageTwo() throws -> (Desk, BoxWalkSession, [UUID]) {
        let desk = Desk()
        let ids = [desk.box(page: 0, top: 0.3), desk.box(page: 2, top: 0.3), desk.box(page: 4, top: 0.3)]
        desk.document.currentPageIndex = 1
        let walk = try desk.start()
        return (desk, walk, ids)
    }

    @Test("The start page is the page shown before the first step")
    func theStartPage() throws {
        let (desk, walk, ids) = try startOnPageTwo()
        #expect(walk.startPage == 1)
        #expect(walk.currentID == ids[1])
        #expect(desk.document.currentPageIndex == 2, "the first step changed the page")
    }

    @Test("Done and a swipe return to the start page at fit with nothing selected, in that order")
    func doneReturnsToTheStart() throws {
        for reason in [BoxWalkSession.EndReason.done, .swipe] {
            let (desk, walk, ids) = try startOnPageTwo()
            walk.step(.forward)
            #expect(walk.currentID == ids[2])
            let before = desk.document.pendingCanvasScrollTarget?.token
            let log = WriteLog()
            let document = desk.document, redaction = desk.redaction
            withObservationTracking { _ = redaction.selectedRegionIDs } onChange: { log.names.append("selection") }
            withObservationTracking { _ = document.currentPageIndex } onChange: { log.names.append("page") }
            withObservationTracking { _ = document.pendingCanvasScrollTarget } onChange: { log.names.append("request") }
            walk.end(reason)
            #expect(log.names == ["selection", "page", "request"], "\(reason)")
            #expect(redaction.selectedRegionIDs.isEmpty, "\(reason)")
            #expect(document.currentPageIndex == 1, "\(reason)")
            let target = try #require(document.pendingCanvasScrollTarget)
            #expect(target.zoom == .fit, "\(reason)")
            #expect(target.pageIndex == 1, "\(reason)")
            #expect(target.token != before, "a new request, \(reason)")
            #expect(walk.endReason == reason)
        }
    }

    @Test("Every other end leaves the page, the zoom and the selection as the last step left them")
    func otherEndsStayPut() throws {
        for reason in [BoxWalkSession.EndReason.tool, .home, .settings, .phaseLeft, .runStarted, .stopShown, .reset, .noBoxLeft] {
            let (desk, walk, _) = try startOnPageTwo()
            walk.step(.forward)
            let selection = desk.redaction.selectedRegionIDs
            let page = desk.document.currentPageIndex
            let target = desk.document.pendingCanvasScrollTarget
            walk.end(reason)
            #expect(desk.redaction.selectedRegionIDs == selection, "\(reason)")
            #expect(desk.document.currentPageIndex == page, "\(reason)")
            #expect(desk.document.pendingCanvasScrollTarget == target, "no fit request, \(reason)")
        }
    }

    @Test("A walk started at the one selected box ends with nothing selected")
    func doneClearsAStartSelection() throws {
        let desk = Desk()
        let ids = desk.column(3)
        desk.redaction.selectedRegionIDs = [ids[1]]
        let walk = try desk.start()
        #expect(walk.currentID == ids[1])
        walk.end(.done)
        #expect(desk.redaction.selectedRegionIDs.isEmpty)
    }

    // MARK: - The sheet slot

    @Test("The walk takes the one sheet slot after the stop and Search, ahead of the canvas rationale")
    func walkInTheSlotOrder() throws {
        let desk = Desk()
        desk.box(page: 0, top: 0.1)
        let walk = try desk.start()
        let search = SearchState(), region = UUID()
        let walkID = "boxWalk-\(ObjectIdentifier(walk).hashValue)"
        #expect(DocumentEditorView.slotItem(stopUp: false, activeSearch: nil, mayPresentSearch: true,
                                            boxWalk: walk, rationale: region)?.id == walkID)
        #expect(DocumentEditorView.slotItem(stopUp: false, activeSearch: search, mayPresentSearch: true,
                                            boxWalk: walk, rationale: nil)?.id == "search-\(search.id)")
        #expect(DocumentEditorView.slotItem(stopUp: false, activeSearch: search, mayPresentSearch: false,
                                            boxWalk: walk, rationale: nil)?.id == walkID)
        #expect(DocumentEditorView.slotItem(stopUp: true, activeSearch: nil, mayPresentSearch: true,
                                            boxWalk: walk, rationale: nil)?.id == "before-redact")
    }
}
