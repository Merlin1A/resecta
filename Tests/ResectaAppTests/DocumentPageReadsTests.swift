import Foundation
import PDFKit
import Testing
import UIKit
@testable import ResectaApp
@testable import RedactionEngine

/// The open document's page reads: read once per document, by page index,
/// emptied when another document opens, and handed to the run's record.
@Suite("Document page reads")
@MainActor
struct DocumentPageReadsTests {

    /// Pages that each carry their own typed line.
    static func document(_ lines: [String]) -> PDFDocument { PDFDocument(data: data(lines))! }

    static func data(_ lines: [String]) -> Data {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        let data = renderer.pdfData { ctx in
            for line in lines {
                ctx.beginPage()
                (line as NSString).draw(at: CGPoint(x: 72, y: 72),
                                        withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            }
        }
        return data
    }

    /// One page's read, from a document of its own made from `data`.
    static func read(_ data: Data, page: Int) async -> RunRecord.PageRead? {
        await RunRecord.PageRead.reads(of: SendablePDFDocument(PDFDocument(data: data)!), pages: [page],
                                       hasHiddenOCG: false)[page]
    }

    @Test("A fill reads only the listed pages, each as the engine reads that page, and keeps what it read")
    func fillReadsTheListedPages() async throws {
        let coord = makeCoordinator()
        let lines = ["Ann Lee", "Roe Park", "Sam Hill"]
        coord.documentState.sourceDocument = Self.document(lines)
        await coord.documentState.fillPageReads(for: [0, 2])
        #expect(Set(coord.documentState.pageReads.keys) == [0, 2])
        let first = try #require(await Self.read(Self.data(lines), page: 2))
        #expect(coord.documentState.pageReads[2] == first)
        #expect(coord.documentState.pageReads[0] != coord.documentState.pageReads[2], "each page its own read")
        await coord.documentState.fillPageReads(for: [1])
        #expect(Set(coord.documentState.pageReads.keys) == [0, 1, 2])
    }

    @Test("Another document empties the reads, and a fill then reads the new document's pages")
    func newDocumentEmptiesTheReads() async throws {
        let coord = makeCoordinator()
        coord.documentState.sourceDocument = Self.document(["Ann Lee"])
        await coord.documentState.fillPageReads(for: [0])
        let old = try #require(coord.documentState.pageReads[0])
        coord.documentState.sourceDocument = Self.document(["Roe Park"])
        #expect(coord.documentState.pageReads.isEmpty)
        await coord.documentState.fillPageReads(for: [0])
        let read = try #require(coord.documentState.pageReads[0])
        #expect(read != old)
        #expect(read == (await Self.read(Self.data(["Roe Park"]), page: 0)))
    }

    @Test("With no document, a fill keeps nothing")
    func noDocumentNoReads() async {
        let coord = makeCoordinator()
        await coord.documentState.fillPageReads(for: [0])
        #expect(coord.documentState.pageReads.isEmpty)
    }

    /// Pages of a paragraph with a name in its second line, so a Search box
    /// on the name has a column to read.
    static func paragraph(pages: Int) -> PDFDocument {
        let lines = [
            "The statement below was prepared for the holder named in the second line of this notice and for",
            "the office that keeps it: Quentin Ashby opened the account on the date shown and signed every",
            "page of the agreement in the presence of the branch officer, who kept a copy for the records",
        ]
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        let data = renderer.pdfData { ctx in
            for _ in 0..<pages {
                ctx.beginPage()
                for (k, line) in lines.enumerated() {
                    (line as NSString).draw(at: CGPoint(x: 72, y: 72 + CGFloat(k) * 14),
                                            withAttributes: [.font: UIFont(name: "Times New Roman", size: 11)!])
                }
            }
        }
        return PDFDocument(data: data)!
    }

    /// Each page's Search box on the name, as the run's record carries it.
    static func boxes(on document: PDFDocument) async -> [Int: [RedactionRegion]] {
        var out: [Int: [RedactionRegion]] = [:]
        for await result in DocumentSearcher().search(SendablePDFDocument(document), mode: .text("Quentin Ashby", options: SearchOptions()),
                                                      progress: { _, _ in }) {
            out[result.pageIndex, default: []].append(RedactionRegion(placing: result))
        }
        return out
    }

    /// One page of the record made straight from its regions, sides, switch
    /// and read: its plan is made once, here, and the page keeps its sides as
    /// the run's record does (no geometry noted at store).
    static func page(_ regions: [RedactionRegion], page: Int, geometry: RunInputs.PageGeometry, switchOn: Bool,
                     read: RunRecord.PageRead?) -> RunRecord.Page {
        RunRecord.Page(pageIndex: page, regions: regions.map { RunRecord.DrawnRegion(region: $0) },
                       geometry: geometry, geometryAtStore: nil, switchOn: switchOn, read: read)
    }

    @Test("The record hands each page the read held for that page, by the page's own index")
    func recordHandsEachPageItsRead() async throws {
        let document = Self.paragraph(pages: 2)
        let geometry = RunInputs.pageGeometry(of: document)
        let regions = await Self.boxes(on: document)
        #expect(regions[0]?.count == 1 && regions[1]?.count == 1)
        let reads = await RunRecord.PageRead.reads(of: SendablePDFDocument(document), pages: [0, 1], hasHiddenOCG: false)
        let (defaults, suiteName) = makeScratchDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = SettingsState(defaults: defaults)
        settings.boxesAcrossColumn = true
        let snapshot = PipelineCoordinator.RunSettings.snapshot(from: settings)
        for held in [0, 1] {
            let record = RunInputs.confirmedRecord(pageCount: 2, geometry: geometry, shownDPIs: [:], regions: regions,
                                                   reads: [held: try #require(reads[held])], settings: snapshot)
            for page in [0, 1] {
                let read = page == held ? reads[page] : nil
                let expected = Self.page(regions[page] ?? [], page: page, geometry: try #require(geometry[page]),
                                         switchOn: true, read: read)
                #expect(record.pages[page] == expected, "read held for \(held), page \(page)")
            }
            let withRead = Self.page(regions[held] ?? [], page: held, geometry: try #require(geometry[held]),
                                     switchOn: true, read: reads[held])
            let without = Self.page(regions[held] ?? [], page: held, geometry: try #require(geometry[held]),
                                    switchOn: true, read: nil)
            #expect(withRead != without, "the read changes the page's plan, so handing it is seen")
        }
    }

    @Test("Source pin: the run fills the reads only while the plan reads words, before it makes the record, and hands the record the reads it holds")
    func runFillsTheReadsBeforeTheRecord() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        func file(_ path: String) throws -> String {
            try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        }
        let runner = try file("Sources/ResectaApp/State/PipelineRunner.swift")
        let start = try #require(runner.range(of: "static func captureRunEntry("))
        let body = runner[start.upperBound...]
        let fill = try #require(body.range(of: "fillPageReads("))
        let guardLine = try #require(body.range(of: "if RunRecord.planReadsWords {"))
        let record = try #require(body.range(of: "let confirmed = RunInputs.confirmedRecord("))
        #expect(guardLine.lowerBound < fill.lowerBound && fill.lowerBound < record.lowerBound)
        #expect(body[record.upperBound...].hasPrefix("\n            pageCount:"))
        #expect(runner.contains("reads: coordinator.documentState.pageReads, settings: runSettings)"))
    }

    @Test("Source pin: the editor keeps each page's plan with the user's switch and the page's read, as the run's entry makes it")
    func keptPlanTakesTheReadAndTheSwitch() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let coordinator = try String(contentsOf: root.appendingPathComponent("Sources/ResectaApp/Overlay/PDFViewCoordinator.swift"),
                                     encoding: .utf8)
        let start = try #require(coordinator.range(of: "func noteDrawn("))
        let body = coordinator[start.upperBound...]
        #expect(body.contains("let read = documentState.pageReads[pageIndex]"))
        #expect(body.contains("if RunRecord.planReadsWords, read == nil, !regions.isEmpty {"))
        #expect(body.contains("switchOn: settings.boxesAcrossColumn,"))
        #expect(body.contains("fillColor: settings.fillColor,"))
        #expect(body.contains("PlanShown.plan(pageIndex: pageIndex, regions: regions, page: page, read: read,"))
        // The one maker the editor and the run's comparison both call hands
        // the plan the switch, the fill and the read.
        let shown = try String(contentsOf: root.appendingPathComponent(
            "Sources/ResectaApp/State/PipelineCoordinator+PlanShown.swift"), encoding: .utf8)
        let maker = try #require(shown.range(of: "static func plan("))
        #expect(shown[maker.upperBound...].contains(
            "switchOn: settings.switchOn, exportDPI: quality, fillColor: settings.fillColor, read: read)"))
    }

    @Test("The plan reads the page's words, so the run reads each page that holds a box at entry: one text read per such page per run")
    func planReadsWordsSoTheRunReads() {
        #expect(RunRecord.planReadsWords)
    }
}
