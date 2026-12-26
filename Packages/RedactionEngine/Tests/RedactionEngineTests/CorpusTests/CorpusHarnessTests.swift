import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// The corpus runner's own rules, on small pages and on every run of the suite:
// a run holds exactly the cells it owes, a document or a ground truth that
// cannot be read is a failure, and the cells whose boxes Search places reach
// the ink check and the Search Re-check.

@Suite("The corpus runner's cells", .serialized)
struct CorpusHarnessTests {
    typealias Runner = VerificationCorpusRunnerTests

    private static let phone = "(217) 555-0100"

    private static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("corpus-harness-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("A whole run owes 86 cells and a full-apply run 32, each named once")
    func owedCells() throws {
        let manifest = try Runner.loadManifest()
        let whole = Runner.expectedCells(manifest: manifest, fullApply: false, only: nil)
        #expect(whole.count == 86)
        #expect(Set(whole).count == whole.count)
        #expect(whole.filter { $0.contains("/placed") }.count == 6)
        #expect(whole.allSatisfy { $0.split(separator: "/")[1] == "secureRasterization" })
        #expect(Runner.expectedCells(manifest: manifest, fullApply: true, only: nil).count == 32)
        #expect(Runner.expectedCells(manifest: manifest, fullApply: false, only: ["packet"]).count == 4)
        #expect(Runner.factoryInputs().count == Runner.factoryCellCount)
    }

    @Test("A run lacks a cell that did not run, one it did not owe, one that ran twice and one it skipped; an empty run lacks everything")
    func shortfall() {
        let owed = ["a/m/x", "b/m/x"]
        #expect(Runner.shortfall(run: owed, skipped: [:], expected: owed).isEmpty)
        #expect(Runner.shortfall(run: ["a/m/x"], skipped: [:], expected: owed) == ["did not run: b/m/x"])
        #expect(Runner.shortfall(run: owed + ["c/m/x"], skipped: [:], expected: owed) == ["ran and was not owed: c/m/x"])
        #expect(Runner.shortfall(run: owed + ["a/m/x"], skipped: [:], expected: owed) == ["1 cell(s) ran twice"])
        #expect(Runner.shortfall(run: owed, skipped: ["c": "file missing"], expected: owed) == ["skipped: c: file missing"])
        #expect(!Runner.shortfall(run: [], skipped: [:], expected: []).isEmpty)
        // The one document whose scan reads nothing may be skipped for that, and for nothing else.
        let filler = "perf-filler-120pp"
        #expect(Runner.shortfall(run: owed, skipped: [filler: Runner.scanReadNothingReason], expected: owed).isEmpty)
        #expect(Runner.shortfall(run: owed, skipped: [filler: "file missing"], expected: owed).count == 1)
    }

    @Test("A document whose ground truth or whose file is missing fails the run; with both it holds its two cells")
    func missingGroundTruthFails() async throws {
        let root = try Self.folder(), out = try Self.folder()
        defer { for url in [root, out] { try? FileManager.default.removeItem(at: url) } }
        let data = RegionCoverageUnselectedTests.twoPhoneLines()
        let file = root.appendingPathComponent("two-phones.pdf"), truth = root.appendingPathComponent("two-phones-truth.json")
        try data.write(to: file)
        try Data("""
        {"occurrences": [{"id": "phone-1", "value": "\(Self.phone)", "category": "phone", "page": 0,
          "bbox": [0.16, 0.88, 0.34, 0.90], "expectation": "must_fire"}]}
        """.utf8).write(to: truth)
        let row = Runner.ManifestRow(id: "two-phones", path: file.lastPathComponent, sha256: Runner.sha256Hex(data),
                                     gt: truth.lastPathComponent, source: "external")
        func lacks() async throws -> [String] {
            try await Runner.emit(manifest: [row], root: root.path, only: [row.id], fullApply: false, out: out.path)
        }
        #expect(try await lacks().isEmpty)
        for set in ["all-must-fire", "seeded-subset"] {
            #expect(FileManager.default.fileExists(atPath: "\(out.path)/two-phones/secureRasterization/\(set)/cell.json"))
        }
        try FileManager.default.removeItem(at: truth)
        #expect(try await lacks().contains { $0.hasPrefix("skipped: two-phones: ground truth unresolvable") })
        try FileManager.default.removeItem(at: file)
        let none = try await lacks()
        #expect(none.contains("did not run: two-phones/secureRasterization/all-must-fire"), "\(none)")
    }

    @Test("Boxes placed by Search reach the ink check and the Search Re-check, with Cover Other Words off and on",
          arguments: Runner.PlacedArm.allCases)
    func placedBoxesAreChecked(_ arm: Runner.PlacedArm) async throws {
        let out = try Self.folder()
        defer { try? FileManager.default.removeItem(at: out) }
        let data = RegionCoverageUnselectedTests.twoPhoneLines()
        let input = Runner.CellInput(
            docId: "two-phones", data: data, docSHA: Runner.sha256Hex(data),
            regionSet: Runner.fixedSet(arm.rawValue, seeds: []), regionSource: "typed-search",
            expectedVisible: [], notes: "", verifyOnly: false, termsOverride: nil,
            placedValues: [Self.phone], switchOn: arm == .on)
        #expect(try await Runner.runCell(input, out: out.path) == nil)
        let cell = out.appendingPathComponent("two-phones/secureRasterization/\(arm.rawValue)")
        let record = try String(contentsOf: cell.appendingPathComponent("record.txt"), encoding: .utf8)
        #expect(record.contains("inkVerdicts=1"), "one box, placed from typed text, is judged: \(record)")
        let report = try #require(try JSONSerialization.jsonObject(
            with: Data(contentsOf: cell.appendingPathComponent("report.json"))) as? [String: Any])
        let rows = try #require(report["layers"] as? [[String: Any]])
        let recheck = try #require(rows.first { $0["name"] as? String == VerificationLayer.searchRecheck.name })
        #expect((recheck["status"] as? [String: Any])?["case"] as? String == "pass", "\(recheck)")
    }
}
