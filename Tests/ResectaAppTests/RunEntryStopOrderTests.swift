import Foundation
import Testing

/// The stops a run meets from the Redact tap to its first page keep the one
/// order of the table at `PipelineRunner.runFull`. The funnel's own order is
/// pinned by `RedactStopRefusalTests`, and the place of a plan not shown in it
/// by `PlanShownRefusalTests`; these pin the rest, in the source.
@Suite("The run's entry stops keep their one order")
struct RunEntryStopOrderTests {
    static func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// Where each marker first occurs after `start`, in the order given.
    static func offsets(_ markers: [String], in text: String, after start: String) throws -> [String.Index] {
        let from = try #require(text.range(of: start), "\(start) is in the source").upperBound
        return try markers.map { marker in
            try #require(text.range(of: marker, range: from..<text.endIndex), "\(marker) follows \(start)").lowerBound
        }
    }

    @Test("In the run: the capture, no boxes left, redacting, boxes not in the plan, boxes not where drawn, then the pages")
    func theRunsOrder() throws {
        let text = try Self.source("Sources/ResectaApp/State/PipelineRunner.swift")
        let markers = ["Self.captureRunEntry(", "return .noEffectiveRegions", "sink(.phase(.redacting(",
                       ".boxesNotPainted(", ".boxPlaceUnconfirmed(", "coordinator.processDocument("]
        let found = try Self.offsets(markers, in: text, after: "private func runFull(")
        #expect(found == found.sorted(), "runFull meets them as \(markers.indices.sorted { found[$0] < found[$1] }.map { markers[$0] })")
    }

    @Test("In the capture: a finger held on the canvas, then a plan not shown, then a box that cannot show its length")
    func theCapturesOrder() throws {
        let text = try Self.source("Sources/ResectaApp/State/PipelineRunner.swift")
        let markers = ["canvasHoldsATouch { throw CancellationError() }", "throw PlanNotShownAtEntry()",
                       ".boxCannotShowLength("]
        let found = try Self.offsets(markers, in: text, after: "static func captureRunEntry(")
        #expect(found == found.sorted(), "the capture meets them as \(markers.indices.sorted { found[$0] < found[$1] }.map { markers[$0] })")
    }

    @Test("A page whose sides are not as recorded is refused in its own rasterizing")
    func thePagesStop() throws {
        let text = try Self.source("Packages/RedactionEngine/Sources/RedactionEngine/Pipeline/PageRasterizer.swift")
        #expect(text.contains(".pageSidesNotAsRecorded("))
    }
}
