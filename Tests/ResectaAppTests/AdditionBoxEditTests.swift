import Testing
import Foundation
import CoreGraphics
import PDFKit
import UIKit
@testable import RedactionEngine
@testable import ResectaApp

// A box placed for a result Scan's uncorrected reading added is left out of
// the run's coverage check only while it is the box placed. The apply skips a
// counted match such a box already holds whole, so the box can be that
// match's only cover: once it is moved or resized it is checked as any other
// box, and an undo of the edit leaves it out again. A box placed so from an
// accepted nudge is recorded and left out as an applied one is. The audit is
// in memory only, so no saved document carries these facts.

@Suite("A box placed for an addition is left out only while it is the box placed", .tags(.search))
@MainActor
struct AdditionBoxEditTests {

    /// One page, Helvetica 12, two phone lines one under the other.
    private static func twoPhoneLines() throws -> PDFDocument {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        let data = renderer.pdfData { ctx in
            ctx.beginPage()
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont(name: "Helvetica", size: 12)!,
                                                        .foregroundColor: UIColor.black]
            ("Home (217) 555-0100" as NSString).draw(at: CGPoint(x: 72, y: 80), withAttributes: attrs)
            ("Cell (217) 555-0199" as NSString).draw(at: CGPoint(x: 72, y: 98), withAttributes: attrs)
        }
        return try #require(PDFDocument(data: data))
    }

    private static let options = SearchOptions(includeOCR: false)
    private static let record = AppliedSearchRecord(
        query: AppliedSearchQuery(kind: .piiScan(categories: [.phone]), options: options), foundCount: 2)

    /// The two phones as the Scan's text-layer read gives them, upper first.
    private static func phones(_ doc: PDFDocument) async throws -> (SearchResult, SearchResult) {
        var found: [SearchResult] = []
        for await r in DocumentSearcher().search(SendablePDFDocument(doc), mode: .piiScan(categories: [.phone], options: options),
                                                 progress: { _, _ in }) { found.append(r) }
        let upper = try #require(found.first { $0.matchedText.contains("0100") }, "\(found.map(\.matchedText))")
        let lower = try #require(found.first { $0.matchedText.contains("0199") }, "\(found.map(\.matchedText))")
        try #require(upper.normalizedRect.minY > lower.normalizedRect.maxY, "the upper line sits above the lower")
        return (upper, lower)
    }

    private static func addition(over rect: CGRect) -> SearchResult {
        var result = SearchResult(pageIndex: 0, normalizedRect: rect, matchedText: "(217) 555-0100",
                                  contextSnippet: "Home (217) 555-0100", source: .ocr(confidence: 0.9),
                                  term: "Phone", isSelected: true, piiCategory: .phone, piiConfidence: 0.9)
        result.isUncorrectedReadingAddition = true
        return result
    }

    /// The apply of an addition whose box holds the upper phone whole, ahead
    /// of both phones in page order: the upper phone is skipped against it,
    /// the lower one gets its own box. Returns the state and the addition's box.
    private static func appliedScene(_ doc: PDFDocument, undoManager: UndoManager?) async throws -> (RedactionState, RedactionRegion) {
        let (upper, lower) = try await phones(doc)
        let added = addition(over: upper.normalizedRect.insetBy(dx: -0.01, dy: -0.002))
        let prepared = prepareApply(selected: [added, upper, lower], existingRectsByPage: [:], existingStripRectsByPage: [:],
                                    appliedAt: Date(), searchRecord: record)
        try #require(prepared.coveredResultIDs == [upper.id], "the upper phone is skipped against the addition's box")
        let state = RedactionState()
        let created = try #require(prepared.createdRegions[0])
        // One undo group for the apply, as the editor's own apply makes.
        let apply = {
            for region in created {
                state.addRegion(region, page: 0, undoManager: undoManager)
                state.appliedMatchAudit[region.id] = prepared.createdAudit[region.id]
            }
        }
        if let undoManager { withUndoGroup(undoManager, apply) } else { apply() }
        let box = try #require(state.regions[0]?.first { state.appliedMatchAudit[$0.id]?.resultID == added.id })
        return (state, box)
    }

    private static func check(_ doc: PDFDocument, _ state: RedactionState) async throws -> (SearchRecheckRequest, RegionCoverage.Outcome) {
        let requests = PipelineCoordinator.appliedSearches(fromRegions: state.regions, audit: state.appliedMatchAudit)
        try #require(requests.count == 1, "\(requests)")
        let outcome = try await RegionCoverage.check(source: SendablePDFDocument(doc), requests: requests, regions: state.regions)
        return (requests[0], outcome)
    }

    @Test("A moved addition box that leaves the counted match it held partly bare is checked, and the check reads the match short")
    func movedAdditionBoxIsChecked() async throws {
        let doc = try Self.twoPhoneLines()
        let (state, box) = try await Self.appliedScene(doc, undoManager: nil)
        let (before, _) = try await Self.check(doc, state)
        #expect(before.placedForAdditions == [box.id], "as placed, the box is left out")
        let moved = box.normalizedRect.offsetBy(dx: box.normalizedRect.width / 2, dy: 0)
        try #require(state.moveRegion(box.id, page: 0, newRect: moved, undoManager: nil))
        let (after, outcome) = try await Self.check(doc, state)
        #expect(after.placedForAdditions.isEmpty, "a moved box is no longer the box placed")
        #expect(!outcome.shortfalls.isEmpty, "the upper phone is left partly bare: \(outcome.shortfalls)")
    }

    @Test("A resized addition box, made larger, is still checked")
    func resizedLargerAdditionBoxIsChecked() async throws {
        let doc = try Self.twoPhoneLines()
        let (state, box) = try await Self.appliedScene(doc, undoManager: nil)
        try #require(state.resizeRegion(box.id, page: 0, newRect: box.normalizedRect.insetBy(dx: -0.02, dy: -0.002), undoManager: nil))
        let (request, outcome) = try await Self.check(doc, state)
        #expect(request.placedForAdditions.isEmpty, "a resized box is checked as any other")
        #expect(outcome.shortfalls.isEmpty, "the larger box holds the upper phone whole: \(outcome.shortfalls)")
    }

    @Test("Undo of the edit puts the box back as placed, and it is left out again")
    func undoOfTheEditLeavesTheBoxOutAgain() async throws {
        let doc = try Self.twoPhoneLines()
        let undo = makeUndoManager()
        let (state, box) = try await Self.appliedScene(doc, undoManager: undo)
        var moved = false
        withUndoGroup(undo) {
            moved = state.moveRegion(box.id, page: 0, newRect: box.normalizedRect.offsetBy(dx: 0.05, dy: 0), undoManager: undo)
        }
        try #require(moved)
        #expect(PipelineCoordinator.appliedSearches(fromRegions: state.regions, audit: state.appliedMatchAudit)
            .first?.placedForAdditions.isEmpty == true)
        undo.undo()
        #expect(state.regions[0]?.first { $0.id == box.id }?.normalizedRect == box.normalizedRect)
        #expect(PipelineCoordinator.appliedSearches(fromRegions: state.regions, audit: state.appliedMatchAudit)
            .first?.placedForAdditions == [box.id])
    }

    @Test("A box an accepted nudge placed for an addition is recorded so, and does not excuse a neighbour's counted match")
    func nudgeAdditionBoxExcusesNoNeighbour() async throws {
        let doc = try Self.twoPhoneLines()
        let (upper, lower) = try await Self.phones(doc)
        let f = upper.normalizedRect, s = lower.normalizedRect
        // Over the upper line and down onto the lower line's top sample row
        // only: kept in the check, it would excuse the lower phone.
        let reach = s.maxY - s.height * 0.12
        let lineRect = CGRect(x: min(f.minX, s.minX) - 0.01, y: reach,
                              width: max(f.maxX, s.maxX) - min(f.minX, s.minX) + 0.02, height: f.maxY + 0.002 - reach)
        let drifted = SearchResult(pageIndex: 0, normalizedRect: s.offsetBy(dx: 0, dy: -s.height * 4),
                                   matchedText: lower.matchedText, contextSnippet: lower.contextSnippet, source: lower.source,
                                   term: lower.term, isSelected: true, piiCategory: .phone, piiConfidence: lower.piiConfidence)
        let prepared = prepareApply(selected: [drifted], existingRectsByPage: [:], existingStripRectsByPage: [:],
                                    appliedAt: Date(), searchRecord: Self.record)
        let state = RedactionState()
        for region in try #require(prepared.createdRegions[0]) {
            state.addRegion(region, page: 0, undoManager: nil)
            state.appliedMatchAudit[region.id] = prepared.createdAudit[region.id]
        }
        let placed = try #require(state.acceptManualDrawNudge(Self.addition(over: lineRect), undoManager: nil))
        #expect(state.appliedMatchAudit[placed.id]?.uncorrectedReadingAddition == true)
        let (request, outcome) = try await Self.check(doc, state)
        #expect(request.placedForAdditions == [placed.id], "the nudge's box cites no search and is named on the request")
        #expect(outcome.shortfalls.count == 1, "the drifted box pairs with the lower phone no box touches: \(outcome.shortfalls)")
    }

    @Test("Known wrong FAIL: an addition box nudged by a hair, over no phone the re-run reads, is checked as drifted and pairs with the phone the user left unticked")
    func nudgedAdditionBoxBesideAnUntickedPhone() async throws {
        let doc = try Self.twoPhoneLines()
        let (upper, lower) = try await Self.phones(doc)
        // The addition sits below both lines, where the re-run reads no
        // phone; the upper phone is ticked and boxed, the lower one unticked.
        let below = CGRect(x: lower.normalizedRect.minX, y: lower.normalizedRect.minY - lower.normalizedRect.height * 3,
                           width: lower.normalizedRect.width, height: lower.normalizedRect.height)
        let added = Self.addition(over: below)
        let prepared = prepareApply(selected: [upper, added], existingRectsByPage: [:], existingStripRectsByPage: [:],
                                    appliedAt: Date(), searchRecord: Self.record)
        let state = RedactionState()
        for region in try #require(prepared.createdRegions[0]) {
            state.addRegion(region, page: 0, undoManager: nil)
            state.appliedMatchAudit[region.id] = prepared.createdAudit[region.id]
        }
        let box = try #require(state.regions[0]?.first { state.appliedMatchAudit[$0.id]?.resultID == added.id })
        var unticked = lower
        unticked.isSelected = false
        func outcome() async throws -> RegionCoverage.Outcome {
            let requests = PipelineCoordinator.appliedSearches(fromRegions: state.regions, audit: state.appliedMatchAudit,
                                                               deselected: [unticked])
            return try await RegionCoverage.check(source: SendablePDFDocument(doc), requests: requests, regions: state.regions)
        }
        let placed = try await outcome()
        #expect(placed.shortfalls.isEmpty, "as placed, the box is left out and the page passes: \(placed.shortfalls)")
        try #require(state.moveRegion(box.id, page: 0, newRect: box.normalizedRect.offsetBy(dx: 0.001, dy: 0), undoManager: nil))
        let nudged = try await outcome()
        withKnownIssue("an edited addition box is checked as drifted and pairs with an unticked match of its term; the pairing is to be mended in a follow-on") {
            #expect(nudged.shortfalls.isEmpty, "nudged by a hair, the box still covers nothing the user ticked: \(nudged.shortfalls)")
        }
    }
}
