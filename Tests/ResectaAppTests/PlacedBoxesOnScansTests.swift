import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionCore
@testable import RedactionEngine
@testable import ResectaApp

// Boxes that Search and Scan place on a scanned page stored on its side, cut
// from a larger sheet, or both, with Cover Other Words off and on. Each case
// follows the boxes from the list to the file: the box shown, the pixels
// painted, the words beside it, and the result rows. The setting leaves a box
// on a scan as it is, so every one of them is the same with it off and on; the
// typed page beside them shows that the setting reaches the run. On a picture
// with no hidden text a box from Scan covers its whole line (KI-17), and the
// case holds it to that line.

@Suite("Boxes placed by Search and Scan on turned and offset scans", .serialized, .tags(.coordination, .critical))
@MainActor
struct PlacedBoxesOnScansTests {

    private typealias Controls = ExportControls

    private static let name = "Marisol", address = "rowan.hale@example.com"

    /// How far past its box the paint may run at 300 dots per inch. Each side
    /// is painted to the further of two edges, both under 2 points there: the
    /// 1.5 points a box on a scan is painted larger, to a whole pixel and one
    /// more, or the end of the 8-pixel block the box ends in. A block is wider
    /// on the page at 200 and at 150. The words beside a box are read without
    /// this much at both ends.
    private static let paintReach = Int((2 * Double(GrayPage.wide) / 612).rounded(.up))

    /// What one run showed, painted and reported.
    private struct Outcome {
        /// Each box's fill as the editor shows it, in the page's pixels.
        let shown: [PixelArea]
        let treatments: [SwitchTreatment]
        let file: GrayPage
        let rows: [ResultRow]
    }

    /// Search for the name, and on a scan Scan for the address; apply both,
    /// keep the plan the editor draws, and redact.
    private static func outcome(_ scan: ScannedPage, coverOtherWords: Bool, scans: Bool = true) async throws -> Outcome {
        let coord = try scan.loaded(coverOtherWords: coverOtherWords)
        try await Controls.searchAndApply(name, on: coord) { $0.matchedText.contains(name) }
        if scans { try await Controls.scanAndApply([.email], on: coord) { $0.piiCategory == .email } }
        let regions = coord.redactionState.regions[0] ?? []
        try #require(regions.count == (scans ? 2 : 1), "one box for each: \(regions.map(\.normalizedRect))")

        // The plan the canvas makes and keeps when it draws the page. The run
        // compares its own with it and starts only where the two are equal.
        await coord.documentState.fillPageReads(for: [0])
        let page = try #require(coord.documentState.sourceDocument?.page(at: 0))
        let plan = PlanShown.plan(pageIndex: 0, regions: regions, page: page, read: coord.documentState.pageReads[0],
                                  settings: coord.planSettings(under: .snapshot(from: coord.settingsState)))
        coord.redactionState.drawnPlans[0] = plan.stamped(
            pageVersion: coord.redactionState.pageVersion(0), fromStoredRegions: true)

        let report = try await Controls.rowsAfterRedacting(coord)
        let record = try #require(coord.redactionState.lastRunInputs?.record, "the run keeps its record")
        let url = try #require(coord.redactionState.outputURL, "the run made a file")
        return Outcome(
            shown: plan.boxes.flatMap(\.fill).map {
                PixelArea(minX: Int($0.minX), maxX: Int($0.maxX), minRow: GrayPage.high - Int($0.maxY), maxRow: GrayPage.high - Int($0.minY))
            }.sorted { $0.minRow < $1.minRow },
            treatments: record.confirmed.pages.flatMap { $0.plan?.boxes.map(\.treatment) ?? [] },
            file: try GrayPage(output: url), rows: report.rows)
    }

    nonisolated static let scans = [ScannedPage.Print.picture, .pictureWithHiddenText].flatMap { print in
        [ScannedPage(print: print, turn: 90), ScannedPage(print: print, offset: true),
         ScannedPage(print: print, turn: 90, offset: true)]
    }

    @Test("On a scan the word is painted over, the box shown is the box painted, the words beside it stay but for a Scan of a bare picture, and Cover Other Words changes nothing",
          .timeLimit(.minutes(5)), arguments: scans)
    func boxesOnAScan(_ scan: ScannedPage) async throws {
        // As at each document the app opens: the scan turned and offset has the
        // key of the one turned alone, and is read for itself.
        DocumentSearcher.startNewInkFitSession()
        let printed = try scan.picture()
        let off = try await Self.outcome(scan, coverOtherWords: false)
        let on = try await Self.outcome(scan, coverOtherWords: true)

        for (setting, run) in [("off", off), ("on", on)] {
            for (word, beside) in [(Self.name, ["by", "Vance"]), (Self.address, ["to", "before"])] {
                let area = try scan.pixels(of: word)
                #expect(run.shown.contains { $0.minX <= area.minX && $0.maxX >= area.maxX && $0.minRow <= area.minRow && $0.maxRow >= area.maxRow },
                        "\(setting): a box is shown over \(word) at \(area): \(run.shown)")
                #expect(run.file.black(in: area) == 1, "\(setting): \(word) is painted over, \(run.file.black(in: area)) of it")
                let wholeLine = scan.print == .picture && word == Self.address
                for neighbour in beside {
                    let its = try scan.pixels(of: neighbour)
                    if wholeLine {
                        #expect(run.file.black(in: its) == 1, "\(setting): KI-17, Scan's box covers the line, \(neighbour) with it")
                    } else {
                        let past = PixelArea(minX: its.minX + Self.paintReach, maxX: its.maxX - Self.paintReach, minRow: its.minRow, maxRow: its.maxRow)
                        let changed = run.file.changed(from: printed, in: past)
                        #expect(changed == 0, "\(setting): \(neighbour), beside \(word), is as printed past the paint's reach but for \(changed) of it")
                    }
                }
            }
            for box in run.shown {
                #expect(run.file.black(in: box.grown(by: -1)) == 1, "\(setting): the box shown at \(box) is painted")
            }
            let elsewhere = run.file.changed(from: printed, outside: run.shown.map { $0.grown(by: 2) })
            #expect(elsewhere == 0, "\(setting): \(elsewhere) pixels changed where no box is shown")
            #expect(run.rows.map(\.check) == Controls.checks, "\(setting): \(run.rows)")
            #expect(run.rows.allSatisfy { $0.shownWord == "Passed" }, "\(setting): \(run.rows)")
        }
        #expect(off.treatments == [.notAsked, .notAsked])
        #expect(on.treatments == [.couldNotWiden(.scanOrPicture), .couldNotWiden(.scanOrPicture)],
                "the run was asked to widen and left both boxes: \(on.treatments)")
        #expect(on.shown == off.shown)
        #expect(on.file.pixels == off.file.pixels, "the two files show the same pixels")
        #expect(on.rows == off.rows)
    }

    /// The same list, boxes and reading on typed text, where the setting does
    /// widen a box: a run that never read it would fail here.
    @Test("On typed text Cover Other Words widens the box over the words beside it, and off it does not",
          .timeLimit(.minutes(5)))
    func typedTextBesideThem() async throws {
        let page = ScannedPage(print: .typed, lines: InkStripRunEntryTests.lines)
        let word = try page.pixels(of: Self.name), beside = try page.pixels(of: "today.")
        let off = try await Self.outcome(page, coverOtherWords: false, scans: false)
        let on = try await Self.outcome(page, coverOtherWords: true, scans: false)
        #expect(off.file.black(in: word) == 1 && on.file.black(in: word) == 1, "the name is painted over either way")
        #expect(off.treatments == [.notAsked])
        #expect(on.treatments == [.widened])
        #expect(off.file.black(in: beside) < 0.6, "off, the line's last word stays: \(off.file.black(in: beside)) black")
        #expect(on.file.black(in: beside) == 1, "on, the box runs over it: \(on.file.black(in: beside)) black")
    }
}
