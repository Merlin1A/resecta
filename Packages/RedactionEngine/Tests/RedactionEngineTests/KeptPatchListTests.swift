import Foundation
import Testing

// The patches kept for good are a list in the repository, not a number: each
// one on it is in the Mutants folder, once, with what it guards against, and
// the folder holds no patch that is not on it.

@Suite("The list of patches kept for good")
struct KeptPatchListTests {
    static let guards: Set<String> = ["leak", "false-clear", "loss", "miss", "privacy", "instrument", "searchable"]

    static func folder() -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../Mutants").standardized
    }

    @Test("Each patch on the list is in the folder, is listed once and says what it guards against")
    func listMatchesFolder() throws {
        let folder = Self.folder()
        let lines = try String(contentsOf: folder.appendingPathComponent("KEPT.tsv"), encoding: .utf8)
            .split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
        try #require(lines.first == ["patch", "guards"], "the list starts with its two headings")
        let rows = lines.dropFirst()
        // A patch and its line can leave together: the change that means it lowers this number too.
        #expect(rows.filter { $0.last != "searchable" }.count >= 688, "patches have left the list")
        #expect(rows.allSatisfy { $0.count == 2 && Self.guards.contains($0[1]) }, "\(rows.filter { $0.count != 2 || !Self.guards.contains($0[1]) })")
        let names = rows.map { $0[0] }
        #expect(Set(names).count == names.count, "a patch is listed twice")
        let stored = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".patch") })
        #expect(names.filter { !stored.contains($0) } == [], "listed, and not in the folder")
        #expect(stored.subtracting(names).sorted() == [], "in the folder, and not listed")
    }
}
