import Testing
import Foundation
import CoreGraphics
import PDFKit
@testable import RedactionEngine

// The occurrence rule reads whether a wrapping match was applied from the
// boxes the check judges, and measures each line piece against every box
// on the page: a box placed for an addition of Scan's uncorrected reading
// is left out of the judging, but it is painted, so a piece the apply
// skipped under it is covered. A piece no box holds is still a shortfall.

@Suite("Coverage check: a wrapping match's pieces are measured against every painted box", .tags(.search))
struct OccurrencePaintedBoxesTests {

    private static let term = "Phone"
    private static let upper = CGRect(x: 0.10, y: 0.70, width: 0.20, height: 0.02)
    private static let lower = CGRect(x: 0.10, y: 0.60, width: 0.20, height: 0.02)

    private static func piece(_ rect: CGRect, occurrence: UUID) -> RegionCoverage.PlacedPiece {
        RegionCoverage.PlacedPiece(page: 0, match: RegionCoverage.PageMatch(requestIndex: 0, rect: rect, term: term, occurrence: occurrence))
    }

    private static func box(_ rect: CGRect) -> RedactionRegion {
        RedactionRegion(id: UUID(), normalizedRect: rect, source: .searchMatch(term: term))
    }

    @Test("A piece held only by a box left out of the judging is covered: no shortfall; a piece no box holds is still one")
    func occurrencePieceUnderALeftOutBox() {
        let id = UUID()
        let pieces = [Self.piece(Self.upper, occurrence: id), Self.piece(Self.lower, occurrence: id)]
        let ownBox = Self.box(Self.upper), leftOut = Self.box(Self.lower.insetBy(dx: -0.01, dy: -0.002))
        let held = RegionCoverage.occurrenceShortfalls(pieces: pieces, regions: [0: [ownBox]], painted: [0: [ownBox, leftOut]])
        #expect(held.shortfalls.isEmpty && held.settled == [id], "\(held.shortfalls)")
        let bare = RegionCoverage.occurrenceShortfalls(pieces: pieces, regions: [0: [ownBox]], painted: [0: [ownBox]])
        #expect(bare.shortfalls.count == 1, "the lower piece is bare: \(bare.shortfalls)")
    }

    @Test("Through the re-run: a wrapped name whose upper piece has its own box and whose lower piece only an addition's box holds is covered, with that box left out of the judging")
    func wrappedNameHeldByALeftOutBox() async throws {
        let doc = try #require(PDFDocument(data: OccurrenceCoverageTests.wrappedNamePage))
        let pieces = try await OccurrenceCoverageTests.pieces(doc, mode: .text(OccurrenceCoverageTests.name, options: SearchOptions()))
        let own = RedactionRegion(id: UUID(), normalizedRect: pieces[0].normalizedRect, source: .searchMatch(term: pieces[0].term))
        let addition = RedactionRegion(id: UUID(), normalizedRect: pieces[1].normalizedRect.insetBy(dx: -0.005, dy: -0.002),
                                       source: .searchMatch(term: pieces[1].term))
        let base = TestFixtures.textRequest(OccurrenceCoverageTests.name, applied: 2)
        let request = SearchRecheckRequest(record: base.record, appliedCount: base.appliedCount, appliedPages: base.appliedPages,
                                           placedForAdditions: [addition.id])
        let outcome = try await RegionCoverage.check(source: SendablePDFDocument(doc), requests: [request], regions: [0: [own, addition]])
        #expect(outcome.shortfalls.isEmpty, "the lower piece is under a painted box: \(outcome.shortfalls)")
    }
}
