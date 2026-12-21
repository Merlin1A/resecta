import CoreGraphics
import CoreText
import Foundation
import PDFKit
@testable import RedactionEngine

/// A typed page whose values are marked by hand, and what a whole Scan of it
/// covers and lists. It is set in a fixed-width font, so the place of every
/// character is known, and a box is judged by the letters under it.
struct ScanScorePage: Sendable {
    /// A run of characters on one line.
    struct Part: Sendable { var line: Int, start: Int, count: Int }

    /// A marked value: where it stands, its kind as the app names it ("none"
    /// where the app has no such kind) and, for one Scan should not list, why.
    struct Value: Sendable {
        var parts: [Part]
        var kind: String
        var leave: String?
    }

    var id: String
    var lines: [String]
    var values: [Value]

    // MARK: - The page

    private static let width = 612.0, height = 792.0

    /// Ten points, or as much smaller as the longest line needs.
    private var size: Double { min(10, 552 / (0.6 * Double(max(lines.map(\.utf16.count).max() ?? 1, 1)))) }
    private var pitch: Double { min(14, 732 / Double(max(lines.count, 1))) }

    /// The middle of a character, as a share of the page.
    func middle(line: Int, place: Int) -> CGPoint {
        CGPoint(x: (30 + 0.6 * size * (Double(place) + 0.5)) / Self.width,
                y: (752 - pitch * Double(line) + 0.25 * size) / Self.height)
    }

    /// The ink of every character, as shares of the page, line by line.
    func ink() -> [[CGRect]] {
        let font = CTFontCreateWithName("Courier" as CFString, size, nil)
        return lines.enumerated().map { index, line in
            line.utf16.enumerated().map { place, unit in
                var unit = unit, glyph = CGGlyph(), box = CGRect.zero
                if CTFontGetGlyphsForCharacters(font, &unit, &glyph, 1) {
                    _ = CTFontGetBoundingRectsForGlyphs(font, .horizontal, &glyph, &box, 1)
                }
                if box.isEmpty { box = CGRect(x: 0, y: 0, width: 0.6 * size, height: 0.6 * size) }
                let left = 30 + 0.6 * size * Double(place) + Double(box.minX)
                let foot = 752 - pitch * Double(index) + Double(box.minY)
                return CGRect(x: left / Self.width, y: foot / Self.height,
                              width: Double(box.width) / Self.width, height: Double(box.height) / Self.height)
            }
        }
    }

    /// Whether a box holds a character's whole ink: a letter is covered when a
    /// person sees nothing of it. A box may fall short by one pixel at 300 dots
    /// per inch, since a fill is rounded outward to whole pixels.
    static func holds(_ box: CGRect, _ ink: CGRect) -> Bool {
        box.insetBy(dx: -0.24 / width, dy: -0.24 / height).contains(ink)
    }

    func document() -> PDFDocument? {
        let data = NSMutableData()
        var page = CGRect(x: 0, y: 0, width: Self.width, height: Self.height)
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &page, nil) else { return nil }
        let font = CTFontCreateWithName("Courier" as CFString, size, nil)
        context.beginPDFPage(nil)
        for (index, line) in lines.enumerated() where !line.isEmpty {
            context.textPosition = CGPoint(x: 30, y: 752 - pitch * Double(index))
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(
                string: line, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])), context)
        }
        context.endPDFPage()
        context.closePDF()
        return PDFDocument(data: data as Data)
    }

    // MARK: - The Scan

    static let settings: [(name: String, preset: SettingsPreset)] =
        [("Sensitive", .aggressive), ("Balanced", .balanced), ("Conservative", .conservative)]
    private static let cutoffs = PresetThresholdBundle.loadFromEngineBundle()

    enum Failure: Error { case noPage, noFixture(String) }

    /// What a whole Scan of the page lists, as the app asks for it.
    func rows(at setting: SettingsPreset, categories: Set<PIICategory>) async throws -> [SearchResult] {
        guard let document = document() else { throw Failure.noPage }
        let searcher = DocumentSearcher()
        await searcher.setThresholdVector(Self.cutoffs.presets[setting])
        var rows: [SearchResult] = []
        for await row in searcher.search(SendablePDFDocument(document),
                                         mode: .piiScan(categories: categories, options: SearchOptions(includeOCR: true)),
                                         progress: { _, _ in }) { rows.append(row) }
        return rows
    }

    // MARK: - The judging

    /// What the boxes make of one page: the marked values by outcome, the rows
    /// by what they stand on, and a line for everything short of right.
    struct Judged {
        enum Outcome: String { case whole, part, missed }
        enum Standing: String { case value, organisation, other }
        var values: [(kind: String, outcome: Outcome)] = []
        var rows: [(kind: String, standing: Standing)] = []
        /// Letters and digits under a box that belong to no marked value:
        /// labels, and words taken along.
        var lettersBeside = 0
        var lines: [String] = []
    }

    func judge(_ rows: [SearchResult], categories: Set<PIICategory>) -> Judged {
        let scanned = Set(categories.map(\.rawValue)).union(["none"])
        let text = lines.map { Array($0.utf16) }
        func isLetter(_ line: Int, _ place: Int) -> Bool {
            Unicode.Scalar(text[line][place]).map { CharacterSet.alphanumerics.contains($0) } ?? false
        }
        let inks = ink()
        /// Every letter of the page whose ink a row's box holds.
        let held: [Set<[Int]>] = rows.map { row in
            guard row.hasBox else { return [] }
            var out: Set<[Int]> = []
            for line in text.indices where !text[line].isEmpty {
                let y = middle(line: line, place: 0).y
                guard y >= row.normalizedRect.minY, y <= row.normalizedRect.maxY else { continue }
                for place in text[line].indices where isLetter(line, place)
                    && Self.holds(row.normalizedRect, inks[line][place]) { out.insert([line, place]) }
            }
            return out
        }
        let covered = held.reduce(into: Set<[Int]>()) { $0.formUnion($1) }
        func places(_ value: Value) -> [[Int]] {
            value.parts.flatMap { part in
                (part.start..<part.start + part.count).filter { isLetter(part.line, $0) }.map { [part.line, $0] }
            }
        }
        func words(_ value: Value) -> String {
            value.parts.map { (lines[$0.line] as NSString).substring(with: NSRange(location: $0.start, length: $0.count)) }
                .joined(separator: " // ")
        }
        var judged = Judged()
        for value in values where value.leave == nil && scanned.contains(value.kind) {
            let all = places(value), left = all.filter { !covered.contains($0) }
            guard !all.isEmpty else { continue }
            let kinds = Set(zip(rows, held).filter { !$1.isDisjoint(with: all) }.map { $0.0.term })
            judged.values.append((value.kind, left.isEmpty ? .whole : left.count == all.count ? .missed : .part))
            if left.count == all.count {
                judged.lines.append("missed\t\(value.kind)\t\(words(value))")
            } else if !left.isEmpty {
                let open = left.map { String(utf16CodeUnits: [text[$0[0]][$0[1]]], count: 1) }.joined()
                judged.lines.append("part\t\(value.kind)\t\(words(value)), left: \(open)")
            } else if value.kind != "none", !kinds.contains(value.kind) {
                judged.lines.append("as \(kinds.sorted().joined(separator: ", "))\t\(value.kind)\t\(words(value))")
            }
        }
        let mine = Set(values.filter { $0.leave == nil }.flatMap(places))
        let theirs = Set(values.filter { $0.leave == "organisation" || $0.leave == "public" }.flatMap(places))
        for (row, letters) in zip(rows, held) {
            let standing: Judged.Standing = !letters.isDisjoint(with: mine) ? .value
                : !letters.isDisjoint(with: theirs) ? .organisation : .other
            judged.rows.append((row.term, standing))
            guard standing != .value else { continue }
            judged.lines.append("\(row.hasBox ? "row on \(standing)" : "row with no box")\t\(row.term)\t"
                + row.matchedText.replacingOccurrences(of: "\n", with: " // "))
        }
        judged.lettersBeside = covered.subtracting(mine).count
        return judged
    }
}

// MARK: - The two sets

extension ScanScorePage {
    private static func fixture(_ name: String, _ type: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: type, subdirectory: "TestResources")
        else { throw Failure.noFixture(name) }
        return try Data(contentsOf: url)
    }

    static func recorded(_ name: String = "scan-score-recorded") throws -> [String] {
        String(decoding: try fixture(name, "txt"), as: UTF8.self).split(separator: "\n").map(String.init)
    }

    /// Thirty-six made documents, laid out as their kinds of paper are.
    static func pages() throws -> [ScanScorePage] {
        struct File: Decodable {
            struct Mark: Decodable { var line: Int, start: Int, count: Int, kind: String, leave: String? }
            struct Page: Decodable { var id: String, lines: [String], values: [Mark] }
            var pages: [Page]
        }
        return try JSONDecoder().decode(File.self, from: fixture("scan-score-pages", "json")).pages.map { page in
            ScanScorePage(id: page.id, lines: page.lines, values: page.values.map {
                Value(parts: [Part(line: $0.line, start: $0.start, count: $0.count)], kind: $0.kind, leave: $0.leave)
            })
        }
    }

    /// One written form a page, between lines that hold nothing to list.
    static func forms() throws -> [ScanScorePage] {
        let before = ["The blue folder stays on the shelf beside the green door.",
                      "Please leave the lamp on when the last person goes home at night."]
        let after = ["The garden gate is painted every spring before the first warm week.",
                     "Tea and bread are set out on the long table in the hall."]
        return String(decoding: try fixture("scan-score-forms", "txt"), as: UTF8.self).split(separator: "\n")
            .filter { !$0.hasPrefix("#") }.map { entry in
                let fields = entry.split(separator: "\t", maxSplits: 1).map(String.init)
                var printed: [String] = [], values: [Value] = [], open: [Part]?, kind = fields[0]
                for (index, marked) in fields[1].components(separatedBy: " // ").enumerated() {
                    var line = "", start = 0
                    func close() { open?.append(Part(line: before.count + index, start: start, count: line.utf16.count - start)) }
                    var rest = Substring(marked)
                    while !rest.isEmpty {
                        if rest.hasPrefix("[[") {
                            open = []; start = line.utf16.count; rest = rest.dropFirst(2); kind = fields[0]
                            if rest.hasPrefix("Name=") { kind = "Name"; rest = rest.dropFirst(5) }
                        } else if rest.hasPrefix("]]") {
                            close()
                            values.append(Value(parts: open ?? [], kind: kind == "leave" ? "none" : kind,
                                                leave: kind == "leave" ? "other" : nil))
                            open = nil; rest = rest.dropFirst(2)
                        } else { line.append(rest.removeFirst()) }
                    }
                    close()
                    printed.append(line)
                }
                return ScanScorePage(id: printed.joined(separator: " // "), lines: before + printed + after, values: values)
            }
    }
}
