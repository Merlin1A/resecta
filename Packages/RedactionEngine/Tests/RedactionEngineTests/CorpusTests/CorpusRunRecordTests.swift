import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionCore
@testable import RedactionEngine

// The corpus runner's record. Its cells hand the run's own record to the
// checks, so Box Fill reads each export against it, and write the record as
// text beside the report, so two runs compare box by box.

@Suite("The corpus runner's record", .serialized)
struct CorpusRunRecordTests {
    typealias Runner = VerificationCorpusRunnerTests

    private struct Cell {
        let record: RunRecord
        let outcome: Runner.RedactionOutcome
        let url: URL
        let regions: [Int: [RedactionRegion]]
    }

    /// One page with two boxes, through the runner's own page builder and page
    /// loop, and the record joined from it as the runner joins it.
    private static func cell() async throws -> Cell {
        let doc = try #require(PDFDocument(data: RegionCoverageUnselectedTests.twoPhoneLines()))
        let boxes = [CGRect(x: 0.10, y: 0.85, width: 0.30, height: 0.03), CGRect(x: 0.50, y: 0.40, width: 0.20, height: 0.05)]
        let regions = [0: try boxes.enumerated().map { i, rect in
            try #require(Runner.region(from: .init(gtId: "g\(i)", value: "v", category: "name", page: 0, rect: rect), polygon: false))
        }]
        let pages = Runner.buildPages(doc: doc, effectiveMode: .secureRasterization, regionsByPage: regions,
                                      textLayerStatus: [0: .rich], hasHiddenOCG: false)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("corpus-record-\(UUID().uuidString).pdf")
        let outcome = try await Runner.runRedaction(pages: pages, outputURL: url)
        return Cell(record: Runner.record(pages: pages, outcome: outcome), outcome: outcome, url: url, regions: regions)
    }

    private static func boxFill(_ cell: Cell, record: RunRecord?) async throws -> LayerResult {
        let report = try await Runner.runVerificationSweep(
            outputURL: cell.url, sourcePageCount: 1, regions: cell.regions, sensitiveTerms: [],
            effectiveMode: .secureRasterization, filterDigests: cell.outcome.filterDigests,
            perPageModes: cell.outcome.perPageModes, perPageFallbackReasons: cell.outcome.perPageFallbackReasons,
            record: record)
        return try #require(report.layers.first { $0.layer == .boxFill }, "the report has a Box Fill row")
    }

    @Test("With the run's record Box Fill reads the export and passes; with none it is skipped")
    func recordReachesBoxFill() async throws {
        let cell = try await Self.cell()
        defer { try? FileManager.default.removeItem(at: cell.url) }
        #expect(try await Self.boxFill(cell, record: cell.record).status == .pass)
        #expect(try await Self.boxFill(cell, record: nil).status == .skipped)
    }

    /// The same record without the digests of the page pictures the run wrote.
    /// Box Fill cannot tell the exported picture is the run's, so a record
    /// that is only there is not enough. No box is changed here: wrong boxes
    /// are in Box Fill's own tests.
    @Test("A record without the digests of its page pictures does not pass Box Fill, and is not skipped")
    func recordWithoutPictureDigests() async throws {
        let cell = try await Self.cell()
        defer { try? FileManager.default.removeItem(at: cell.url) }
        var produced = cell.record.produced
        produced.pageImageDigests = [:]
        let row = try await Self.boxFill(cell, record: RunRecord(confirmed: cell.record.confirmed, produced: produced))
        #expect(row.status != .pass && row.status != .skipped, "\(row.status)")
    }

    @Test("The record's text names each page and box, with its rectangles and its painted pixels, and a run with none says so")
    func recordText() async throws {
        let cell = try await Self.cell()
        defer { try? FileManager.default.removeItem(at: cell.url) }
        let lines = Runner.recordText(cell.record).split(separator: "\n").map(String.init)
        #expect(lines.count == 4, "\(lines)")
        #expect(lines.first == "page 0 regions=2 plan=2 boxes refused=0")
        for (index, line) in lines.dropFirst().prefix(2).enumerated() {
            let form = try Regex(#"^  box \#(index) regions=1 inner=\d+,\d+,\d+,\d+ paint=\d+,\d+,\d+,\d+ painted=\d+,\d+,\d+x\d+$"#)
            #expect(line.wholeMatch(of: form) != nil, "\(line)")
        }
        #expect(lines.last?.hasPrefix("produced pageImageDigests=1 paintedRectangles=2 outsidePlan=0 ") == true, "\(lines)")
        #expect(Runner.recordText(nil) == "no record (verify-only)\n")
    }
}
