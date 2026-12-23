import Testing
import Foundation
import CoreGraphics
import PDFKit
@testable import ResectaApp
@testable import RedactionEngine

// The words the app's own run takes from a hand-drawn box, for its checks to
// look for, on a scan whose hidden text sits 30 points along the line from its
// print (the page of `InkStripRunEntryTests`). A run takes the words whose
// hidden copies lie under the box, by place. It makes no ink plan, which would
// take the words whose print the box covers. The words are read from the
// inputs the finished run keeps, so the run's own call is what is tested, and
// they are written out whole: a change to them changes what the checks look for.
//
// These are the lists a run takes today, not the lists it should take. The
// second is a known fault on a scan whose hidden text has drifted: with the box
// on "Lee" the checks look for "Signed" and never for "Lee". The first shows
// the same fault in part: "Contact" is looked for and no box covers it.
// `BoxedWordOnDriftedScanTests` states the rule, the boxed words and no other,
// and holds it as a known issue until that is mended; the mend changes the
// lists below.

@Suite("Words a run takes from a hand-drawn box, by place", .serialized, .tags(.coordination))
@MainActor
struct HandBoxWordsByPlaceTests {

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    /// The app's run of the page with one hand-drawn box, to its verified
    /// report; the term set the run kept beside its output.
    static func termsKept(box: CGRect) async throws -> SensitiveTermSet {
        let coord = try InkStripRunEntryTests.coordinator()
        coord.redactionState.addRegion(InkStripRunEntryTests.hand(box), page: 0, undoManager: nil)
        coord.runFullPipeline(documentOverride: nil)
        let run = try #require(coord.documentState.activePipelineTask, "the run started")
        await run.value
        guard case .verified = coord.documentState.phase else {
            throw Failure("the run did not end verified: \(coord.documentState.phaseKind)")
        }
        return try #require(coord.redactionState.lastRunInputs, "the run keeps its inputs").sensitiveTerms
    }

    static func expect(_ set: SensitiveTermSet, takes terms: [SensitiveTerm]) {
        #expect(set.terms == terms, "the run's words: \(set.terms.map(\.text))")
        #expect(set.inkPlans.isEmpty, "the run makes no ink plan")
        #expect(set.manualRegionsWithoutText == 0, "the box is on a page whose text the run reads")
    }

    // By place: the hidden text sits 30 points from its print, so the words
    // under the box are the neighbours'.

    @Test("A box over a name takes the name and the word printed before it", .timeLimit(.minutes(2)))
    func boxOnANameTakesWordsByPlace() async throws {
        let kept = try await Self.termsKept(
            box: InkStripRunEntryTests.inkRect(line: 5, phrase: "Marisol", through: "Vance-Oduya"))
        Self.expect(kept, takes: [
            SensitiveTerm(text: "Contact", requiresTokenBoundary: true),
            SensitiveTerm(text: "Contact Marisol Vance-Oduya", requiresTokenBoundary: false),
            SensitiveTerm(text: "Marisol", requiresTokenBoundary: true),
            SensitiveTerm(text: "Oduya", requiresTokenBoundary: true),
            SensitiveTerm(text: "Vance", requiresTokenBoundary: true),
        ])
    }

    @Test("A box over a short word takes the words printed before it, not the word", .timeLimit(.minutes(2)))
    func boxOnAShortWordTakesWordsByPlace() async throws {
        let kept = try await Self.termsKept(box: InkStripRunEntryTests.inkRect(line: 11, phrase: "Lee"))
        Self.expect(kept, takes: [
            SensitiveTerm(text: "Signed", requiresTokenBoundary: true),
            SensitiveTerm(text: "Signed by", requiresTokenBoundary: false),
        ])
    }
}
