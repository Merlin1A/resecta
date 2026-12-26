import CoreGraphics
import Foundation
import PDFKit
import Testing
import UIKit
@testable import RedactionEngine
@testable import ResectaApp

// Search with Digit separators on, carried to the exported file: a number
// typed without its separators, on a page whose words before it end in a sign
// that joins the next word's first letter. The box must cover the whole
// printed number, or the result rows must not all read as passed.

@Suite("Digit separators: the number is covered in the export, or the results say it is not", .serialized, .tags(.search))
@MainActor
struct DigitSeparatorsExportTests {

    static let printed = "98765-43210"

    @Test("A number after Hindi words, typed without its hyphen, searched, applied and exported", .timeLimit(.minutes(5)))
    func numberAfterHindiWords() async throws {
        let line = "\u{0936}\u{094D}\u{0930}\u{0940}\u{092E}\u{093E}\u{0928}\u{094D} \u{0930}\u{092E}\u{0947}\u{0936} \(Self.printed)"
        let coord = try ExportControls.printed([line])
        let document = try #require(coord.documentState.sourceDocument)
        let text = document.page(at: 0)?.string ?? ""
        try #require(text.contains(Self.printed), "the page's text holds the number: \(text)")
        var exact: [SearchResult] = []
        for await result in DocumentSearcher().search(
            SendablePDFDocument(document), mode: .text(Self.printed, options: SearchOptions()), progress: { _, _ in }) { exact.append(result) }
        let number = try #require(exact.first?.normalizedRect, "the number as printed is matched")

        let session = SearchState()
        session.searchModeType = .text
        session.queryText = "9876543210"
        session.options = SearchOptions(stripDigitSeparators: true)
        try await ExportControls.run(session, on: coord)
        try await ExportControls.apply(session, on: coord) { _ in true }
        let box = try #require(coord.redactionState.regions[0]?.first?.normalizedRect, "the match has its box")
        let isCovered = box.minX <= number.minX + 0.001 && box.maxX >= number.maxX - 0.001
        let report = try await ExportControls.rowsAfterRedacting(coord)
        let recheck = try report.row(.searchRecheck)
        #expect(isCovered, "number \(number), box \(box), row \(session.results.map(\.matchedText)); \(recheck)")
        #expect(isCovered || recheck.shownWord != "Passed", "the Search Re-check: \(recheck)")
    }
}
