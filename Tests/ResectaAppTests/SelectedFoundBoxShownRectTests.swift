import CoreGraphics
import CryptoKit
import Foundation
import NaturalLanguage
import PDFKit
import Testing
import UIKit
@testable import RedactionEngine
@testable import ResectaApp

// A found box selected alone, with Add to Selection off, is shown and taken
// on its start, the rectangle its first edit starts from: its line, keyline
// and handles are drawn there, and a touch there is the box's. So what is
// grabbed is where the edit starts, and nothing steps when the drag begins.
// Every other box, and this one in every other state, is shown on its own
// rectangle. Driven through the real overlay, coordinator and state, with
// each box's start given through `overlay.startReader`, at fit and at 3.5
// times fit. Places are compared in sixty-fourths of a point of the page as
// displayed (`FirstEdit.sixtyFourths`).

private final class ShownRectCasesBundle: NSObject {}

@Suite("A selected found box shows its start")
@MainActor
struct SelectedFoundBoxShownRectTests {
    typealias G = FirstEditGestureTests
    typealias Rect64 = FirstEditGestureTests.Rect64
    typealias C = ResectaTokens.Canvas

    /// The canvas at fit (the page as wide as the canvas) and at 3.5 times fit.
    nonisolated static let zooms: [CGFloat] = [1, 3.5]

    /// The sample's name box and its start, wider on every side.
    static let own = G.ownBox
    static let start = G.startBox

    // MARK: - The canvas

    /// The regions on page 0, `selected` selected, at `zoom`, each start in
    /// `starts` given through the reader, with the page's plan as drawn kept
    /// for the page.
    func canvas(_ regions: [RedactionRegion], selected: Set<UUID>, starts: [UUID: Rect64], zoom: CGFloat,
                addToSelection: Bool = false) throws -> G.Canvas {
        let c = try G().mount(regions, selected: selected, starts: starts.mapValues(G.share))
        c.overlay.snapZoomScaleOverride = zoom
        c.overlay.isMultiSelectActive = addToSelection
        c.state.drawnPlans[0] = DrawnPlan(pageIndex: 0, regions: regions, cropBox: G.pageSize, rotation: 0,
                                          switchOn: true, exportDPI: 150, fillColor: .black)
        return c
    }

    static func onCanvas(_ r: Rect64, _ c: G.Canvas) -> CGRect { c.overlay.pdfNormalizedToOverlay(G.share(r)) }

    static func sixtyFourths(_ rect: CGRect, _ c: G.Canvas) -> [Int] {
        G.sixtyFourths(c.overlay.overlayToPDFNormalized(rect))
    }

    static func steps(_ c: G.Canvas) -> [InkStep] { c.overlay.committedSteps(in: c.overlay.bounds, plan: nil) }

    /// The rectangle drawn for `key` on `layer`, if any.
    static func drawn(_ layer: InkStep.Layer, _ key: String, in steps: [InkStep]) -> CGRect? {
        for step in steps where step.layer == layer {
            if let i = step.keys.firstIndex(of: key) { return step.rects[i] }
        }
        return nil
    }

    /// The centres of the marks drawn for the box `id` on `layer`.
    static func centres(_ layer: InkStep.Layer, of id: UUID, mark: String, in steps: [InkStep]) -> [CGPoint] {
        steps.filter { $0.layer == layer }.flatMap { step in
            zip(step.keys, step.rects).filter { $0.0.hasPrefix("\(mark):\(id):") }.map { CGPoint(x: $0.1.midX, y: $0.1.midY) }
        }
    }

    static func same(_ a: [CGPoint], _ b: [CGPoint]) -> Bool {
        a.count == b.count && a.allSatisfy { p in b.contains { abs($0.x - p.x) < 1e-6 && abs($0.y - p.y) < 1e-6 } }
    }

    /// The box `id`'s line, keyline and handles stand on `rect`.
    func expectMarks(on rect: CGRect, of id: UUID, in c: G.Canvas, handles: Bool = true, _ what: String,
                     sourceLocation: SourceLocation = #_sourceLocation) {
        let steps = Self.steps(c), f = c.overlay.fingerScale
        let ink = C.showsInkLine(increaseContrast: CanvasDisplaySettings.current.increaseContrast) ? C.inkLine.width : 0
        #expect(Self.drawn(.line, "line:\(id)", in: steps) == rect, "\(what): the line", sourceLocation: sourceLocation)
        let grow = (C.lineSelected.width / 2 + C.keylineGap + ink) * f
        #expect(Self.drawn(.keyline, "keyline:\(id)", in: steps) == rect.insetBy(dx: -grow, dy: -grow),
                "\(what): the keyline", sourceLocation: sourceLocation)
        if handles {
            let want = RedactionOverlayView.handleCentres(for: rect, fingerScale: f).map(\.1)
            #expect(Self.same(Self.centres(.handles, of: id, mark: "handle", in: steps), want),
                    "\(what): the handles", sourceLocation: sourceLocation)
        }
    }

    /// The box `region` is stored as it was placed.
    func expectStoredAsPlaced(_ region: RedactionRegion, in c: G.Canvas, sourceLocation: SourceLocation = #_sourceLocation) {
        let stored = c.stored(region.id)
        #expect(stored.map { G.sixtyFourths($0.normalizedRect) } == G.sixtyFourths(region.normalizedRect),
                "the stored rectangle is unchanged", sourceLocation: sourceLocation)
        #expect(stored?.textAnchored == true && stored?.source == region.source,
                "the kind and anchoring are unchanged", sourceLocation: sourceLocation)
    }

    // MARK: - Selected alone, deselected, edited

    @Test("Selected alone, a found box's line, keyline and handles stand on its start; the stored box is unchanged",
          arguments: zooms)
    func shownOnTheStartWhenSelectedAlone(zoom: CGFloat) throws {
        let found = G.found(G.share(Self.own))
        let c = try canvas([found], selected: [found.id], starts: [found.id: Self.start], zoom: zoom)
        let shown = Self.onCanvas(Self.start, c)
        #expect(c.overlay.shownRect(for: found) == shown)
        expectMarks(on: shown, of: found.id, in: c, "selected alone")
        expectStoredAsPlaced(found, in: c)
        #expect(c.undo.canUndo == false, "nothing written")
        withExtendedLifetime(c) {}
    }

    @Test("Deselected by a tap on the empty page, the box's line is back on its own rectangle", arguments: zooms)
    func deselectPutsTheLineBack(zoom: CGFloat) throws {
        let found = G.found(G.share(Self.own))
        let c = try canvas([found], selected: [found.id], starts: [found.id: Self.start], zoom: zoom)
        // A tap on the empty page is the page's own: the overlay does not
        // claim it, and the page's tap clears the selection.
        let empty = CGPoint(x: c.overlay.bounds.maxX - 40, y: 40)
        #expect(c.overlay.hitTest(empty, with: nil) == nil, "the overlay passes the tap to the page")
        c.coordinator.selectRegion(nil)
        #expect(c.state.selectedRegionIDs.isEmpty, "the tap deselected")
        c.overlay.configure(with: c.state.regions[0] ?? [], selectedIDs: c.state.selectedRegionIDs)
        let ownOnCanvas = Self.onCanvas(Self.own, c)
        #expect(c.overlay.shownRect(for: found) == ownOnCanvas)
        #expect(Self.drawn(.line, "line:\(found.id)", in: Self.steps(c)) == ownOnCanvas, "the line is back")
        expectStoredAsPlaced(found, in: c)
        #expect(c.undo.canUndo == false, "nothing written")
        withExtendedLifetime(c) {}
    }

    @Test("A corner dragged 5 points out from the start moves only its two sides, with no step at the slop",
          arguments: zooms)
    func noStepAtTheSlop(zoom: CGFloat) throws {
        let found = G.found(G.share(Self.own))
        let c = try canvas([found], selected: [found.id], starts: [found.id: Self.start], zoom: zoom)
        let shown = Self.onCanvas(Self.start, c)
        let down = G.grabPoint(.topRight, in: shown, canvas: c.overlay.bounds)
        let touch = StubTouch(location: down, view: c.overlay)
        c.overlay.touchesBegan([touch], with: nil)
        #expect(c.overlay.activeResizeHandle == .topRight, "the corner shown on the start is grabbed")
        // Past the slop (4 points on screen), three points of the five: the
        // sides the finger does not move stay on the start.
        touch.move(to: CGPoint(x: down.x + 3, y: down.y - 3))
        c.overlay.touchesMoved([touch], with: nil)
        let midway = G.sixtyFourths(try #require(c.copy(found.id)).normalizedRect)
        #expect(midway[0] == Self.start.minX && midway[1] == Self.start.minY, "no step at the slop: \(midway)")
        #expect(midway[2] == Self.start.maxX + 192 && midway[3] == Self.start.maxY + 192, "the corner follows: \(midway)")
        touch.move(to: CGPoint(x: down.x + 5, y: down.y - 5))
        c.overlay.touchesMoved([touch], with: nil)
        c.overlay.touchesEnded([touch], with: nil)
        let stored = try #require(c.stored(found.id))
        #expect(G.sixtyFourths(stored.normalizedRect)
                == [Self.start.minX, Self.start.minY, Self.start.maxX + 320, Self.start.maxY + 320])
        #expect(stored.textAnchored == false, "the edited box is a hand box")
        withExtendedLifetime(c) {}
    }

    @Test("With no start to read, a found box selected alone is shown on its own rectangle", arguments: zooms)
    func noStartShowsTheOwnRectangle(zoom: CGFloat) throws {
        let found = G.found(G.share(Self.own))
        let c = try canvas([found], selected: [found.id], starts: [:], zoom: zoom)
        let ownOnCanvas = Self.onCanvas(Self.own, c)
        #expect(c.overlay.shownRect(for: found) == ownOnCanvas)
        expectMarks(on: ownOnCanvas, of: found.id, in: c, "no start")
        withExtendedLifetime(c) {}
    }

    // MARK: - Boxes that share a fill

    struct Box: Decodable { let rect: Rect64; let anchored: Bool; let neighbours: [Rect64]? }
    struct Inputs: Decodable { let box: Box?; let group: Bool?; let gesture: G.Gesture? }
    struct Expected: Decodable { let shownAtTap: Rect64?; let start: Rect64?; let rect: Rect64? }
    struct Row: Decodable { let id: String; let inputs: Inputs; let expected: Expected }
    struct Table: Decodable { let rule: String; let cases: [Row] }

    static let tableSHA256 = "c221fb4dd1dfb1948c960da71b36def4fa8ecf671948784878fdd4ec9db59ba7"

    static func tableData() throws -> Data {
        let url = try #require(Bundle(for: ShownRectCasesBundle.self).url(forResource: "first-edit-shown", withExtension: "json"))
        return try Data(contentsOf: url)
    }

    static func rows() throws -> [Row] { try JSONDecoder().decode(Table.self, from: tableData()).cases }

    static func row(_ id: String) throws -> Row { try #require(try rows().first { $0.id == id }, "row \(id)") }

    /// A row's box, its neighbours as found boxes, and in a group row a box
    /// drawn by hand away from it, selected as the row selects them.
    func canvas(for row: Row, zoom: CGFloat) throws -> (box: RedactionRegion, neighbours: [RedactionRegion], c: G.Canvas) {
        let box = try #require(row.inputs.box)
        let region = box.anchored ? G.found(G.share(box.rect)) : G.hand(G.share(box.rect))
        let neighbours = (box.neighbours ?? []).map { G.found(G.share($0)) }
        var selected: Set<UUID> = [region.id]
        var regions = [region] + neighbours
        if row.inputs.group == true {
            let partner = G.hand(G.partner(clearOf: G.share(box.rect)))
            regions.append(partner)
            selected.insert(partner.id)
        }
        var starts: [UUID: Rect64] = [:]
        if box.anchored, let start = row.expected.start { starts[region.id] = start }
        return (region, neighbours, try canvas(regions, selected: selected, starts: starts, zoom: zoom))
    }

    /// The rows of boxes that share a fill: a level pair's share, a box held
    /// by a wider one, a box whose fill holds another line's letter, and a
    /// pair not level on one line.
    nonisolated static let byClause = ["J-C-personal-nudge-right", "J-C-b1-pobox-nudge-right", "J-C-b1-sablebrook-nudge-right",
                           "J-C-limit-taller-region-level-test"]

    @Test("A box sharing a fill, selected alone, is shown on its start by its clause; its neighbours stay on their own",
          arguments: byClause)
    func sharedFillByClause(id: String) async throws {
        let row = try Self.row(id)
        var page: SamplePage? = Self.recipe(id) == nil ? nil : try await SamplePage()
        for zoom in Self.zooms {
            let (box, neighbours, c) = try canvas(for: row, zoom: zoom)
            let shown = c.overlay.shownRect(for: box)
            #expect(Self.sixtyFourths(shown, c) == row.expected.shownAtTap?.edges, "\(id) at \(zoom): \(Self.sixtyFourths(shown, c))")
            expectMarks(on: shown, of: box.id, in: c, "\(id) at \(zoom)")
            for n in neighbours {
                #expect(Self.drawn(.line, "line:\(n.id)", in: Self.steps(c)) == c.overlay.pdfNormalizedToOverlay(n.normalizedRect),
                        "\(id): a neighbour's line stays on its own rectangle")
            }
            withExtendedLifetime(c) {}
            // The same row on the page it was read from, through that page's real plan.
            if page != nil {
                let joined = try await expectShownOnTheRealPlan(row, on: &page!, zoom: zoom)
                #expect(joined == Self.joinedOnThePage(id), "\(id): the real plan joins the box: \(joined)")
            }
        }
    }

    @Test("A pair not level on one line shows the whole shared fill, and its first edit steps nowhere", arguments: zooms)
    func notLevelShowsTheWholeFill(zoom: CGFloat) throws {
        let row = try Self.row("J-C-limit-taller-region-level-test")
        let (box, _, c) = try canvas(for: row, zoom: zoom)
        let start = try #require(row.expected.start)
        #expect(Self.sixtyFourths(c.overlay.shownRect(for: box), c) == start.edges, "the whole fill")
        let gesture = try #require(row.inputs.gesture)
        let (handle, travel) = try #require(G.handleDrags(gesture).first)
        // The row's drag is a sixty-fourth-point gesture: it is driven at the zoom the
        // gesture rows are run at, where the slop and the handles are that fine.
        c.overlay.snapZoomScaleOverride = G.zoom
        let down = G.grabbable(handle, in: c.overlay.shownRect(for: box), overlay: c.overlay)
        let path = G.path(from: down, travel: travel)
        let touch = StubTouch(location: down, view: c.overlay)
        c.overlay.touchesBegan([touch], with: nil)
        #expect(c.overlay.activeResizeHandle == handle, "the \(handle) handle shown on the fill is grabbed")
        touch.move(to: path[0])
        c.overlay.touchesMoved([touch], with: nil)
        let midway = G.sixtyFourths(try #require(c.copy(box.id)).normalizedRect)
        #expect(midway[1] == start.minY && midway[2] == start.maxX && midway[3] == start.maxY,
                "no step at the slop: \(midway)")
        touch.move(to: path[1])
        c.overlay.touchesMoved([touch], with: nil)
        c.overlay.touchesEnded([touch], with: nil)
        #expect(c.stored(box.id).map { G.sixtyFourths($0.normalizedRect) } == row.expected.rect?.edges)
        withExtendedLifetime(c) {}
    }

    // MARK: - Not the exception

    @Test("A box drawn by hand, handed a start that differs from it, is shown on its own rectangle", arguments: zooms)
    func handBoxIsNotTheException(zoom: CGFloat) throws {
        let hand = G.hand(G.share(Self.own))
        let c = try canvas([hand], selected: [hand.id], starts: [hand.id: Self.start], zoom: zoom)
        let ownOnCanvas = Self.onCanvas(Self.own, c)
        #expect(c.overlay.shownRect(for: hand) == ownOnCanvas)
        expectMarks(on: ownOnCanvas, of: hand.id, in: c, "drawn by hand")
        withExtendedLifetime(c) {}
    }

    @Test("Touched down on and held before the slop, the box stays shown on its start", arguments: zooms)
    func noJumpAtTouchDown(zoom: CGFloat) throws {
        let found = G.found(G.share(Self.own))
        let c = try canvas([found], selected: [found.id], starts: [found.id: Self.start], zoom: zoom)
        let shown = Self.onCanvas(Self.start, c)
        let touch = StubTouch(location: G.body(Self.onCanvas(Self.own, c)), view: c.overlay)
        c.overlay.touchesBegan([touch], with: nil)
        #expect(c.overlay.isDraggingExistingRegion, "a move began")
        #expect(c.overlay.shownRect(for: found) == shown, "still on the start at touch-down")
        #expect(Self.drawn(.line, "line:\(found.id)", in: Self.steps(c)) == shown, "the line has not jumped back")
        c.overlay.touchesCancelled([touch], with: nil)
        withExtendedLifetime(c) {}
    }

    @Test("With Add to Selection on, one found box selected is shown on its own rectangle, with its dots", arguments: zooms)
    func addToSelectionIsNotTheException(zoom: CGFloat) throws {
        let found = G.found(G.share(Self.own))
        let c = try canvas([found], selected: [found.id], starts: [found.id: Self.start], zoom: zoom, addToSelection: true)
        let ownOnCanvas = Self.onCanvas(Self.own, c)
        #expect(c.overlay.shownRect(for: found) == ownOnCanvas)
        let steps = Self.steps(c)
        #expect(Self.drawn(.line, "line:\(found.id)", in: steps) == ownOnCanvas, "the line")
        let dots = Self.centres(.dots, of: found.id, mark: "dot", in: steps)
        let handles = Self.centres(.handles, of: found.id, mark: "handle", in: steps)
        let f = c.overlay.fingerScale
        #expect(!dots.isEmpty || !handles.isEmpty, "the box shows its marks")
        if !dots.isEmpty {
            #expect(Self.same(dots, RedactionOverlayView.selectionDotCentres(for: ownOnCanvas, fingerScale: f)), "the dots")
        }
        if !handles.isEmpty {
            #expect(Self.same(handles, RedactionOverlayView.handleCentres(for: ownOnCanvas, fingerScale: f).map(\.1)),
                    "the handles")
        }
        withExtendedLifetime(c) {}
    }

    // MARK: - The touch area

    /// A start reaching 25 points past the box on every side: a point 12
    /// points below the box lies past the reach every box has around its
    /// own rectangle (8 points on screen), inside the start, and clear of
    /// the start's handles.
    static let farStart = Rect64(minX: own.minX - 1600, minY: own.minY - 1600, maxX: own.maxX + 1600, maxY: own.maxY + 1600)

    func farCanvas(zoom: CGFloat) throws -> (RedactionRegion, G.Canvas, CGPoint) {
        let found = G.found(G.share(Self.own))
        let c = try canvas([found], selected: [found.id], starts: [found.id: Self.farStart], zoom: zoom)
        let ownOnCanvas = Self.onCanvas(Self.own, c)
        let point = CGPoint(x: ownOnCanvas.minX + 2, y: ownOnCanvas.maxY + 12)
        #expect(Self.onCanvas(Self.farStart, c).contains(point), "inside the start")
        #expect(!ownOnCanvas.insetBy(dx: -8 * c.overlay.fingerScale, dy: -8 * c.overlay.fingerScale).contains(point),
                "past the reach around the box's own rectangle")
        return (found, c, point)
    }

    @Test("A touch on the start outside the box's own reach moves the box, grabbed on the start", arguments: zooms)
    func touchOnTheFillMovesTheBox(zoom: CGFloat) throws {
        let (found, c, point) = try farCanvas(zoom: zoom)
        #expect(c.overlay.hitTarget(at: point, handles: true) == .region(found.id), "the box's body")
        G().drag(c, from: point, through: G.path(from: point, travel: CGVector(dx: 10, dy: 0)), grab: .move)
        let s = Self.farStart
        #expect(c.stored(found.id).map { G.sixtyFourths($0.normalizedRect) }
                == [s.minX + 640, s.minY, s.maxX + 640, s.maxY], "moved 10 points from its start")
        withExtendedLifetime(c) {}
    }

    final class StubHover: UIHoverGestureRecognizer {
        var point: CGPoint = .zero
        var stubState: UIGestureRecognizer.State = .began
        override func location(in view: UIView?) -> CGPoint { point }
        override var state: UIGestureRecognizer.State {
            get { stubState }
            set { stubState = newValue }
        }
    }

    @Test("At that point a long press gives the box's menu, a hover is on the box, and the overlay claims the touch",
          arguments: zooms)
    func fillReachesMenuHoverAndClaim(zoom: CGFloat) throws {
        let (found, c, point) = try farCanvas(zoom: zoom)
        let menu = c.overlay.contextMenuInteraction(UIContextMenuInteraction(delegate: c.overlay),
                                                    configurationForMenuAtLocation: point)
        #expect((menu?.identifier as? NSUUID).map { $0 as UUID } == found.id, "the box's menu")
        let hover = StubHover(target: nil, action: nil)
        hover.point = point
        c.overlay.handleHover(hover)
        #expect(c.state.hoveredRegionID == found.id, "the hover is on the box")
        #expect(c.overlay.hitTest(point, with: nil) != nil, "the overlay claims the touch")
        withExtendedLifetime(c) {}
    }

    // MARK: - The case table, through the overlay

    @Test("The case table is the one of record, with its 22 rows of a found box shown at its tap")
    func theTableIsTheOneOfRecord() throws {
        let digest = SHA256.hash(data: try Self.tableData()).map { String(format: "%02x", $0) }.joined()
        #expect(digest == Self.tableSHA256)
        #expect(try Self.rows().count == 22)
        #expect(try Self.rows().allSatisfy { $0.expected.shownAtTap != nil }, "each row says where its box is shown")
    }

    @Test("Each of the table's rows is shown at the tap where the row says, with its start handed to the reader")
    func everyRowIsShownWhereItSays() async throws {
        let rows = try Self.rows()
        #expect(rows.count == 22)
        for row in rows {
            let (box, _, c) = try canvas(for: row, zoom: 1)
            let shown = c.overlay.shownRect(for: box)
            #expect(Self.sixtyFourths(shown, c) == row.expected.shownAtTap?.edges,
                    "\(row.id): shown at \(Self.sixtyFourths(shown, c))")
            #expect(Self.drawn(.line, "line:\(box.id)", in: Self.steps(c)) == shown, "\(row.id): the line")
            withExtendedLifetime(c) {}
        }
        // Each row of a box sharing a fill on the sample page, through the page's real plan.
        var page = try await SamplePage()
        let sharing = rows.filter { Self.recipe($0.id) != nil }
        #expect(sharing.count == 10)
        var joined = 0
        for row in sharing {
            if try await expectShownOnTheRealPlan(row, on: &page, zoom: 1) { joined += 1 }
        }
        #expect(joined == sharing.filter { Self.joinedOnThePage($0.id) }.count, "rows the real plan joins: \(joined)")
    }

    // MARK: - A box sharing a fill, through the sample page's real plan

    /// How the sample page places a shared-fill row's box and its
    /// neighbours: the pair by Search "Personal" and "Checking", the address
    /// block's boxes by the statement's Searches and Scan. Nil for the row
    /// read from a made-up page, which has no page to read here.
    static func recipe(_ id: String) -> S.Recipe? {
        if id.hasPrefix("J-C-personal-") || id.hasPrefix("J-C-checking-") { return .pair }
        if id.hasPrefix("J-C-b1-") { return .statement }
        return nil
    }

    /// Whether the page's real plan joins the row's box with its
    /// neighbours: the pair, yes; the address block's boxes it holds alone
    /// (`FirstEditSamplePageTests.aloneOnThePage`).
    static func joinedOnThePage(_ id: String) -> Bool { recipe(id) == .pair }

    /// The sample page, read once, with each recipe's boxes placed once.
    struct SamplePage {
        let pdf: PDFDocument
        let documentState: DocumentState
        var placed: [S.Recipe: [RedactionRegion]] = [:]
        init() async throws {
            pdf = try S.samplePDF()
            documentState = try await S.documentState(pdf)
        }
    }

    /// The row's box, as the app places it on the sample page, selected
    /// alone on an overlay that reads the page's real plan: shown, with its
    /// line, keyline and handles, on the start that plan gives it, and each
    /// neighbour's line on its own rectangle. Returns whether the plan
    /// joins the box with another.
    func expectShownOnTheRealPlan(_ row: Row, on page: inout SamplePage, zoom: CGFloat) async throws -> Bool {
        let box = try #require(row.inputs.box)
        let recipe = try #require(Self.recipe(row.id), "\(row.id): placed on the sample page")
        if page.placed[recipe] == nil { page.placed[recipe] = await S.placed(page.pdf, S.modes(recipe)) }
        let regions = try #require(page.placed[recipe])
        let found = try #require(S.at(box.rect, in: regions).first,
                                 "\(row.id): a box at \(box.rect), on its line \(S.onTheLine(box.rect, regions))")
        let neighbours = try (box.neighbours ?? []).map { r in
            try #require(S.at(r, in: regions).first, "\(row.id): a neighbour at \(r), on its line \(S.onTheLine(r, regions))")
        }
        let coordinator = try S.coordinator(page.documentState)
        let c = try G().mount(regions, selected: [found.id], starts: [:], coordinator: coordinator)
        c.overlay.snapZoomScaleOverride = zoom
        c.overlay.startReader = coordinator.firstEditStartReader(pageIndex: 0)
        let plan = try #require(coordinator.planAtRead(pageIndex: 0))
        c.state.drawnPlans[0] = plan.stamped(pageVersion: c.state.pageVersion(0), fromStoredRegions: true)
        let start = try #require(coordinator.firstEditStartReader(pageIndex: 0)(found.id), "\(row.id): a start")
        let shown = c.overlay.shownRect(for: found)
        #expect(shown == c.overlay.pdfNormalizedToOverlay(start.share), "\(row.id) at \(zoom): shown on the real plan's start")
        expectMarks(on: shown, of: found.id, in: c, "\(row.id) at \(zoom), on the real plan")
        for n in neighbours where n.id != found.id {
            #expect(Self.drawn(.line, "line:\(n.id)", in: Self.steps(c)) == c.overlay.pdfNormalizedToOverlay(n.normalizedRect),
                    "\(row.id): a neighbour's line stays on its own rectangle, on the real plan")
        }
        withExtendedLifetime(c) {}
        return (plan.boxes.first { $0.regionIDs.contains(found.id) }?.regionIDs.count ?? 0) > 1
    }

    // MARK: - On the sample page, through its real plan

    typealias S = FirstEditSamplePageTests

    /// Each box of `boxes` selected alone on an overlay on `coordinator`,
    /// reading its start from the page's real plan: shown on that start.
    func expectShownOnTheRealStart(_ boxes: [RedactionRegion], of regions: [RedactionRegion],
                                   coordinator: PDFViewCoordinator, clause: Int?, _ what: String) throws {
        for box in boxes {
            let c = try G().mount(regions, selected: [box.id], starts: [:], coordinator: coordinator)
            c.overlay.startReader = coordinator.firstEditStartReader(pageIndex: 0)
            c.state.drawnPlans[0] = try #require(coordinator.planAtRead(pageIndex: 0))
                .stamped(pageVersion: c.state.pageVersion(0), fromStoredRegions: true)
            let start = try #require(coordinator.firstEditStartReader(pageIndex: 0)(box.id), "\(what): a start")
            if let clause { #expect(start.clause == clause, "\(what): clause \(start.clause)") }
            let shown = c.overlay.shownRect(for: box)
            #expect(shown == c.overlay.pdfNormalizedToOverlay(start.share), "\(what): shown on the plan's start")
            #expect(Self.drawn(.line, "line:\(box.id)", in: Self.steps(c)) == shown, "\(what): the line")
            withExtendedLifetime(c) {}
        }
    }

    @Test("On the sample page, each box the real plan holds alone or joins is shown on the start that plan gives")
    func onTheSamplePageShownOnTheRealStart() async throws {
        let pdf = try S.samplePDF()
        let documentState = try await S.documentState(pdf)
        // The statement's boxes: the four beside a wide Address box are each
        // alone in a plan box (clause 1); "hartwell" is held inside the
        // e-mail box (clauses 2 and 3).
        let statement = await S.placed(pdf, S.modes(.statement))
        let coordinator = try S.coordinator(documentState)
        let table = try G.table().cases
        for id in S.aloneOnThePage {
            let rect = try #require(table.first { $0.id == id }?.inputs.box).rect
            let boxes = S.at(rect, in: statement)
            try #require(!boxes.isEmpty, "\(id): a box at \(rect)")
            try expectShownOnTheRealStart(boxes, of: statement, coordinator: coordinator, clause: 1, id)
        }
        for (rect, clause) in S.joined {
            let boxes = S.at(rect, in: statement)
            try #require(!boxes.isEmpty, "a box at \(rect)")
            try expectShownOnTheRealStart(boxes, of: statement, coordinator: coordinator, clause: clause, "\(rect)")
        }
        // The name box, and the pair Search makes on one line.
        for recipe in [S.Recipe.name, .pair] {
            let regions = await S.placed(pdf, S.modes(recipe))
            try #require(!regions.isEmpty)
            try expectShownOnTheRealStart(regions, of: regions, coordinator: try S.coordinator(documentState),
                                          clause: nil, "\(recipe)")
        }
    }

    /// Runs where the run asks for it, on a simulator that carries the name
    /// model: the model is checked first, so a run without it fails here
    /// rather than passing on boxes Scan never placed.
    @Test("Where the name model tags names, each capital line's three joined boxes are shown on their starts",
          .enabled(if: ProcessInfo.processInfo.environment["FIRST_EDIT_SAMPLE_NAMES"] == "1",
                   "runs where FIRST_EDIT_SAMPLE_NAMES=1, on a simulator that holds the name model"))
    func theNamedLinesShownOnTheirStarts() async throws {
        let text = "Last Friday Robert Miller met Sarah Thompson at the branch."
        let tagger = NameDetector.makeNameTagger(for: text)
        var names = 0
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType) { tag, _ in
            if tag == .personalName { names += 1 }
            return true
        }
        try #require(names > 0, "the name model tags nothing in this process; this case needs a simulator that carries it")
        let pdf = try S.samplePDF()
        let statement = await S.placed(pdf, S.modes(.statement))
        let coordinator = try S.coordinator(try await S.documentState(pdf))
        for line in S.namedLines {
            let boxes = S.at(line.delia, in: statement) + S.at(line.hartwell, in: statement)
            try #require(boxes.count == 3, "\(line.delia): \(boxes.count) boxes")
            try expectShownOnTheRealStart(boxes, of: statement, coordinator: coordinator, clause: 3, "\(line.delia.minY)")
        }
    }
}
