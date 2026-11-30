import Testing
import Foundation
import CoreGraphics
@testable import RedactionEngine

// The edit floor: every box an edit makes is at least 0.0015 of the page's
// side on each side of its part on the page, half again admission's floor.
// A found box under it is grown, centred on its part on the page and slid
// onto the page, never smaller and never off it. And the run's record names
// each page where a region drawn is not painted by its plan: one refused by
// admission, or one the plan holds no box for.

@Suite("Edit floor")
struct EditFloorTests {
    static let e = RedactionRegion.editFloor

    @Test("The edit floor is half again admission's floor")
    func floorIsAboveAdmission() {
        #expect(RegionAdmission.editFloor == 0.0015)
        #expect(RegionAdmission.editFloor == RegionAdmission.floor * 1.5)
        #expect(Double(RedactionRegion.editFloor) == RegionAdmission.editFloor)
    }

    struct Growth: CustomTestStringConvertible, Sendable {
        let name: String
        let rect: CGRect
        var testDescription: String { name }
    }

    static let growths: [Growth] = [
        Growth(name: "under the floor in height, mid-page", rect: CGRect(x: 0.4, y: 0.48, width: 0.002, height: 0.0007)),
        Growth(name: "under the floor in width, mid-page", rect: CGRect(x: 0.5, y: 0.2, width: 0.0004, height: 0.01)),
        Growth(name: "under it on both sides", rect: CGRect(x: 0.3, y: 0.3, width: 0.0002, height: 0.0003)),
        Growth(name: "against the bottom edge", rect: CGRect(x: 0.2, y: 0, width: 0.01, height: 0.0005)),
        Growth(name: "against the top edge", rect: CGRect(x: 0.2, y: 0.9995, width: 0.01, height: 0.0005)),
        Growth(name: "against the left edge", rect: CGRect(x: 0, y: 0.2, width: 0.0003, height: 0.01)),
        Growth(name: "against the right edge", rect: CGRect(x: 0.9998, y: 0.2, width: 0.0002, height: 0.01)),
        Growth(name: "in the bottom-left corner", rect: CGRect(x: 0, y: 0, width: 0.0001, height: 0.0001)),
        Growth(name: "in the top-right corner", rect: CGRect(x: 0.9999, y: 0.9999, width: 0.0001, height: 0.0001)),
        Growth(name: "part of it past the bottom edge", rect: CGRect(x: 0.2, y: -0.0004, width: 0.01, height: 0.0008)),
        Growth(name: "a line of no height", rect: CGRect(x: 0.2, y: 0.5, width: 0.01, height: 0)),
    ]

    @Test("A found box under the floor grows to it on the page and still holds its part on the page", arguments: growths)
    func growsToTheFloor(_ g: Growth) {
        let grown = RedactionRegion.grownToEditFloor(g.rect)
        let onPage = g.rect.clampedToNormalized()
        #expect(RedactionRegion.meetsEditFloor(normalizedRect: grown), "\(grown)")
        #expect(RedactionRegion.isAdmitted(normalizedRect: grown), "\(grown)")
        #expect(grown.minX >= 0 && grown.minY >= 0 && grown.maxX <= 1 && grown.maxY <= 1, "on the page: \(grown)")
        #expect(grown.minX <= onPage.minX && grown.minY <= onPage.minY, "holds \(onPage): \(grown)")
        #expect(grown.maxX >= onPage.maxX && grown.maxY >= onPage.maxY, "holds \(onPage): \(grown)")
        // A grown side is exactly the floor long; a side at the floor keeps its edges.
        if onPage.width < Self.e { #expect(abs(grown.width - Self.e) < 1e-15) } else {
            #expect(grown.minX == g.rect.minX && grown.maxX == g.rect.maxX) }
        if onPage.height < Self.e { #expect(abs(grown.height - Self.e) < 1e-15) } else {
            #expect(grown.minY == g.rect.minY && grown.maxY == g.rect.maxY) }
    }

    @Test("A box at or over the floor is returned as it is")
    func atTheFloorUnchanged() {
        for rect in [CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.04),
                     CGRect(x: 0.4, y: 0.4, width: 0.0015, height: 0.0015)] {
            #expect(RedactionRegion.grownToEditFloor(rect) == rect)
            #expect(RedactionRegion.meetsEditFloor(normalizedRect: rect))
        }
    }

    @Test("Meeting the floor is read on the part on the page, and a box that meets it is admitted")
    func meetsIsReadOnThePage() {
        #expect(!RedactionRegion.meetsEditFloor(normalizedRect: CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.0014)))
        // Wide enough in all, but only 0.001 of it is on the page.
        #expect(!RedactionRegion.meetsEditFloor(normalizedRect: CGRect(x: 0.1, y: -0.004, width: 0.3, height: 0.005)))
        #expect(!RedactionRegion.meetsEditFloor(normalizedRect: CGRect(x: 0.1, y: 0.1, width: CGFloat.nan, height: 0.1)))
        // Between the floors: admitted by the run, under the floor an edit holds.
        let between = CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.0012)
        #expect(RedactionRegion.isAdmitted(normalizedRect: between))
        #expect(!RedactionRegion.meetsEditFloor(normalizedRect: between))
    }

    // MARK: - The record's pages with a box not painted

    static func drawn(_ rect: CGRect) -> RunRecord.DrawnRegion {
        .init(id: UUID(), normalizedRect: rect, kind: .drawnByHand)
    }
    static let normal = CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.05)
    static let thin = CGRect(x: 0.5, y: 0.5, width: 0.002, height: 0.0007)

    static func confirmed(_ pages: [RunRecord.Page]) -> RunRecord.Confirmed {
        RunRecord.Confirmed(fillColor: .black, exportDPI: 300, pages: pages)
    }

    @Test("Every region drawn is in the plan: no page is named")
    func everyRegionPlanned() {
        let page = RunRecord.Page(pageIndex: 0, regions: [Self.drawn(Self.normal), Self.drawn(Self.normal)],
                                  cropBox: CGSize(width: 612, height: 792), rotation: 0, switchOn: false)
        #expect(page.plan?.boxes.count == 2)
        #expect(Self.confirmed([page]).pagesWithBoxesNotPainted.isEmpty)
    }

    @Test("A region admission refuses names its page, beside a planned one and alone")
    func refusedNamesItsPage() {
        let none = RunRecord.Page(pageIndex: 0, regions: [Self.drawn(Self.normal)],
                                  cropBox: CGSize(width: 5000, height: 5000), rotation: 0, switchOn: false)
        let beside = RunRecord.Page(pageIndex: 1, regions: [Self.drawn(Self.normal), Self.drawn(Self.thin)],
                                    cropBox: CGSize(width: 5000, height: 5000), rotation: 0, switchOn: false)
        let alone = RunRecord.Page(pageIndex: 2, regions: [Self.drawn(Self.thin)])
        #expect(beside.plan?.boxes.count == 1)
        #expect(beside.refusedRegions.count == 1)
        #expect(Self.confirmed([none, beside, alone]).pagesWithBoxesNotPainted == [1, 2])
    }

    @Test("An admitted region the plan holds no box for names its page")
    func unplannedNamesItsPage() throws {
        let kept = Self.drawn(Self.normal), dropped = Self.drawn(Self.normal)
        let full = RunRecord.Page(pageIndex: 0, regions: [kept], cropBox: CGSize(width: 612, height: 792), rotation: 0, switchOn: false)
        let plan = try #require(full.plan)
        #expect(plan.boxes.count == 1)
        // The same plan, on a page that also drew a second admitted region.
        let short = RunRecord.Page(pageIndex: 0, regions: [kept, dropped], plan: plan)
        #expect(short.refusedRegions.isEmpty)
        #expect(Self.confirmed([short]).pagesWithBoxesNotPainted == [0])
        // A plan holding a box for a region the page did not draw is not the page's either.
        let other = RunRecord.Page(pageIndex: 0, regions: [dropped], plan: plan)
        #expect(Self.confirmed([other]).pagesWithBoxesNotPainted == [0])
    }

    @Test("Two regions held by one box are both in the plan: no page is named")
    func oneBoxForTwoRegions() throws {
        let a = Self.drawn(Self.normal), b = Self.drawn(Self.normal)
        let single = RunRecord.Page(pageIndex: 0, regions: [a], cropBox: CGSize(width: 612, height: 792), rotation: 0, switchOn: false)
        let box = try #require(single.plan?.boxes.first)
        var joined = box
        joined.regionIDs = [a.id, b.id]
        let plan = PaintPlan(widthSixtyFourths: 612 * 64, heightSixtyFourths: 792 * 64, boxes: [joined])
        let page = RunRecord.Page(pageIndex: 0, regions: [a, b], plan: plan)
        #expect(Self.confirmed([page]).pagesWithBoxesNotPainted.isEmpty)
    }
}
