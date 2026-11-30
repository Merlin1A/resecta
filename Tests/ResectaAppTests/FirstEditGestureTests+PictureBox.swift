import CoreGraphics
import Foundation
import PDFKit
import Testing
import UIKit
@testable import RedactionEngine
@testable import ResectaApp

// A box placed from the page's picture (read by recognition, or a face) is
// painted as its rectangle plus 1.5 points on every side. Its first move or
// resize starts from that whole fill, its start, and from then on it is a
// box by hand: its line and its fill are one rectangle, and a second edit
// adds no margin. The page's plan here is the one the editor draws
// (`DrawnPlan`), made from the stored regions with the switch off.

extension FirstEditGestureTests {

    /// A box placed from the page's picture at `share`: a match read by
    /// recognition, so neither placed from the page's text nor anchored.
    static func picture(_ share: CGRect) -> RedactionRegion {
        RedactionRegion(id: UUID(), normalizedRect: share, source: .searchMatch(term: "8043"))
    }

    /// The page's plan of `regions`, as the editor draws it with the switch
    /// off, made with `read` when one is given. A plan made with no read is
    /// made with no words and gives no first-edit start.
    static func plan(_ regions: [RedactionRegion], read: RunRecord.PageRead? = nil) -> DrawnPlan {
        DrawnPlan(pageIndex: 0, regions: regions, cropBox: pageSize, rotation: 0, switchOn: false,
                  exportDPI: 300, fillColor: .black, read: read)
    }

    /// The read of a blank page of this size, as the editor reads a page: a
    /// page with no words, as a scanned page has none in its text.
    static func blankPageRead() async throws -> RunRecord.PageRead {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize)).pdfData { $0.beginPage() }
        let document = try #require(PDFDocument(data: data))
        let reads = await RunRecord.PageRead.reads(of: SendablePDFDocument(document), pages: [0], hasHiddenOCG: false)
        return try #require(reads[0], "a blank page has a read")
    }

    /// The first-edit start the page's plan, made with the blank page's
    /// read, gives `box`.
    static func start(of box: RedactionRegion) async throws -> DrawnPlan.FirstEditStart {
        try #require(plan([box], read: try await blankPageRead()).firstEditStart(for: box.id),
                     "the plan gives the box a start")
    }

    /// The paint the plan gives a box drawn by hand at `share`: the box as
    /// drawn, in sixty-fourths, read as the plan reads any share.
    static func asDrawn(_ share: CGRect) -> [Int]? {
        let hand = RedactionRegion(id: UUID(), normalizedRect: share, source: .manual)
        return paint(of: hand.id, in: plan([hand]))
    }

    /// The paint of the plan's box for the region `id` alone, in sixty-fourths.
    static func paint(of id: UUID, in plan: DrawnPlan) -> [Int]? {
        plan.boxes.first { $0.regionIDs == [id] }.map { sixtyFourths($0.paint) }
    }

    /// A box 60 by 12 points, clear of the page's edges.
    static let pictureBox = Rect64(minX: 12800, minY: 24320, maxX: 12800 + 3840, maxY: 24320 + 768)

    /// `edges` with each side 1.5 points out.
    static func withMargin(_ edges: [Int]) -> [Int] {
        [edges[0] - 96, edges[1] - 96, edges[2] + 96, edges[3] + 96]
    }

    /// Mounts `box` with the start the page's plan gives it, then drags its
    /// right edge out by 5 points and, from the box as it then stands, by 3
    /// more. Returns the stored box after each drag, the plan's paint for it
    /// after each, and its start.
    func twoResizes(_ box: RedactionRegion) async throws
        -> (start: [Int], first: RedactionRegion, firstPaint: [Int]?, second: RedactionRegion, secondPaint: [Int]?) {
        let before = Self.plan([box], read: try await Self.blankPageRead())
        let start = try #require(before.firstEditStart(for: box.id), "the plan gives the picture box a start")
        #expect(start.clause == 1, "a picture box never joins: its start is its whole fill")
        #expect(Self.paint(of: box.id, in: before) == Self.sixtyFourths(start.share), "the start is the fill")
        let c = try mount([box], selected: [box.id], starts: [box.id: start.share])
        func dragRight(_ points: CGFloat) throws {
            let drawn = c.overlay.shownRect(for: try #require(c.copy(box.id)))
            let down = Self.grabbable(.rightCenter, in: drawn, overlay: c.overlay)
            drag(c, from: down, through: Self.path(from: down, travel: CGVector(dx: points, dy: 0)),
                 grab: .resize(.rightCenter))
        }
        try dragRight(5)
        let first = try #require(c.stored(box.id))
        let firstPaint = Self.paint(of: box.id, in: Self.plan(c.state.regions[0] ?? []))
        try dragRight(3)
        let second = try #require(c.stored(box.id))
        let secondPaint = Self.paint(of: box.id, in: Self.plan(c.state.regions[0] ?? []))
        withExtendedLifetime(c) {}
        return (Self.sixtyFourths(start.share), first, firstPaint, second, secondPaint)
    }

    @Test("A picture box's first resize starts from its fill and makes it a box by hand; a second adds no margin")
    func aPictureBoxFirstAndSecondResize() async throws {
        let box = Self.picture(Self.share(Self.pictureBox))
        #expect(FirstEdit.applies(to: box))
        #expect(Self.paint(of: box.id, in: Self.plan([box])) == Self.withMargin(Self.pictureBox.edges),
                "never edited, it paints its rectangle plus 1.5 points")
        let r = try await twoResizes(box)
        #expect(r.start == Self.withMargin(Self.pictureBox.edges))
        let afterFirst = [r.start[0], r.start[1], r.start[2] + 320, r.start[3]]
        #expect(Self.sixtyFourths(r.first.normalizedRect) == afterFirst, "the fill, its right edge 5 points out")
        #expect(r.first.editedByHand && !r.first.textAnchored)
        #expect(r.firstPaint == Self.asDrawn(r.first.normalizedRect), "planned as drawn: no margin")
        #expect(!FirstEdit.applies(to: r.first), "edited, it starts from its own rectangle")
        let afterSecond = [afterFirst[0], afterFirst[1], afterFirst[2] + 192, afterFirst[3]]
        #expect(Self.sixtyFourths(r.second.normalizedRect) == afterSecond, "3 points more, and no second 1.5")
        #expect(r.secondPaint == Self.asDrawn(r.second.normalizedRect), "still planned as drawn")
    }

    @Test("A text box encoded before the marks, edited then, reads as a picture box: its next edit grows it 1.5 points once")
    func aTextBoxFromBeforeTheMarksGrowsOnce() async throws {
        let text = RedactionRegion(id: UUID(), normalizedRect: Self.share(Self.pictureBox),
                                   source: .searchMatch(term: "delia"), textAnchored: true)
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(text)) as? [String: Any])
        object["textAnchored"] = false
        object.removeValue(forKey: "placedFromPageText")
        object.removeValue(forKey: "editedByHand")
        let old = try JSONDecoder().decode(RedactionRegion.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(!old.placedFromPageText && !old.textAnchored && !old.editedByHand, "neither mark")
        #expect(FirstEdit.applies(to: old), "read as a picture box not yet edited")
        let r = try await twoResizes(old)
        let afterFirst = [r.start[0], r.start[1], r.start[2] + 320, r.start[3]]
        #expect(r.start == Self.withMargin(Self.pictureBox.edges))
        #expect(Self.sixtyFourths(r.first.normalizedRect) == afterFirst, "grown by its 1.5 points once")
        #expect(r.first.editedByHand)
        #expect(Self.sixtyFourths(r.second.normalizedRect) == [afterFirst[0], afterFirst[1], afterFirst[2] + 192, afterFirst[3]],
                "then a box by hand")
    }

    // MARK: - With no start

    /// The paint the plan, made with no read as before the page's read is
    /// held, gives `box` as it is stored on `c`'s page.
    static func paintNow(_ c: Canvas, _ box: RedactionRegion) -> [Int]? {
        paint(of: box.id, in: plan(c.state.regions[0] ?? []))
    }

    /// A picture box's paint at `share`: the share as the plan reads it (a
    /// hand box's paint there), 1.5 points out on every side. A share the
    /// canvas wrote need not sit on whole sixty-fourths, and the plan reads
    /// its low edges down and its high edges up.
    static func withMargin(at share: CGRect) -> [Int]? {
        asDrawn(share).map { withMargin($0) }
    }

    @Test("A picture box whose move and resize take no start edits from its own rectangle and stays a picture box, painted with its margin; its first edit with a start makes it a box by hand")
    func aPictureBoxEditedWithNoStartStaysAPictureBox() async throws {
        let box = Self.picture(Self.share(Self.pictureBox))
        let c = try mount([box], selected: [box.id], starts: [:])
        let down = Self.body(c.overlay.pdfNormalizedToOverlay(box.normalizedRect))
        let touch = StubTouch(location: down, view: c.overlay)
        c.overlay.touchesBegan([touch], with: nil)
        #expect(c.overlay.isDraggingExistingRegion, "a move began")
        for p in Self.path(from: down, travel: CGVector(dx: 10, dy: 0)) {
            touch.move(to: p)
            c.overlay.touchesMoved([touch], with: nil)
        }
        #expect(c.copy(box.id)?.editedByHand == false, "past the slop the copy is not edited")
        c.overlay.touchesEnded([touch], with: nil)
        let moved = try #require(c.stored(box.id))
        let e = Self.pictureBox.edges
        #expect(Self.sixtyFourths(moved.normalizedRect) == [e[0] + 640, e[1], e[2] + 640, e[3]],
                "moved 10 points from its own rectangle")
        #expect(!moved.editedByHand && c.copy(box.id)?.editedByHand == false, "written not edited")
        #expect(FirstEdit.applies(to: moved), "still a picture box not yet edited")
        #expect(Self.paintNow(c, box) == Self.withMargin(at: moved.normalizedRect),
                "painted as moved, plus 1.5 points on every side")
        func dragRight(_ points: CGFloat) throws {
            let drawn = c.overlay.shownRect(for: try #require(c.copy(box.id)))
            let at = Self.grabbable(.rightCenter, in: drawn, overlay: c.overlay)
            drag(c, from: at, through: Self.path(from: at, travel: CGVector(dx: points, dy: 0)),
                 grab: .resize(.rightCenter))
        }
        try dragRight(5)
        let resized = try #require(c.stored(box.id))
        let r = Self.sixtyFourths(resized.normalizedRect)
        #expect(r == [e[0] + 640, e[1], e[2] + 640 + 320, e[3]], "its right edge 5 points out, from its own rectangle")
        #expect(!resized.editedByHand, "written not edited")
        #expect(Self.paintNow(c, box) == Self.withMargin(at: resized.normalizedRect),
                "painted as resized, plus 1.5 points on every side")
        let start = try await Self.start(of: resized)
        #expect(Self.sixtyFourths(start.share) == Self.withMargin(at: resized.normalizedRect),
                "its start, once the page is read, is its fill")
        c.overlay.startReader = { id in id == box.id ? start : nil }
        try dragRight(3)
        let edited = try #require(c.stored(box.id))
        #expect(edited.editedByHand, "a box by hand from the first edit that takes its start")
        #expect(Self.paintNow(c, box) == Self.asDrawn(edited.normalizedRect), "planned as drawn")
        withExtendedLifetime(c) {}
    }

    @Test("A group of two picture boxes moved with no start: each moves from its own rectangle and stays a picture box")
    func aPictureGroupMovedWithNoStart() throws {
        let a = Self.picture(Self.share(Self.pictureBox))
        let other = Rect64(minX: 25600, minY: 12800, maxX: 25600 + 3840, maxY: 12800 + 768)
        let b = Self.picture(Self.share(other))
        let c = try mount([a, b], selected: [a.id, b.id], starts: [:])
        let down = Self.body(c.overlay.pdfNormalizedToOverlay(a.normalizedRect))
        let touch = StubTouch(location: down, view: c.overlay)
        c.overlay.touchesBegan([touch], with: nil)
        #expect(c.overlay.isGroupMoving, "a group move began")
        for p in Self.path(from: down, travel: CGVector(dx: 10, dy: 0)) {
            touch.move(to: p)
            c.overlay.touchesMoved([touch], with: nil)
        }
        #expect(c.copy(a.id)?.editedByHand == false && c.copy(b.id)?.editedByHand == false,
                "past the slop neither copy is edited")
        c.overlay.touchesEnded([touch], with: nil)
        #expect(c.undo.canUndo, "the move is written")
        for (r, e) in [(a, Self.pictureBox.edges), (b, other.edges)] {
            let stored = try #require(c.stored(r.id))
            let at = Self.sixtyFourths(stored.normalizedRect)
            #expect(at == [e[0] + 640, e[1], e[2] + 640, e[3]], "moved 10 points from its own rectangle")
            #expect(!stored.editedByHand, "written not edited")
            #expect(Self.paintNow(c, r) == Self.withMargin(at: stored.normalizedRect),
                    "painted as moved, plus 1.5 points on every side")
        }
        withExtendedLifetime(c) {}
    }
}
