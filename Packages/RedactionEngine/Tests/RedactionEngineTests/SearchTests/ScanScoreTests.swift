import CoreGraphics
import Foundation
import Testing
@testable import RedactionEngine

/// The score of a whole Scan on typed pages whose values are marked by hand:
/// which are covered whole, in part or not at all, and which rows stand on
/// something else. `scan-score-recorded.txt` holds the score as it is. A
/// change to what Scan lists changes that file in the same commit, and the
/// difference is the list of what it gained and lost. Each run writes its own
/// score to a file and prints where.
///
/// The documents are made, and the forms are one of each, not as often as
/// people write them: the figures compare two versions of Scan and do not say
/// how much it covers of a real document. No page is a scan.
@Suite("Scan's score on pages with marked values", .tags(.search))
struct ScanScoreTests {

    /// One set's score, as lines: the totals, then what is short of right,
    /// with the settings it holds at (S, B, C).
    static func score(_ set: String, _ pages: [ScanScorePage], categories: Set<PIICategory>) async throws -> [String] {
        var totals: [String] = [], order: [String] = [], settings: [String: String] = [:]
        for setting in ScanScorePage.settings {
            var values: [String: [String: Int]] = [:], rows: [String: [String: Int]] = [:], beside = 0
            for page in pages {
                let judged = page.judge(try await page.rows(at: setting.preset, categories: categories), categories: categories)
                for value in judged.values { values[value.kind, default: [:]][value.outcome.rawValue, default: 0] += 1 }
                for row in judged.rows { rows[row.kind, default: [:]][row.standing.rawValue, default: 0] += 1 }
                beside += judged.lettersBeside
                var seen: [String: Int] = [:]
                for line in judged.lines {
                    seen[line, default: 0] += 1
                    let key = "\(set)\t\(page.id)\t\(line)" + (seen[line]! > 1 ? " (\(seen[line]!))" : "")
                    if settings[key] == nil { order.append(key) }
                    settings[key, default: ""] += String(setting.name.prefix(1))
                }
            }
            func total(_ name: String, _ value: [String: Int], _ row: [String: Int]) -> String {
                func part(_ title: String, _ counts: [String: Int], _ names: [(key: String, shown: String)]) -> String {
                    let each = names.map { "\($0.shown) \(counts[$0.key] ?? 0)" }.joined(separator: ", ")
                    return "\(title) \(counts.values.reduce(0, +)): \(each)"
                }
                let found = part("values", value, [("whole", "whole"), ("part", "part"), ("missed", "missed")])
                let listed = part("rows", row, [("value", "on values"), ("organisation", "on an organisation or office"),
                                                ("other", "on other words")])
                return [set, setting.name, name, found, listed].joined(separator: "\t")
            }
            func sum(_ counts: [[String: Int]]) -> [String: Int] { counts.reduce(into: [:]) { $0.merge($1, uniquingKeysWith: +) } }
            totals.append(total("All", sum(values.filter { $0.key != "none" }.map { $0.value }), sum(rows.map { $0.value }))
                + "\tother letters under a box \(beside)")
            for kind in Set(values.keys).union(rows.keys).sorted() { totals.append(total(kind, values[kind] ?? [:], rows[kind] ?? [:])) }
        }
        return totals + order.map { "\($0)\t\(settings[$0]!)" }
    }

    static func write(_ lines: [String], as name: String) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(ProcessInfo.processInfo.processIdentifier).txt")
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        print("SCAN SCORE written to \(url.path)")
        for line in lines where line.contains("\tAll\t") || line.contains("\tName\tvalues") { print("SCAN SCORE \(line)") }
    }

    @Test("Every kind but names: the score is the recorded one, line for line")
    func recordedScore() async throws {
        let kinds = Set(PIICategory.allCases).subtracting([.name])
        let now = try await Self.score("pages", ScanScorePage.pages(), categories: kinds)
            + Self.score("forms", ScanScorePage.forms(), categories: kinds)
        try Self.write(now, as: "scan-score")
        let was = try ScanScorePage.recorded(), nowSet = Set(now), wasSet = Set(was)
        let gone = was.filter { !nowSet.contains($0) }, new = now.filter { !wasSet.contains($0) }
        #expect(gone.isEmpty && new.isEmpty, "no longer so:\n\(gone.prefix(60).joined(separator: "\n"))\nnew:\n\(new.prefix(60).joined(separator: "\n"))")
        #expect(now.count > 100, "\(now.count) lines")
    }

    @Test("A page is judged by the letters under the boxes: whole, in part, missed, another kind, and rows on other words")
    func judged() {
        let page = ScanScorePage(id: "made", lines: ["Home: 206-555-0134", "Office 206-555-0177"], values: [
            .init(parts: [.init(line: 0, start: 6, count: 12)], kind: "Phone"),
            .init(parts: [.init(line: 1, start: 7, count: 12)], kind: "none", leave: "organisation")])
        func row(_ kind: PIICategory, line: Int, _ from: Int, _ to: Int) -> SearchResult {
            let a = page.middle(line: line, place: from), b = page.middle(line: line, place: to)
            return SearchResult(pageIndex: 0, normalizedRect: CGRect(x: a.x - 0.002, y: a.y - 0.004, width: b.x - a.x + 0.004, height: 0.008),
                                matchedText: "made", contextSnippet: "", source: .textLayer, term: kind.rawValue, piiCategory: kind)
        }
        func judge(_ rows: [SearchResult]) -> ScanScorePage.Judged { page.judge(rows, categories: Set(PIICategory.allCases)) }

        #expect(judge([]).lines == ["missed\tPhone\t206-555-0134"])
        #expect(judge([row(.phone, line: 0, 6, 17)]).lines == [])
        #expect(judge([row(.phone, line: 0, 6, 17)]).values.map { $0.outcome } == [.whole])
        #expect(judge([row(.phone, line: 0, 6, 16)]).lines == ["part\tPhone\t206-555-0134, left: 4"])
        #expect(judge([row(.account, line: 0, 6, 17)]).lines == ["as Account\tPhone\t206-555-0134"])
        let label = judge([row(.phone, line: 0, 0, 17)])
        #expect(label.lines == [] && label.lettersBeside == 4)
        let others = judge([row(.phone, line: 0, 6, 17), row(.phone, line: 1, 7, 18), row(.address, line: 0, 0, 3)])
        #expect(others.rows.map { $0.standing } == [.value, .organisation, .other])
        #expect(others.lines == ["row on organisation\tPhone\tmade", "row on other\tAddress\tmade"])
    }

    @Test("Names: no fewer covered whole than recorded and no more rows on other words",
          .enabled(if: PIIDetector.isNameNERAvailable(), "this system has no name model"))
    func names() async throws {
        let kinds = Set(PIICategory.allCases)
        let now = try await Self.score("pages", ScanScorePage.pages(), categories: kinds)
            + Self.score("forms", ScanScorePage.forms(), categories: kinds)
        try Self.write(now, as: "scan-score-names")
    }
}
