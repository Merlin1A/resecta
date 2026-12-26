import CoreGraphics
import Foundation
import Testing
@testable import RedactionEngine

/// The score of a whole Scan on typed pages whose values are marked by hand:
/// which are covered whole, in part or not at all, and which rows stand on
/// something else. `scan-score-recorded.txt` holds the score as it is on a
/// Mac, and `scan-score-ios-26.4.1-differences.txt` what that simulator has
/// otherwise. A change to what Scan lists changes them in the same commit, and
/// the difference is the list of what it gained and lost. Each run writes its
/// own score to a file and prints where.
///
/// The documents are made, and the forms are one of each, not as often as
/// people write them: the figures compare two versions of Scan and do not say
/// how much it covers of a real document. No page is a scan. Names have floors
/// in `scan-score-names-floors.txt`: the lines of a Mac's own score that hold
/// "Name" and "values".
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

    /// The two systems with a record. On any other the differences from the
    /// Mac's are printed and nothing fails, until that system has one.
    enum System {
        case mac, iOS26, other

        static var current: System {
            #if os(macOS)
            return .mac
            #elseif targetEnvironment(simulator)
            let version = ProcessInfo.processInfo.operatingSystemVersion
            return (version.majorVersion, version.minorVersion, version.patchVersion) == (26, 4, 1) ? .iOS26 : .other
            #else
            return .other
            #endif
        }
    }

    /// A system's record: the Mac's file, and for the iOS 26.4.1 simulator the
    /// same with its own short list of differences applied.
    static func record(of system: System) throws -> [String] {
        let mac = try ScanScorePage.recorded()
        guard system == .iOS26 else { return mac }
        let list = try ScanScorePage.recorded("scan-score-ios-26.4.1-differences")
        let lacks = list.filter { $0.hasPrefix("- ") }.map { String($0.dropFirst(2)) }
        let has = list.filter { $0.hasPrefix("+ ") }.map { String($0.dropFirst(2)) }
        let stale = Set(lacks).subtracting(mac).sorted()
        try #require(stale.isEmpty, "the differences of iOS name lines the Mac's record no longer has, so its run is owed:\n\(stale.joined(separator: "\n"))")
        return mac.filter { !lacks.contains($0) } + has
    }

    @Test("Every kind but names: the score is the recorded one, line for line, on a Mac and on the iOS 26.4.1 simulator")
    func recordedScore() async throws {
        let kinds = Set(PIICategory.allCases).subtracting([.name])
        let now = try await Self.score("pages", ScanScorePage.pages(), categories: kinds)
            + Self.score("forms", ScanScorePage.forms(), categories: kinds)
        try Self.write(now, as: "scan-score")
        _ = try Self.record(of: .iOS26)
        let was = try Self.record(of: .current), nowSet = Set(now), wasSet = Set(was)
        let gone = was.filter { !nowSet.contains($0) }, new = now.filter { !wasSet.contains($0) }
        let difference = "no longer so:\n\(gone.prefix(60).joined(separator: "\n"))\nnew:\n\(new.prefix(60).joined(separator: "\n"))"
        if System.current == .other {
            print("SCAN SCORE, a system with no record of its own, against the Mac's: \(difference)")
        } else {
            #expect(gone.isEmpty && new.isEmpty, "\(difference)")
        }
        #expect(now.count > 100, "\(now.count) lines")
    }

    @Test("A page is judged by the letters under the boxes: whole, in part, missed, another kind, and rows on other words")
    func judged() {
        let page = ScanScorePage(id: "made", lines: ["Home: 206-555-0134", "Office 206-555-0177"], values: [
            .init(parts: [.init(line: 0, start: 6, count: 12)], kind: "Phone"),
            .init(parts: [.init(line: 1, start: 7, count: 12)], kind: "none", leave: "organisation")])
        let inks = page.ink()
        /// A row whose box is the ink of the characters from one place to
        /// another, `short` points narrower at its end and `high` of its height.
        func row(_ kind: PIICategory, line: Int, _ from: Int, _ to: Int, short: Double = 0, high: Double = 1) -> SearchResult {
            let all = inks[line][from...to].reduce(CGRect.null) { $0.union($1) }
            let box = CGRect(x: Double(all.minX), y: Double(all.minY), width: Double(all.width) - short / 612, height: Double(all.height) * high)
            return SearchResult(pageIndex: 0, normalizedRect: box, matchedText: "made", contextSnippet: "",
                                source: .textLayer, term: kind.rawValue, piiCategory: kind)
        }
        func judge(_ rows: [SearchResult]) -> ScanScorePage.Judged { page.judge(rows, categories: Set(PIICategory.allCases)) }

        #expect(judge([]).lines == ["missed\tPhone\t206-555-0134"])
        #expect(judge([row(.phone, line: 0, 6, 17)]).lines == [])
        #expect(judge([row(.phone, line: 0, 6, 17)]).values.map { $0.outcome } == [.whole])
        #expect(judge([row(.phone, line: 0, 6, 16)]).lines == ["part\tPhone\t206-555-0134, left: 4"])
        #expect(judge([row(.phone, line: 0, 6, 17, short: 0.1)]).lines == [], "less than a pixel")
        #expect(judge([row(.phone, line: 0, 6, 17, short: 1.5)]).lines == ["part\tPhone\t206-555-0134, left: 4"], "past the last letter's middle")
        #expect(judge([row(.phone, line: 0, 6, 17, high: 0.7)]).values.map { $0.outcome } == [.missed], "past the middle of its height")
        #expect(judge([row(.account, line: 0, 6, 17)]).lines == ["as Account\tPhone\t206-555-0134"])
        let label = judge([row(.phone, line: 0, 0, 17)])
        #expect(label.lines == [] && label.lettersBeside == 4)
        let others = judge([row(.phone, line: 0, 6, 17), row(.phone, line: 1, 7, 18), row(.address, line: 0, 0, 3)])
        #expect(others.rows.map { $0.standing } == [.value, .organisation, .other])
        #expect(others.lines == ["row on organisation\tPhone\tmade", "row on other\tAddress\tmade"])
    }

    /// The number that follows `words` in a line of totals.
    static func number(_ words: String, in line: String) throws -> Int {
        let found = try #require(line.range(of: "\(words) "), "\(words) in \(line)")
        return try #require(Int(line[found.upperBound...].prefix { $0.isNumber }), "a number after \(words) in \(line)")
    }

    @Test("Names: no fewer covered whole than recorded and no more rows on other words",
          .enabled(if: ScanScoreTests.System.current == .mac && PIIDetector.isNameNERAvailable(), "the floors are a Mac's, with its name model"))
    func names() async throws {
        let kinds = Set(PIICategory.allCases)
        let now = try await Self.score("pages", ScanScorePage.pages(), categories: kinds)
            + Self.score("forms", ScanScorePage.forms(), categories: kinds)
        try Self.write(now, as: "scan-score-names")
        let floors = try ScanScorePage.recorded("scan-score-names-floors")
        #expect(floors.count == 6, "a floor for each set at each setting, not \(floors.count)")
        for floor in floors {
            let total = floor.split(separator: "\t").prefix(3).joined(separator: "\t")
            let line = try #require(now.first { $0.hasPrefix(total + "\t") }, "\(total) is in the score")
            let marked = try Self.number("values", in: line), markedThen = try Self.number("values", in: floor)
            let whole = try Self.number("whole", in: line), least = try Self.number("whole", in: floor)
            let other = try Self.number("on other words", in: line), most = try Self.number("on other words", in: floor)
            #expect(marked == markedThen, "\(total): \(marked) names are marked, \(markedThen) when the floor was set")
            #expect(whole >= least, "\(total): \(whole) names are covered whole, \(least) when the floor was set")
            #expect(other <= most, "\(total): \(other) rows stand on other words, \(most) when the floor was set")
        }
    }
}
