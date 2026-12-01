import Testing
import Foundation
import CoreGraphics
import UIKit
import PDFKit
@testable import ResectaApp
@testable import RedactionEngine

// The editor's gestures keep a box on the page as PDFKit places it on the
// canvas (`pageRectOnCanvas`), the rectangle the maps divide by, not the
// canvas's bounds, which PDFKit rounds to the screen's pixels. On an A4
// page the bounds are 595.333 x 842 against the page's 595.276 x 841.89,
// so a box held in the bounds is stored up to 0.11 pt past the page. The
// whole-page mark is found by `RedactionState.isWholePage`, each edge
// within `shareSlack`, since the store map need not carry a full side
// through exactly when the page's corner is not the canvas's.
// The pages are BoxPlaceCheckTests' own: 5 is A4 at 0°, 6 A4 at 90°,
// 7 the 401.123 x 577.777 crop at 270°, 9 the same crop at 180°.

/// A touch at a point in the overlay's own points.
private final class CanvasTouch: UITouch {
    var point: CGPoint
    private let target: UIView
    init(at point: CGPoint, on target: UIView) { self.point = point; self.target = target; super.init() }
    override func location(in view: UIView?) -> CGPoint { (view ?? target).convert(point, from: target) }
    override func previousLocation(in view: UIView?) -> CGPoint { location(in: view) }
    override var view: UIView? { target }
    override var window: UIWindow? { target.window }
}

@Suite("The editor's gestures keep a box on the page as PDFKit places it")
@MainActor
struct WholePageFitTests {

    nonisolated static let pages = [5, 6, 7, 9]
    typealias Canvas = BoxPlaceCheckTests.Canvas

    /// A finger from `start` to `end`, in the overlay's points, in four steps.
    static func gesture(_ c: Canvas, from start: CGPoint, to end: CGPoint) {
        let touch = CanvasTouch(at: start, on: c.overlay)
        c.overlay.touchesBegan([touch], with: nil)
        for step in 1...4 {
            let t = CGFloat(step) / 4
            touch.point = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
            c.overlay.touchesMoved([touch], with: nil)
        }
        c.overlay.touchesEnded([touch], with: nil)
    }

    static func select(_ c: Canvas, _ ids: Set<UUID>) {
        c.state.selectedRegionID = ids.count == 1 ? ids.first : nil
        c.overlay.configure(with: c.state.regions[c.overlay.pageIndex] ?? [], selectedIDs: ids)
    }

    /// Each stored share lies on the unit square, to `shareSlack`.
    static func onThePage(_ c: Canvas, _ what: String) {
        let e = RedactionState.shareSlack
        for region in c.state.regions[c.overlay.pageIndex] ?? [] {
            let r = region.normalizedRect
            #expect(r.minX >= -e && r.minY >= -e && r.maxX <= 1 + e && r.maxY <= 1 + e,
                    "\(BoxPlaceCheckTests.cases[c.overlay.pageIndex]) after \(what): \(r) lies past the page")
        }
    }

    @Test("A draw, a resize, a move and a group move pushed past each edge store their boxes on the page",
          arguments: pages)
    func doorsStoreOnThePage(pageIndex: Int) throws {
        let c = try BoxPlaceCheckTests.canvas(pageIndex)
        let p = c.overlay.pageRectOnCanvas
        let mid = CGPoint(x: p.midX, y: p.midY)
        // The draw, past the far corner, then past the near one.
        c.overlay.isDrawingMode = true
        c.overlay.activeShapeTool = .rectangle
        Self.gesture(c, from: mid, to: CGPoint(x: p.maxX + 60, y: p.maxY + 60))
        Self.onThePage(c, "a draw past the far corner")
        let far = c.overlay.pdfNormalizedToOverlay(try #require(c.state.regions[pageIndex]?.last?.normalizedRect))
        #expect(abs(far.maxX - p.maxX) < 1e-9 && abs(far.maxY - p.maxY) < 1e-9,
                "the band reached the page's far corner on the canvas: \(far) in \(p)")
        // The second band starts an eighth of the page short of the middle,
        // so its far corner, where its handle is touched below, does not sit
        // on the first box's edge.
        Self.gesture(c, from: CGPoint(x: p.midX - p.width / 8, y: p.midY - p.height / 8),
                     to: CGPoint(x: p.minX - 60, y: p.minY - 60))
        Self.onThePage(c, "a draw past the near corner")
        c.overlay.isDrawingMode = false
        let ids = try #require(c.state.regions[pageIndex]?.map(\.id))
        try #require(ids.count == 2, "both draws stored a box")
        func centre(_ id: UUID) throws -> CGPoint {
            let r = try #require(c.state.regions[pageIndex]?.first { $0.id == id }?.normalizedRect)
            let shown = c.overlay.pdfNormalizedToOverlay(r)
            return CGPoint(x: shown.midX, y: shown.midY)
        }
        // A resize of the second box by its bottom-right handle, past the far
        // edges, before any move: its far corner then lies inside no other
        // box (a selected box's handle gives way to a box that holds the
        // touch).
        Self.select(c, [ids[1]])
        let box = c.overlay.pdfNormalizedToOverlay(
            try #require(c.state.regions[pageIndex]?.first { $0.id == ids[1] }?.normalizedRect))
        let corner = RedactionOverlayView.handlePoint(.bottomRight, in: box)
        try #require(c.overlay.hitTestResizeHandle(at: corner) != nil, "the touch lands on a handle")
        Self.gesture(c, from: corner, to: CGPoint(x: corner.x + 2000, y: corner.y + 2000))
        Self.onThePage(c, "a resize past the far edges")
        // A move of the first box, held at the far edges, then at the near
        // ones. Its centre lies in the resized box too, and a touch goes to
        // the smaller box: the first.
        Self.select(c, [ids[0]])
        var at = try centre(ids[0])
        Self.gesture(c, from: at, to: CGPoint(x: at.x + 2000, y: at.y + 2000))
        Self.onThePage(c, "a move past the far edges")
        at = try centre(ids[0])
        Self.gesture(c, from: at, to: CGPoint(x: at.x - 2000, y: at.y - 2000))
        Self.onThePage(c, "a move past the near edges")
        // A group move, past the far edges, then the near ones.
        Self.select(c, Set(ids))
        at = try centre(ids[0])
        Self.gesture(c, from: at, to: CGPoint(x: at.x + 2000, y: at.y + 2000))
        Self.onThePage(c, "a group move past the far edges")
        Self.select(c, Set(ids))
        at = try centre(ids[0])
        Self.gesture(c, from: at, to: CGPoint(x: at.x - 2000, y: at.y - 2000))
        Self.onThePage(c, "a group move past the near edges")
        withExtendedLifetime((c.coordinator, c.window)) {}
    }

    @Test("The whole-page mark, dragged both ways, is still the whole page: the bar reads it as marked and the menu offers no Duplicate",
          arguments: pages)
    func wholePageMarkKeptAfterADrag(pageIndex: Int) throws {
        let c = try BoxPlaceCheckTests.canvas(pageIndex)
        let mark = PageNavigationBar.wholePageRegion()
        c.state.addRegion(mark, page: pageIndex, undoManager: nil)
        let p = c.overlay.pageRectOnCanvas
        for (dx, dy): (CGFloat, CGFloat) in [(40, 30), (-80, -60), (25, -45)] {
            Self.select(c, [mark.id])
            let at = CGPoint(x: p.midX, y: p.midY)
            Self.gesture(c, from: at, to: CGPoint(x: at.x + dx, y: at.y + dy))
            let stored = try #require(c.state.regions[pageIndex]?.first { $0.id == mark.id })
            let what = "\(BoxPlaceCheckTests.cases[pageIndex]) after a drag by (\(dx), \(dy))"
            #expect(RedactionState.isWholePage(stored.normalizedRect), "\(what): \(stored.normalizedRect)")
            #expect(PageNavigationBar.isWholePageMarked(page: pageIndex, in: c.state), "\(what): the bar lost the mark")
            let rows = RedactionOverlayView.contextMenuRows(
                for: stored, selectedIDs: [mark.id], infoTitle: nil, canSelectAllOnPage: true, showsRationale: false)
            #expect(!rows.contains(.duplicate), "\(what): the menu offers Duplicate on the mark")
            Self.onThePage(c, what)
        }
        #expect(c.state.regions[pageIndex]?.count == 1)
        withExtendedLifetime((c.coordinator, c.window)) {}
    }

    // One function a page: under a fault the app's debug check on a resize
    // may stop the run, and a stop ends the rest of a function's pages, never
    // the next function. The four together take each page of `pages`.
    @Test("A box resized flat against either side edge of the page is held at the page floor, on the page",
          arguments: [5])
    func theFloorHoldsOnThePage(pageIndex: Int) throws {
        #expect(Self.pages == [5, 6, 7, 9], "the floor's four functions take each page of pages")
        try Self.floorHoldsOnThePage(pageIndex)
    }

    @Test("On page 6, a box resized flat against either side edge of the page is held at the page floor, on the page")
    func theFloorHoldsOnPage6() throws { try Self.floorHoldsOnThePage(6) }

    @Test("On page 7, a box resized flat against either side edge of the page is held at the page floor, on the page")
    func theFloorHoldsOnPage7() throws { try Self.floorHoldsOnThePage(7) }

    @Test("On page 9, a box resized flat against either side edge of the page is held at the page floor, on the page")
    func theFloorHoldsOnPage9() throws { try Self.floorHoldsOnThePage(9) }

    static func floorHoldsOnThePage(_ pageIndex: Int) throws {
        let c = try BoxPlaceCheckTests.canvas(pageIndex)
        let p = c.overlay.pageRectOnCanvas
        // A box against each side edge in turn; the handle on its other side
        // dragged past that edge flips it about the edge, the cut leaves it
        // no width, and the page floor holds it. Both sides are taken, since
        // the canvas's rounded bounds may differ from the page at either.
        // The box is tall enough on screen for a side's middle handle, which
        // is drawn only from `edgeHandleShortestSide` on-screen points.
        let tall = (ResectaTokens.Canvas.edgeHandleShortestSide + 20) * c.overlay.fingerScale
        let sides: [(box: CGRect, handle: RedactionOverlayView.ResizeHandle, past: CGFloat, name: String)] = [
            (CGRect(x: p.maxX - 40, y: p.midY - tall / 2, width: 40, height: tall), .leftCenter, p.maxX + 60, "right"),
            (CGRect(x: p.minX, y: p.midY - tall / 2, width: 40, height: tall), .rightCenter, p.minX - 60, "left"),
        ]
        for side in sides {
            let region = RedactionRegion(id: UUID(), normalizedRect: c.overlay.overlayToPDFNormalized(side.box),
                                         source: .manual)
            c.state.addRegion(region, page: pageIndex, undoManager: nil)
            Self.select(c, [region.id])
            let handle = RedactionOverlayView.handlePoint(side.handle, in: side.box)
            try #require(c.overlay.hitTestResizeHandle(at: handle) == side.handle,
                         "\(BoxPlaceCheckTests.cases[pageIndex]), \(side.name) edge: the touch lands on the middle handle")
            Self.gesture(c, from: handle, to: CGPoint(x: side.past, y: handle.y))
            Self.onThePage(c, "a resize flipped past the \(side.name) edge")
            let stored = try #require(c.state.regions[pageIndex]?.first { $0.id == region.id }?.normalizedRect)
            // The drag is across the screen; on a turned page the screen's
            // width is the page's height, so the hold is read there.
            let turned = BoxPlaceCheckTests.cases[pageIndex].rotation % 180 != 0
            let held = turned ? stored.height : stored.width
            #expect(held >= RedactionRegion.editFloor * (1 - 1e-9),
                    "\(BoxPlaceCheckTests.cases[pageIndex]), \(side.name) edge: held at the page floor: \(stored)")
            c.state.removeRegion(region.id, page: pageIndex, undoManager: nil)
        }
        withExtendedLifetime((c.coordinator, c.window)) {}
    }

    @Test("The whole-page predicate: each edge within the slack of the unit square, and no further")
    func wholePagePredicate() {
        let e = RedactionState.shareSlack
        // Inside the slack by half of it: an edge set at the slack itself lands a
        // rounding step past it once 1 is added (1 + 1e-12 - 1 = 1.00009e-12).
        let h = e / 2
        #expect(RedactionState.isWholePage(CGRect(x: 0, y: 0, width: 1, height: 1)))
        #expect(RedactionState.isWholePage(CGRect(x: h, y: -h, width: 1, height: 1 + h)))
        #expect(RedactionState.isWholePage(CGRect(x: 9.5e-17, y: 0, width: 1 - 9.5e-17, height: 1)))
        #expect(!RedactionState.isWholePage(CGRect(x: 9.6e-5, y: -1.3e-4, width: 1, height: 1)))
        #expect(!RedactionState.isWholePage(CGRect(x: 0, y: 0, width: 1, height: 1 - 3 * e)))
        #expect(!RedactionState.isWholePage(CGRect(x: 0, y: 0, width: 0.5, height: 1)))
    }

    /// The exact comparisons with the unit square in `text`, comment lines
    /// skipped and spaces dropped: `==` or `!=` on either side of the unit
    /// square however it is spelt (CGRect or `.init`, x/y/width/height or
    /// origin and size, whole or decimal), and a side compared exactly with 1.
    static func exactUnitSquareComparisons(_ text: String) -> [String] {
        let code = text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\t", with: "")
            .replacingOccurrences(of: "\n", with: "")
        let zero = "(0(\\.0+)?|\\.zero)", one = "1(\\.0+)?"
        let square = "(CGRect(\\.init)?|\\.init)\\((x:\(zero),y:\(zero),width:\(one),height:\(one)"
            + "|origin:(\\.zero|CGPoint\\(x:\(zero),y:\(zero)\\)),size:CGSize\\(width:\(one),height:\(one)\\))\\)"
        let patterns = [
            "(==|!=)\(square)", "\(square)(==|!=)",
            "\\.equalTo\\(\(square)\\)", "\(square)\\.equalTo\\(",
            "\\.(width|height|maxX|maxY|size)(==|!=)(\(one)|CGSize\\(width:\(one),height:\(one)\\))(?![0-9.])",
            "(?<![0-9.])\(one)(==|!=)[A-Za-z_][A-Za-z0-9_.]*\\.(width|height|maxX|maxY)\\b",
        ]
        return patterns.flatMap { pattern -> [String] in
            guard let re = try? NSRegularExpression(pattern: pattern) else { return ["bad pattern \(pattern)"] }
            return re.matches(in: code, range: NSRange(code.startIndex..., in: code))
                .compactMap { Range($0.range, in: code).map { String(code[$0]) } }
        }
    }

    @Test("No exact comparison with the unit square is left in the app's sources")
    func noExactUnitSquareComparison() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        try #require(files.count > 100, "the app's sources were read (\(files.count) files)")
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            let found = Self.exactUnitSquareComparisons(text)
            #expect(found.isEmpty, "\(file.lastPathComponent) compares a share with the unit square exactly: \(found)")
        }
    }

    @Test("The source pin reads each spelling of an exact unit-square comparison, and leaves the literal that makes the mark")
    func sourcePinFindsEachSpelling() {
        let caught = [
            "r == CGRect(x: 0, y: 0, width: 1, height: 1)",
            "CGRect(x: 0, y: 0, width: 1, height: 1) == r",
            "r != .init(x: 0, y: 0, width: 1, height: 1)",
            "r == CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)",
            "r == CGRect(origin: .zero, size: CGSize(width: 1, height: 1))",
            "r.size == CGSize(width: 1, height: 1)",
            "if r.width == 1 && r.height == 1 {",
            "1 == region.normalizedRect.width",
            "r == CGRect.init(x: 0, y: 0, width: 1, height: 1)",
            "r == CGRect(x: .zero, y: .zero, width: 1, height: 1)",
            "r ==\n    CGRect(x: 0, y: 0,\n           width: 1, height: 1)",
            "if r.maxX == 1 || r.maxY == 1 {",
            "1 == r.maxY",
            "r.equalTo(CGRect(x: 0, y: 0, width: 1, height: 1))",
            "CGRect(x: 0, y: 0, width: 1, height: 1).equalTo(r)",
        ]
        for line in caught { #expect(!Self.exactUnitSquareComparisons(line).isEmpty, "\(line)") }
        let left = [
            "let mark = CGRect(x: 0, y: 0, width: 1, height: 1)",
            "// r == CGRect(x: 0, y: 0, width: 1, height: 1)",
            "if r.width == 12 {",
            "if r.width == 1.5 {",
            "if r.maxX == 12 {",
            "let mark = CGRect.init(x: 0, y: 0, width: 1, height: 1)",
            "RedactionState.isWholePage(r)",
        ]
        for line in left { #expect(Self.exactUnitSquareComparisons(line).isEmpty, "\(line)") }
    }
}
