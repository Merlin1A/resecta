import Foundation
import RedactionEngine
import Testing
@testable import ResectaApp

// Undo of a switch from Scan to Search brings the Scan's results back with
// what was known of them: the Scan had ended, so the run is told which
// results were left unticked on purpose, as if there had been no switch.
// Each case Scans a made page with two or three addresses and a phone
// number, ticks some, applies, and redacts.

@Suite("Mode switch undone: the run is told what was left unticked", .serialized, .tags(.search))
@MainActor
struct ModeSwitchUndoneRunTests {

    private typealias Controls = ExportControls

    /// How the Scan's results are brought back before the Apply. `none`: no
    /// switch, the reading every other route must match.
    enum Route: String, CaseIterable, Sendable { case none, undone, undoneInANewSheet, undoneAfterATypedRun, appliedThenUndone }

    private static let a = "rowan.hale@example.com", b = "marisol.vance@example.com", c = "ines.okafor@example.com"

    private static func scanned(on coord: PipelineCoordinator) async throws -> SearchState {
        let session = SearchState()
        session.searchModeType = .piiScan
        session.enabledPIICategories = [.email, .phone]
        try await Controls.run(session, on: coord)
        return session
    }

    /// Switches `session` to Search, then taps Undo: in the same sheet, in a
    /// sheet opened anew, or after a typed search ran in between.
    private static func switchedAndUndone(_ session: SearchState, _ route: Route,
                                          on coord: PipelineCoordinator) async throws -> SearchState {
        let snapshot = SearchAndRedactSheet.modeSwitchSnapshot(of: session, previousMode: .piiScan)
        session.searchModeType = .text
        session.clearResults()
        var target = session
        if route == .undoneAfterATypedRun { session.queryText = "Copy"; try await Controls.run(session, on: coord) }
        if route == .undoneInANewSheet { target = SearchState(); coord.redactionState.activeSearch = target }
        SearchAndRedactSheet.restoreModeSwitchSnapshot(snapshot, in: target)
        return target
    }

    private static func leftOpen(_ state: RedactionState) -> [String] {
        (state.runEntryDeselectionSnapshot()?.items ?? []).map(\.matchedText)
    }

    @Test("After the Undo, Apply and Redact read as with no switch: the addresses left unticked are named and the export passes",
          .timeLimit(.minutes(5)), arguments: Route.allCases, [false, true])
    func everyRoute(_ route: Route, oneAddressTicked: Bool) async throws {
        let coord = try Controls.printed(["Write to \(Self.a)", "Copy to \(Self.b)", "Call 217-555-0142"])
        var session = try await Self.scanned(on: coord)
        let appliedFirst = route == .appliedThenUndone
        if appliedFirst { try await Controls.apply(session, on: coord) { $0.piiCategory == .phone } }
        if route != .none { session = try await Self.switchedAndUndone(session, route, on: coord) }
        if !appliedFirst || oneAddressTicked {
            try await Controls.apply(session, on: coord) {
                ($0.piiCategory == .phone && !appliedFirst) || (oneAddressTicked && $0.matchedText == Self.a)
            }
        }
        let open = Self.leftOpen(coord.redactionState)
        #expect(open == (oneAddressTicked ? [Self.b] : [Self.a, Self.b]))
        let report = try await Controls.rowsAfterRedacting(coord)
        let overall = report.overallStatus
        #expect(overall == .pass)
        for check in [VerificationLayer.searchRecheck, .detectionSweep] {
            let word = try report.row(check).shownWord
            #expect(word == "Passed", "\(check)")
        }
    }

    /// Scan; apply the phone number and the first address; delete that
    /// address's box; Scan again if `secondScan`; switch to Search and Undo if
    /// `switched`; apply the third address; redact. What the run is told was
    /// left open, and how it reads.
    private static func deletedBoxReading(switched: Bool, secondScan: Bool) async throws -> (open: [String], overall: VerificationStatus, words: [String]) {
        let coord = try Controls.printed(["Write to \(a)", "Copy to \(b)", "Mail \(c)", "Call 217-555-0142"])
        let state = coord.redactionState
        var session = try await scanned(on: coord)
        try await Controls.apply(session, on: coord) { $0.piiCategory == .phone || $0.matchedText == a }
        let box = try #require(state.regions[0]?.first { state.appliedMatchAudit[$0.id]?.matchedText == a }, "the first address has its box")
        state.removeRegion(box.id, page: 0, undoManager: nil)
        if secondScan { try await Controls.run(session, on: coord) }
        if switched { session = try await switchedAndUndone(session, .undone, on: coord) }
        try await Controls.apply(session, on: coord) { $0.matchedText == c }
        let open = leftOpen(state)
        let report = try await Controls.rowsAfterRedacting(coord)
        let words = try [VerificationLayer.searchRecheck, .detectionSweep].map { try report.row($0).shownWord }
        return (open, report.overallStatus, words)
    }

    @Test("A value whose box was deleted is not left unticked after the Undo, also with a second Scan before the switch: the export asks for review, as with no switch",
          .timeLimit(.minutes(5)), arguments: [false, true])
    func deletedBox(secondScan: Bool) async throws {
        let plain = try await Self.deletedBoxReading(switched: false, secondScan: secondScan)
        let undone = try await Self.deletedBoxReading(switched: true, secondScan: secondScan)
        #expect(plain.open == [Self.b], "only the address left unticked is named")
        #expect(plain.overall != .pass, "the address whose box was deleted is printed in the export")
        #expect(undone.open == plain.open)
        #expect(undone.overall == plain.overall)
        #expect(undone.words == plain.words)
    }
}
