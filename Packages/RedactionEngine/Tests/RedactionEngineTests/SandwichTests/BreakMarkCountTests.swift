import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// Break marks and the two count checks. A source page can give a soft hyphen
// (U+00AD) a box of its own, so the filter keeps it, while the reader of the
// redrawn hidden text does not return it. Character Count and Character
// Lineage counted it on the expected side only and failed a correct file.
// Both now leave the six break marks out on both sides, through one predicate
// that reads the one list of the six.

@Suite("Break marks are outside both sides of Character Count and Character Lineage")
struct BreakMarkCountTests {

    // MARK: - The predicate and the one list

    static let sixMarks: [String] = ["\u{00AD}", "\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}"]

    @Test("The predicate: each of the six marks alone is outside the count; hyphens, letters and digits are inside")
    func predicateTable() {
        for mark in Self.sixMarks {
            #expect(SandwichMetrics.isOutsideCharacterCount(mark), "U+\(String(format: "%04X", mark.unicodeScalars.first!.value)) is outside")
        }
        for kept in ["-", "\u{2010}", "\u{2011}", "a", "7"] {
            #expect(!SandwichMetrics.isOutsideCharacterCount(kept), "\(kept.debugDescription) is inside")
        }
        #expect(SandwichMetrics.isOutsideCharacterCount(" "), "white space stays outside")
        #expect(!SandwichMetrics.isOutsideCharacterCount("a\u{00AD}"), "a letter with a mark is inside")
    }

    @Test("The six marks are written once in the engine, and each reader of them answers as before")
    func oneDefinitionOfTheSix() throws {
        // Each of the six, as a literal in the sources.
        let spellings = ["00AD", "200B", "200C", "200D", "2060", "FEFF"].map { ["u{\($0)}", "0x\($0)"] }
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/RedactionEngine")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        try #require(files.count > 100, "the engine's sources are read")
        var lists: [String] = []
        for file in files {
            for line in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n") {
                let upper = line.uppercased()
                let held = spellings.filter { $0.contains { upper.contains($0.uppercased()) } }.count
                if held >= 2 { lists.append("\(file.lastPathComponent): \(line.trimmingCharacters(in: .whitespaces))") }
            }
        }
        #expect(lists.count == 1 && lists.first?.hasPrefix("TextNormalizer.swift") == true,
                "one line in the engine lists the marks, in TextNormalizer.swift: \(lists)")
        #expect(Set(TextNormalizer.breakMarks.map { String(Character($0)) }) == Set(Self.sixMarks))
        // The three readers, each as before for the six and for "-".
        for mark in Self.sixMarks {
            #expect(TextNormalizer.isRunCharacter(Character(mark)))
            #expect(VerificationEngine.fragmentSeparators.contains(Character(mark)))
            #expect(SandwichMetrics.isOutsideCharacterCount(mark))
        }
        #expect(!TextNormalizer.isRunCharacter("-"))
        #expect(VerificationEngine.fragmentSeparators.contains("-"))
        #expect(!SandwichMetrics.isOutsideCharacterCount("-"))
        let separatorsBefore: Set<Character> = [
            " ", "\u{00A0}", "-", "\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}", "\u{2212}",
            "\u{00AD}", "\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}",
        ]
        #expect(VerificationEngine.fragmentSeparators == separatorsBefore, "the OCR check's separators are the fifteen they were")
    }
}
