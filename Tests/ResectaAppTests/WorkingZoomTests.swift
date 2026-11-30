import CoreGraphics
import CryptoKit
import Foundation
import RedactionEngine
import Testing
import UIKit
@testable import ResectaApp

private final class WorkingZoomCasesBundle: NSObject {}

// The working zoom: the scale at which the canvas frames a box for a finger
// to resize it (`PDFDocumentView.workingTargetScale`), beside the readable
// one. The case table is Cases/working-zoom.json; every row carries its own
// fit, viewport and numbers, and each row's numbers are the app's own.

@Suite("Working zoom")
struct WorkingZoomTests {

    struct Table: Decodable {
        var rule: String
        var cases: [Row]
    }

    struct Row: Decodable {
        var id: String
        var inputs: Inputs
        var expected: Expected?
    }

    struct Inputs: Decodable {
        var box: Size
        var viewport: Viewport
        var fit: Double
        var P: Numbers
    }

    struct Size: Decodable {
        var w: Double
        var h: Double
    }

    struct Viewport: Decodable {
        var w: Double
        var visibleH: Double
    }

    struct Numbers: Decodable {
        var walkTargetHeight: Double
        var walkMargin: Double
        var walkCeilingOverFit: Double
    }

    struct Expected: Decodable {
        var zoom: Double
    }

    /// The table's bytes; a changed table changes this digest and this list together.
    static let tableSHA256 = "f42873c87c388fdb1bb4ae6ec768a1579f2dbdaf87f90191b652cebc9df44037"

    nonisolated static let caseIDs = [
        "one-line-name",
        "full-width-line",
        "short-word",
        "small-print",
        "tall-box",
        "visible-height-decides",
        "ceiling-at-3.5",
        "no-area",
    ]

    static func tableData() throws -> Data {
        let url = try #require(Bundle(for: WorkingZoomCasesBundle.self).url(
            forResource: "working-zoom",
            withExtension: "json"
        ))
        return try Data(contentsOf: url)
    }

    static func table() throws -> Table {
        try JSONDecoder().decode(Table.self, from: tableData())
    }

    @Test func theTableIsTheOneOfRecord() throws {
        let data = try Self.tableData()
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #expect(digest == Self.tableSHA256)
        let table = try Self.table()
        #expect(table.rule == "working-zoom")
        #expect(table.cases.map(\.id) == Self.caseIDs)
    }

    @Test(arguments: WorkingZoomTests.caseIDs)
    func tableCase(_ id: String) throws {
        let row = try #require(try Self.table().cases.first { $0.id == id })
        let input = row.inputs
        // The table's numbers are the app's: a row is read with the
        // app's own height target and margin, and its own ceiling.
        #expect(input.P.walkTargetHeight == Double(WorkingZoom.boxHeightTarget))
        #expect(input.P.walkMargin == Double(WorkingZoom.margin))
        let fit = CGFloat(input.fit)
        let scale = PDFDocumentView.workingTargetScale(
            rectInPage: CGRect(x: 0, y: 0, width: input.box.w, height: input.box.h),
            viewportSize: CGSize(width: input.viewport.w, height: input.viewport.visibleH),
            fitScale: fit,
            maxScale: CGFloat(input.P.walkCeilingOverFit) * fit
        )
        guard let expected = row.expected else {
            #expect(scale == nil, "\(id): the scale is left alone")
            return
        }
        let got = try #require(scale, "\(id): a scale")
        #expect(abs(Double(got) - expected.zoom) <= expected.zoom * 1e-9, "\(id): \(got) against \(expected.zoom)")
    }

    @Test("Every row but the one with today's walk cap is read at the app's ceiling")
    func theTableReadsTheCeiling() throws {
        let ceilings = try Self.table().cases.map(\.inputs.P.walkCeilingOverFit)
        #expect(ceilings.filter { $0 != Double(CanvasZoom.ceilingMultiple) } == [Double(ReadabilityZoom.navZoomCap)])
    }

    // MARK: - The page floor at the ceiling on an iPad

    /// An iPad-sized fit: on a 13-inch iPad a Letter page fits at about 1.6,
    /// so the ceiling is about 8 × 1.6 = 12.8. There the screen floor across
    /// (8 pt × 1 / 12.8 = 0.625 pt) falls under the page floor across a
    /// Letter page (0.0015 × 792 ≈ 1.19 pt), and the page floor binds.
    private static let iPadFit: CGFloat = 1.6
    private static let letter = CGSize(width: 612, height: 792)

    private struct Canvas {
        let overlay: RedactionOverlayView
        // The overlay holds its coordinator weakly: the canvas keeps it.
        let coordinator: PDFViewCoordinator
        let state: RedactionState
        let toasts: ToastQueueManager
        let window: UIWindow
    }

    @MainActor
    private func mount(zoom: CGFloat) -> Canvas {
        let state = RedactionState()
        let coordinator = PDFViewCoordinator()
        coordinator.redactionState = state
        let toasts = ToastQueueManager()
        coordinator.toastManager = toasts
        let window = UIWindow(frame: CGRect(origin: .zero, size: Self.letter))
        let overlay = RedactionOverlayView(frame: window.bounds)
        overlay.pageIndex = 0
        // The page's geometry, as PDFKit gives it: a Letter page, not turned.
        overlay.geometry = RunRecord.PageGeometry(cropBox: CGRect(origin: .zero, size: Self.letter), rotation: 0)
        overlay.snapZoomScaleOverride = zoom
        overlay.coordinator = coordinator
        overlay.configure(with: [], selectedIDs: [])
        window.addSubview(overlay)
        window.isHidden = false
        return Canvas(overlay: overlay, coordinator: coordinator, state: state, toasts: toasts, window: window)
    }

    /// A band drawn left to right, `across` tall, `along` long.
    @MainActor
    private func drawBand(_ canvas: Canvas, along: CGFloat, across: CGFloat) {
        let overlay = canvas.overlay
        overlay.isDrawingMode = true
        overlay.activeShapeTool = .rectangle
        let start = CGPoint(x: 300, y: 400)
        let touch = StubTouch(location: start, view: overlay)
        overlay.touchesBegan([touch], with: nil)
        for step in 1...4 {
            let t = CGFloat(step) / 4
            touch.move(to: CGPoint(x: start.x + along * t, y: start.y + across * t))
            overlay.touchesMoved([touch], with: nil)
        }
        overlay.touchesEnded([touch], with: nil)
    }

    @Test("At the ceiling on an iPad-sized fit, the page floor refuses a thin draw")
    @MainActor
    func thePageFloorBindsAtTheCeiling() {
        let zoom = CanvasZoom.ceilingMultiple * Self.iPadFit
        let screenFloorAcross = RedactionOverlayView.RegionSizeFloor.across / zoom
        let pageFloorAcross = RedactionRegion.editFloor * Self.letter.height
        let floors = "screen floor \(RedactionOverlayView.RegionSizeFloor.across) pt at zoom \(zoom) = \(screenFloorAcross) pt; page floor \(RedactionRegion.editFloor) × \(Self.letter.height) = \(pageFloorAcross) pt"
        #expect(screenFloorAcross < pageFloorAcross, "the screen floor must fall under the page floor here: \(floors)")

        // Halfway between the two floors: over the screen floor, under the page's.
        let refused = mount(zoom: zoom)
        drawBand(refused, along: 10, across: (screenFloorAcross + pageFloorAcross) / 2)
        #expect((refused.state.regions[0] ?? []).isEmpty, "no box stored: \(floors)")
        #expect(refused.toasts.activeToasts.map(\.message) == [RedactionOverlayView.pageFloorRejectionAnnouncement],
                "the page floor's notice: \(floors)")

        // The control: 0.05 pt wider than the page floor across is stored, once.
        let stored = mount(zoom: zoom)
        drawBand(stored, along: 10, across: pageFloorAcross + 0.05)
        #expect((stored.state.regions[0] ?? []).count == 1, "one box stored: \(floors)")
        #expect(stored.toasts.activeToasts.isEmpty, "no notice: \(floors)")
    }
}
