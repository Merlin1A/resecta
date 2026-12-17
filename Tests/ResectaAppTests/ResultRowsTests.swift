import Foundation
import PDFKit
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// Every result row of five made runs, held word for word in
// `Fixtures/ResultRows.txt`: the check, its name, its status and sentences,
// and what the results screen says for it. Each run goes through the
// coordinator, with a real file and a real record. A change that means to
// leave the results alone leaves that file alone; one that means to change a
// word changes it there, where a reader sees the old words beside the new.
// The time a check took is the one thing left out.

@Suite("The result rows of five made runs, word for word", .serialized, .tags(.coordination, .critical))
@MainActor
struct ResultRowsTests {

    private typealias Controls = ExportControls

    nonisolated enum Run: String, CaseIterable, Sendable {
        case byHand = "two pages, a box drawn on each"
        case recordGone = "two pages, a box drawn on each, checked again with no record"
        case onATurnedScan = "a turned scan, one box placed by Search and one by Scan"
        case searchLeftOne = "typed text, Search, one of two matches left without a box"
        case scanLeftOne = "typed text, Scan, the phone number left without a box"
    }

    private static func report(of run: Run) async throws -> VerificationReport {
        switch run {
        case .byHand, .recordGone:
            let coord = try Controls.loaded()
            try await Controls.redact(coord)
            if run == .recordGone {
                try Controls.replaceRecord(coord, with: nil)
                try await Controls.verifyAgain(coord)
            }
            return try Controls.report(coord)
        case .onATurnedScan:
            let coord = try ScannedPage(print: .picture, turn: 90).loaded(coverOtherWords: false)
            try await Controls.searchAndApply("Marisol", on: coord) { $0.matchedText.contains("Marisol") }
            try await Controls.scanAndApply([.email], on: coord) { $0.piiCategory == .email }
            return try await Controls.rowsAfterRedacting(coord)
        case .searchLeftOne:
            let coord = try Controls.printed(["Account of Smith", "Witnessed by Smith"])
            var ticked = 0
            try await Controls.searchAndApply("Smith", on: coord) { _ in
                ticked += 1
                return ticked == 1
            }
            return try await Controls.rowsAfterRedacting(coord)
        case .scanLeftOne:
            let coord = try Controls.printed(["Write to rowan.hale@example.com", "Call (202) 555-0147 before noon"])
            try await Controls.scanAndApply([.email, .phone], on: coord) { $0.piiCategory == .email }
            return try await Controls.rowsAfterRedacting(coord)
        }
    }

    /// A report as lines of text, one for each thing a row says.
    private static func lines(_ report: VerificationReport) -> [String] {
        var out = ["overall: \(report.overallStatus)"]
        for layer in report.layers {
            let shown = VerificationRowModel(layer: layer, perPageModes: report.perPageModes)
            out.append("- \(layer.layer.map { "\($0)" } ?? "no check"): \(layer.name)")
            out.append("  status: \(layer.status)\(layer.couldNotVerify ? ", could not verify" : "")")
            out.append("  short: \(layer.shortDescription)")
            out.append("  detail: \(layer.detailDescription.isEmpty ? "none" : layer.detailDescription)")
            if let pages = layer.pageReferences { out.append("  pages: \(pages.map { String($0 + 1) }.joined(separator: ", "))") }
            if let terms = layer.reviewTermTexts { out.append("  lists: \(terms.joined(separator: " | "))") }
            for query in layer.queryLines ?? [] { out.append("  query: \(line(query))") }
            out.append("  shown: \(shown.title) | \(shown.outcome.word) | \(shown.caption ?? "no caption")")
            out.append("  explained: \(shown.explainer ?? "nothing")")
            out.append("  rule: \(shown.rule ?? "none")")
            for lead in shown.lead { out.append("  lead: \(lead)") }
            out.append("  spoken: \(shown.spokenLabel)")
        }
        return out.flatMap { $0.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) }
    }

    private static func line(_ query: SearchRecheckQueryLine) -> String {
        let read = switch query.route {
        case .textLayer: "its text layer"
        case .ocr: "text recognition"
        case .mixed(let text, let recognised): "its text layer on \(text), text recognition on \(recognised)"
        }
        let terms = (query.perTerm ?? []).map { "\($0.term) \($0.remaining) left" }
        return ([query.label, "\(query.foundCount)\(query.foundHitCap ? " or more" : "") found", "\(query.appliedCount) applied",
                 "\(query.remainingCount) left", "read by \(read)"]
            + query.optionBadges + terms + (query.unchecked ? ["not asked"] : [])).joined(separator: ", ")
    }

    /// The lines kept for a run: those under its "== " heading, to the next.
    private static func kept(_ run: Run) throws -> [String] {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/ResultRows.txt")
        let all = try String(contentsOf: file, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let start = try #require(all.firstIndex(of: "== " + run.rawValue), "the run is kept in ResultRows.txt")
        return Array(all[(start + 1)...].prefix { !$0.hasPrefix("== ") }.reversed().drop { $0.isEmpty }.reversed())
    }

    @Test("Each row is as it is kept: name, status, sentences, and the words on screen",
          .timeLimit(.minutes(5)), arguments: Run.allCases)
    func rowsAreAsKept(_ run: Run) async throws {
        let now = Self.lines(try await Self.report(of: run)), kept = try Self.kept(run)
        let changes = now.difference(from: kept).map { change in
            switch change {
            case .insert(_, let line, _): "now:  \(line)"
            case .remove(_, let line, _): "kept: \(line)"
            }
        }
        #expect(changes.isEmpty, "\(run.rawValue)\n\(changes.joined(separator: "\n"))")
        #expect(now.filter { $0.hasPrefix("- ") }.count == Controls.checks.count, "one row for each check")
    }
}
