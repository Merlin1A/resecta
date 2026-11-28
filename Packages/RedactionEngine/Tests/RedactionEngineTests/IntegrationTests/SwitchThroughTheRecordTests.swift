import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionCore
@testable import RedactionEngine

// Boxes placed by Search and by Scan on a typed page, carried by the run's
// record as the run makes it: each region keeps the characters its match
// selected, the page's words are read once, and the plan is made under the
// switch's policy. The ink check reads its inputs from that plan.

@Suite("The switch through the run's record")
struct SwitchThroughTheRecordTests {
    typealias M = MatchCharactersTests

    static let lines = M.paragraph + ["", "Account holder: Mara Lindqvist"]

    struct Made {
        let confirmed: RunRecord.Page
        let result: RasterizeResult
    }

    /// The regions Search and Scan place for `terms` and e-mail addresses,
    /// carried through the record with the page's read, under `source`.
    static func run(source: PlanSource, switchOn: Bool, terms: [String]) async throws -> Made {
        let document = try M.document(Self.lines)
        let data = try #require(document.dataRepresentation())
        let reopened = try #require(PDFDocument(data: data))
        defer { withExtendedLifetime(reopened) {} }
        let page = try #require(reopened.page(at: 0))
        var found: [SearchResult] = []
        for term in terms { found += try await M.results(.text(term, options: SearchOptions()), in: reopened) }
        found += try await M.results(.piiScan(categories: [.email], options: SearchOptions()), in: reopened)
        let regions = found.map { RedactionRegion(placing: $0) }
        let read = try await RunRecordPageReadTests.read(data)
        let confirmed = RunRecord.Page(pageIndex: 0, regions: regions.map(RunRecord.DrawnRegion.init(region:)),
                                       cropBox: page.bounds(for: .cropBox).size, rotation: page.rotation,
                                       switchOn: switchOn, read: read, source: source)
        var pageData = PDFPageData(
            page: page, pageIndex: 0, regions: regions, fillColor: .black, targetDPI: 300,
            pipelineMode: .secureRasterization, rotation: page.rotation,
            cropBoxBounds: page.bounds(for: .cropBox), cgPage: page.pageRef,
            hasText: page.string?.isEmpty == false, confirmedPage: confirmed)
        pageData.planSource = source
        return Made(confirmed: confirmed, result: try await PageRasterizer().rasterize(pageData, dpiCap: 300))
    }

    @Test("At the switch a Search box and a Scan box, each carrying its characters, are judged by the ink check, not left undecided",
          arguments: [false, true])
    func searchAndScanBoxesAreJudged(switchOn: Bool) async throws {
        let made = try await Self.run(source: .switchPolicy, switchOn: switchOn, terms: ["Quentin Ashby"])
        let plan = try #require(made.confirmed.plan)
        #expect(plan.boxes.count == 2)
        for (index, box) in plan.boxes.enumerated() {
            #expect(box.inkCheckable, "box \(index)")
            let inputs = try #require(made.confirmed.inkCheckInputs[index])
            #expect(inputs.lineHeight > 0)
            #expect(!inputs.others.isEmpty)
            let verdict = try #require(made.result.inkVerdicts[index])
            #expect(verdict != .indeterminate, "box \(index)")
        }
    }

    @Test("The editor's kept plan, made with the page's read and the switch, is the record's plan", arguments: [false, true])
    func keptPlanIsTheRecordsPlan(switchOn: Bool) async throws {
        let document = try M.document(Self.lines)
        let data = try #require(document.dataRepresentation())
        let reopened = try #require(PDFDocument(data: data))
        defer { withExtendedLifetime(reopened) {} }
        let page = try #require(reopened.page(at: 0))
        let found = try await M.results(.text("Mara Lindqvist", options: SearchOptions()), in: reopened)
        let regions = found.map { RedactionRegion(placing: $0) }
        let read = try await RunRecordPageReadTests.read(data)
        let cropBox = page.bounds(for: .cropBox).size
        let record = RunRecord.Page(pageIndex: 0, regions: regions.map(RunRecord.DrawnRegion.init(region:)),
                                    cropBox: cropBox, rotation: page.rotation, switchOn: switchOn, read: read)
        let kept = DrawnPlan(pageIndex: 0, regions: regions, cropBox: cropBox, rotation: page.rotation,
                             switchOn: switchOn, exportDPI: 300, fillColor: .black, read: read)
        #expect(kept.plan == record.plan)
        let wordless = DrawnPlan(pageIndex: 0, regions: regions, cropBox: cropBox, rotation: page.rotation,
                                 switchOn: switchOn, exportDPI: 300, fillColor: .black)
        #expect(wordless.plan != record.plan, "the read changes the plan, so the case means something")
    }

    @Test("Under \"as placed\" the record carries no ink-check inputs and nothing is judged")
    func asPlacedCarriesNoInputs() async throws {
        let made = try await Self.run(source: .asPlaced, switchOn: true, terms: ["Quentin Ashby"])
        #expect(made.confirmed.inkCheckInputs.isEmpty)
        #expect(made.result.inkVerdicts.isEmpty)
    }

    @Test("With its characters carried, the switch widens an anchored Search box in the paragraph's column through the run; with the switch off it is not widened")
    func switchWidensAnAnchoredBoxInTheColumnThroughTheRecord() async throws {
        let on = try await Self.run(source: .switchPolicy, switchOn: true, terms: ["Quentin Ashby"])
        let off = try await Self.run(source: .switchPolicy, switchOn: false, terms: ["Quentin Ashby"])
        /// The box that holds the Search region (the first region; Scan's follow).
        func searchBox(_ made: Made) throws -> PaintedBox {
            let id = try #require(made.confirmed.regions.first).id
            return try #require(made.confirmed.plan?.boxes.first { $0.regionIDs.contains(id) })
        }
        let onBox = try searchBox(on), offBox = try searchBox(off)
        #expect(onBox.treatment == .widened, "\(onBox.treatment)")
        #expect(offBox.treatment != .widened, "\(offBox.treatment)")
        #expect(onBox.paint.contains(offBox.paint))
    }

    @Test("The run entry's page, made from the page's geometry, carries the ink check's inputs and the default band's fallbacks as the page made from its crop box does",
          arguments: [false, true])
    func runEntryPageCarriesTheInkChecksInputs(switchOn: Bool) async throws {
        let document = try M.document(Self.lines)
        let data = try #require(document.dataRepresentation())
        let reopened = try #require(PDFDocument(data: data))
        defer { withExtendedLifetime(reopened) {} }
        let page = try #require(reopened.page(at: 0))
        var found = try await M.results(.text("Quentin Ashby", options: SearchOptions()), in: reopened)
        found += try await M.results(.text("Mara Lindqvist", options: SearchOptions()), in: reopened)
        let drawn = found.map { RunRecord.DrawnRegion(region: RedactionRegion(placing: $0)) }
        let read = try await RunRecordPageReadTests.read(data)
        let geometry = RunRecord.PageGeometry(cropBox: page.bounds(for: .cropBox), rotation: page.rotation)
        let atEntry = RunRecord.Page(pageIndex: 0, regions: drawn, geometry: geometry, geometryAtStore: geometry,
                                     switchOn: switchOn, read: read)
        let fromCropBox = RunRecord.Page(pageIndex: 0, regions: drawn, cropBox: geometry.cropBox.size,
                                         rotation: geometry.rotation, switchOn: switchOn, read: read)
        #expect(!fromCropBox.inkCheckInputs.isEmpty, "the page has inputs to carry, so the case means something")
        #expect(atEntry.plan == fromCropBox.plan)
        #expect(atEntry.inkCheckInputs == fromCropBox.inkCheckInputs)
        // The record's plan reads the page's drawing, so with the switch off
        // a default band is taken and its line margin kept as its fallback:
        // the page from its geometry carries the same fallbacks.
        if !switchOn {
            #expect(!fromCropBox.defaultFallbacks.isEmpty, "the page has fallbacks to carry, so the case means something")
        }
        #expect(atEntry.defaultFallbacks == fromCropBox.defaultFallbacks)
    }

    @Test("With the switch off, the editor's kept plan draws each box painted with its default band with the line margin kept as its fallback")
    func keptPlanDrawsTheLineMargin() async throws {
        let document = try M.document(Self.lines)
        let data = try #require(document.dataRepresentation())
        let reopened = try #require(PDFDocument(data: data))
        defer { withExtendedLifetime(reopened) {} }
        let page = try #require(reopened.page(at: 0))
        var found = try await M.results(.text("Quentin Ashby", options: SearchOptions()), in: reopened)
        found += try await M.results(.text("Mara Lindqvist", options: SearchOptions()), in: reopened)
        let regions = found.map { RedactionRegion(placing: $0) }
        let read = try await RunRecordPageReadTests.read(data)
        let cropBox = page.bounds(for: .cropBox).size
        let made = try #require(RunRecord.Page.makePlanAndInputs(
            regions: regions.map(RunRecord.DrawnRegion.init(region:)), cropBox: cropBox, rotation: page.rotation,
            switchOn: false, read: read, source: RunRecord.planSource))
        let taken = made.fallbacks.keys.filter { made.plan.boxes[$0].defaultWidth == .taken }
        try #require(!taken.isEmpty, "the page has a band taken, so the case means something")
        let kept = DrawnPlan(pageIndex: 0, regions: regions, cropBox: cropBox, rotation: page.rotation,
                             switchOn: false, exportDPI: 300, fillColor: .black, read: read)
        #expect(kept.plan == made.plan, "the kept plan is the run's plan; only what is drawn of it differs")
        let w = Double(made.plan.widthSixtyFourths), h = Double(made.plan.heightSixtyFourths)
        func share(_ r: PageRect64) -> CGRect {
            CGRect(x: Double(r.minX) / w, y: Double(r.minY) / h,
                   width: Double(r.maxX - r.minX) / w, height: Double(r.maxY - r.minY) / h)
        }
        try #require(kept.boxes.count == made.plan.boxes.count)
        for (index, box) in made.plan.boxes.enumerated() {
            let drawn = taken.contains(index) ? try #require(made.fallbacks[index]) : box
            #expect(kept.boxes[index].paint == share(drawn.paint), "box \(index)")
            #expect(kept.boxes[index].outline == share(box.tight), "box \(index)")
            #expect(kept.boxes[index].regionIDs == box.regionIDs, "box \(index)")
        }
        #expect(taken.contains { kept.boxes[$0].paint != share(made.plan.boxes[$0].paint) },
                "a taken band reaches past its line margin, so what is drawn moved")
        // What is drawn is filled as it is shown: each box's pixels are the
        // run's fill of the box shown, so a taken band is filled to its line
        // margin, not to the band.
        let shownFills = DrawnPlan.boxFills(plan: DrawnPlan.shown(made.plan, fallbacks: made.fallbacks),
                                            regions: regions, cropBox: cropBox, rotation: page.rotation, dpi: 300)
        let bandFills = DrawnPlan.boxFills(plan: made.plan, regions: regions, cropBox: cropBox,
                                           rotation: page.rotation, dpi: 300)
        try #require(shownFills.count == made.plan.boxes.count)
        for index in made.plan.boxes.indices {
            #expect(kept.boxes[index].fill == shownFills[index], "box \(index)")
        }
        #expect(taken.contains { shownFills[$0] != bandFills[$0] },
                "a taken band's fill reaches past its line margin's, so the case means something")
    }
}
