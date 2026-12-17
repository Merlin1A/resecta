import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// A run through the coordinator, the file it makes and the Box Fill check on
// that file, each good case beside the fault it must show. A fill that is
// not what the boxes ask for stops the run and leaves no file. A file whose
// box is wrong, a file that is not the run's own, and a run whose record is
// gone each give their own stated outcome, and Share asks before it sends any
// of them.

@Suite("Export controls: a run's boxes, its file and its record", .serialized, .tags(.coordination, .critical))
@MainActor
struct ExportControlsBoxFillTests {

    private typealias Controls = ExportControls

    nonisolated struct Setting: CustomTestStringConvertible, Sendable {
        let fill: FillColor
        let dpi: Int
        var testDescription: String { "\(fill) at \(dpi)" }
    }

    nonisolated static let settings = [Setting(fill: .black, dpi: 300), Setting(fill: .white, dpi: 300),
                                       Setting(fill: .black, dpi: 150)]

    /// The middle of the second page's box, from the page's bottom-left.
    private static let insideTheSecondBox = CGPoint(x: Controls.secondBox.midX, y: Controls.secondBox.midY)
    /// Blank paper near the second page's foot, in no box.
    private static let outsideEveryBox = CGPoint(x: 0.5, y: 0.1)

    // MARK: - The good run

    @Test("A run hands its own record to the checks, and all eight run with Box Fill passed",
          .timeLimit(.minutes(5)), arguments: settings)
    func goodRun(_ setting: Setting) async throws {
        let coord = try Controls.loaded(fill: setting.fill, dpi: setting.dpi)
        var handed: [RunRecord?] = []
        coord.verificationRecordSeam = { handed.append($0) }
        try await Controls.redact(coord)

        let report = try Controls.report(coord)
        let record = try #require(coord.redactionState.lastRunInputs?.record, "the run keeps its record")
        #expect(handed == [record], "the checks are handed the record the run keeps, once")
        #expect(record.confirmed.fillColor == setting.fill)
        #expect(record.confirmed.exportDPI == setting.dpi)
        #expect(record.confirmed.pages.map(\.regions.count) == [1, 1])
        #expect(record.produced.pageImageDigests.keys.sorted() == [0, 1], "a digest for each page's picture")
        #expect(Set(record.produced.paintedRectangles.keys)
                == [RunRecord.BoxPosition(pageIndex: 0, box: 0), RunRecord.BoxPosition(pageIndex: 1, box: 0)],
                "a painted rectangle for each box")

        #expect(report.rows.map(\.check) == Controls.checks, "the eight checks, in order")
        #expect(!report.rows.contains { $0.status == "skipped" || $0.couldNotVerify }, "\(report.rows)")
        #expect(!report.overallStatus.isFail && !report.overallStatus.isAttention, "\(report.rows)")
        let boxFill = try report.row(.boxFill)
        #expect(boxFill.status == "pass", "\(boxFill)")
        #expect(coord.redactionState.outputURL != nil)
    }

    // MARK: - A wrong fill

    @Test("One wrong pixel inside a box, on each try: the run stops, names the page and leaves no file",
          .timeLimit(.minutes(5)), arguments: settings)
    func wrongFillStopsTheExport(_ setting: Setting) async throws {
        let coord = try Controls.loaded(fill: setting.fill, dpi: setting.dpi)
        var handed = 0
        coord.verificationRecordSeam = { _ in handed += 1 }
        let fault = PixelFault(page: Controls.secondPage, at: Self.insideTheSecondBox)
        try await Controls.redact(coord, with: fault)

        #expect(fault.drawn == 2, "the page is drawn once more and no more: \(fault.drawn)")
        guard case .failed(let error, let returnPhase) = coord.documentState.phase else {
            Issue.record("the run went on: \(coord.documentState.phaseKind)")
            return
        }
        guard case .redactionError(.fillVerificationFailed(let page)) = error else {
            Issue.record("the run stopped for another reason: \(error)")
            return
        }
        #expect(page == 1, "the page named is the one with the wrong fill")
        if case .editing = returnPhase {} else { Issue.record("the way back is not the editor: \(returnPhase)") }
        #expect(coord.redactionState.outputURL == nil, "no file is offered")
        #expect(coord.redactionState.lastRunInputs == nil, "no run is kept")
        #expect(Controls.filesLeft(coord) == [], "no file is left")
        #expect(handed == 0, "no check was started")
    }

    /// The control of the case above: the same fault on blank paper is no
    /// wrong fill, so what stops the run there is the box, not the fault.
    @Test("The same wrong pixel outside every box does not stop the run", .timeLimit(.minutes(5)))
    func wrongPixelOutsideTheBoxes() async throws {
        let coord = try Controls.loaded()
        let fault = PixelFault(page: Controls.secondPage, at: Self.outsideEveryBox)
        try await Controls.redact(coord, with: fault)

        #expect(fault.drawn == 1, "the page is drawn once: \(fault.drawn)")
        let boxFill = try Controls.report(coord).row(.boxFill)
        #expect(boxFill.status == "pass", "\(boxFill)")
    }

    @Test("A wrong pixel on the first try only: the second try's file is the one kept, and it passes",
          .timeLimit(.minutes(5)))
    func wrongFillOnceIsDrawnAgain() async throws {
        let coord = try Controls.loaded()
        let fault = PixelFault(page: Controls.secondPage, at: Self.insideTheSecondBox, attempts: 1)
        try await Controls.redact(coord, with: fault)

        #expect(fault.drawn == 2, "the page is drawn a second time: \(fault.drawn)")
        let boxFill = try Controls.report(coord).row(.boxFill)
        #expect(boxFill.status == "pass", "\(boxFill)")
        #expect(coord.redactionState.outputURL != nil)
    }

    // MARK: - A wrong file

    /// The file is of a run whose second box was half as wide. The record
    /// asks for the whole box and holds that file's own digests, as if the
    /// writer had recorded a picture whose box was wrong.
    @Test("A file whose box is short of the record's: Box Fill names the page, and Share asks first",
          .timeLimit(.minutes(5)))
    func shortBoxInTheFileIsFound() async throws {
        let asked = try Controls.loaded()
        try await Controls.redact(asked)
        let whole = try #require(asked.redactionState.lastRunInputs?.record)

        let coord = try Controls.loaded(secondBox: Controls.secondBoxHalved)
        try await Controls.redact(coord)
        let halved = try #require(coord.redactionState.lastRunInputs?.record)
        #expect(try Controls.report(coord).row(.boxFill).status == "pass", "the file is right by its own record")

        var produced = whole.produced
        produced.pageImageDigests = halved.produced.pageImageDigests
        try Controls.replaceRecord(coord, with: RunRecord(confirmed: whole.confirmed, produced: produced))
        try await Controls.verifyAgain(coord)

        let report = try Controls.report(coord)
        let boxFill = try report.row(.boxFill)
        #expect(boxFill.status == #"attention("A box on page 2 is not exactly the fill")"#, "\(boxFill)")
        #expect(boxFill.pages == [1])
        #expect(!boxFill.couldNotVerify)
        #expect(report.overallStatus.isAttention)
        #expect(Controls.shareAsks(report) == "failOrAttention")
    }

    @Test("A file that is not the one the record describes: Box Fill could not verify it, and Share asks first",
          .timeLimit(.minutes(5)))
    func anotherFileCouldNotBeVerified() async throws {
        let other = try Controls.loaded()
        try await Controls.redact(other)
        let othersRecord = try #require(other.redactionState.lastRunInputs?.record)

        let coord = try Controls.loaded(fill: .white)
        try await Controls.redact(coord)
        try Controls.replaceRecord(coord, with: othersRecord)
        try await Controls.verifyAgain(coord)

        let report = try Controls.report(coord)
        let boxFill = try report.row(.boxFill)
        #expect(boxFill.status == #"warn("2 pages could not be read for this check: 1, 2")"#, "\(boxFill)")
        #expect(boxFill.pages == [0, 1])
        #expect(boxFill.couldNotVerify)
        #expect(Controls.shareAsks(report) == "incompleteWarn")
    }

    // MARK: - The record

    @Test("The record gone from a finished run: Box Fill is skipped, no other row moves, and Share asks first",
          .timeLimit(.minutes(5)))
    func missingRecordIsSkipped() async throws {
        let coord = try Controls.loaded()
        try await Controls.redact(coord)
        let before = try Controls.report(coord)
        #expect(Controls.shareAsks(before) != "incompleteWarn", "with its record the run asks nothing about its checks")

        try Controls.replaceRecord(coord, with: nil)
        try await Controls.verifyAgain(coord)

        let report = try Controls.report(coord)
        #expect(try report.row(.boxFill).status == "skipped")
        #expect(report.rows.dropLast() == before.rows.dropLast(), "the other seven rows are as they were")
        #expect(report.overallStatus.isWarn)
        #expect(Controls.shareAsks(report) == "incompleteWarn")
    }

    @Test("The checks asked for again give every row as the run gave it", .timeLimit(.minutes(5)))
    func askedAgainGivesTheSameRows() async throws {
        let coord = try Controls.loaded()
        try await Controls.redact(coord)
        let first = try Controls.report(coord).rows
        var handed: [RunRecord?] = []
        coord.verificationRecordSeam = { handed.append($0) }
        try await Controls.verifyAgain(coord)

        #expect(try Controls.report(coord).rows == first)
        #expect(handed == [coord.redactionState.lastRunInputs?.record])
        #expect(handed.first??.produced.pageImageDigests.count == 2, "the record handed is the run's own, filled")
    }

    @Test("Verify Before Export off: no check runs, the record is kept, and asking later passes Box Fill",
          .timeLimit(.minutes(5)))
    func verifiedLater() async throws {
        let coord = try Controls.loaded(verifies: false)
        try await Controls.redact(coord)
        let unverified = try Controls.report(coord)
        #expect(unverified.overallStatus == .skipped)
        #expect(Controls.shareAsks(unverified) == "skipped")
        #expect(coord.redactionState.lastRunInputs?.record != nil, "the record is kept all the same")

        try await Controls.verifyAgain(coord)
        let report = try Controls.report(coord)
        #expect(report.rows.map(\.check) == Controls.checks)
        #expect(try report.row(.boxFill).status == "pass")
    }
}
