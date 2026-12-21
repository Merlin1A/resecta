import Testing
import Foundation
import CoreGraphics
import PDFKit
@testable import ResectaApp
@testable import RedactionEngine

// The rule: on a scan whose hidden text sits 30 points along the line from its
// print, a run's checks look for the word a hand-drawn box covers, and no check
// asks for a review over a word printed outside every box. The page is
// `InkStripRunEntryTests`' own; the run is the app's.
//
// Today a run breaks it in both cases: the words are taken by where their
// hidden copies lie (`HandBoxWordsByPlaceTests` holds the lists). So the rule
// is held as a known issue. When a case keeps the rule, this test fails, and
// that case leaves the wrapper. A run that does not end is outside it.

@Suite("The checks look for the word under the box, on a scan with drifted text", .serialized, .tags(.coordination))
@MainActor
struct BoxedWordOnDriftedScanTests {

    nonisolated struct Box: Sendable, CustomTestStringConvertible {
        let line: Int, phrase: String, last: String?, boxed: [String]
        var testDescription: String { boxed.joined(separator: " ") }
    }

    nonisolated static let boxes = [
        Box(line: 5, phrase: "Marisol", last: "Vance-Oduya", boxed: ["Marisol", "Vance", "Oduya"]),
        Box(line: 11, phrase: "Lee", last: nil, boxed: ["Lee"]),
    ]

    @Test("The run looks for the boxed words alone, and no row quotes another word", .timeLimit(.minutes(2)), arguments: boxes)
    func checksLookForTheBoxedWord(_ box: Box) async throws {
        let coord = try InkStripRunEntryTests.coordinator()
        coord.redactionState.addRegion(
            InkStripRunEntryTests.hand(InkStripRunEntryTests.inkRect(line: box.line, phrase: box.phrase, through: box.last)),
            page: 0, undoManager: nil)
        coord.runFullPipeline(documentOverride: nil)
        let run = try #require(coord.documentState.activePipelineTask, "the run started")
        await run.value
        guard case .verified(let report) = coord.documentState.phase else {
            Issue.record("the run did not end verified: \(coord.documentState.phaseKind)")
            return
        }
        let looked = try #require(coord.redactionState.lastRunInputs).sensitiveTerms.terms.map(\.text)
        let rows = report.layers.map { "\($0.name): \($0.status) quotes \($0.reviewTermTexts ?? [])" }.joined(separator: "; ")
        let others = looked.filter { text in !box.boxed.contains { text.contains($0) } }
        let quoted = report.layers.flatMap { $0.reviewTermTexts ?? [] }
        withKnownIssue("a hand-drawn box's words are taken by where their hidden copies lie, not by the print it covers") {
            for word in box.boxed { #expect(looked.contains(word), "looked for \(looked)") }
            #expect(others.isEmpty, "looked for words outside the box: \(others)")
            #expect(quoted.isEmpty, "a review asked over \(quoted), rows: \(rows)")
        }
    }
}
