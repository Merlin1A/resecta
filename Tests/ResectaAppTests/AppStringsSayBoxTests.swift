import Foundation
import Testing

// The app calls the thing a person draws a "box". No string literal under
// Sources/ResectaApp, outside the debug fixtures and `#if DEBUG` blocks,
// says "region" or "regions" as a whole word (any capitals), except the
// strings on the allow-list below, each with its reason. The list is exact:
// a string not on it fails, and an entry that no longer occurs fails too.
// Identifiers are literals as well, so the word rule is whole words only
// ("handRegions" is not the word).
@Suite struct AppStringsSayBoxTests {

    /// The strings that keep the word, each with its reason.
    static let allowed: [String: String] = [
        // Parts of a scan, not boxes.
        "Some pages hold scanned regions that weren't text-analyzed because OCR is off. "
            + "Turn on Include OCR Pages to search scanned content.": "parts of a scan",
    ]

    static var sources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/ResectaApp")
    }

    @Test("No app string says region for the thing a person draws, except the allow-list")
    func appStringsSayBox() throws {
        var files = 0
        var found: [String: [String]] = [:]
        let walker = FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil)
        while let url = walker?.nextObject() as? URL {
            let name = url.lastPathComponent
            guard name.hasSuffix(".swift"), !name.hasSuffix("+DebugFixtures.swift") else { continue }
            files += 1
            let source = try String(contentsOf: url, encoding: .utf8)
            for (line, text) in Self.literals(in: source) where Self.saysTheWord(text) {
                found[text, default: []].append("\(name):\(line)")
            }
        }
        #expect(files > 150, "the scan read \(files) files under \(Self.sources.path)")
        let unlisted = found.keys.filter { Self.allowed[$0] == nil }.sorted()
        let gone = Self.allowed.keys.filter { found[$0] == nil }.sorted()
        #expect(unlisted.isEmpty, "strings that say region: \(unlisted.map { "\($0) (\(found[$0]!.joined(separator: ", ")))" })")
        #expect(gone.isEmpty, "allow-list entries that no longer occur: \(gone)")
    }

    /// No feature of the app is called beta. Every text file under
    /// Sources/ResectaApp and Resources is read whole, comments included, for
    /// the whole word in any capitals ("alphabetical" is not the word).
    @Test("No text in the app or its resources says beta")
    func noTextSaysBeta() throws {
        let root = Self.sources.deletingLastPathComponent().deletingLastPathComponent()
        let kinds: Set<String> = ["swift", "xcstrings", "strings", "stringsdict", "md", "txt", "json", "html",
                                  "svg", "plist", "xcprivacy", "entitlements"]
        var files = 0
        var found: [String] = []
        for folder in ["Sources/ResectaApp", "Resources"] {
            let walker = FileManager.default.enumerator(at: root.appendingPathComponent(folder),
                                                        includingPropertiesForKeys: nil)
            while let url = walker?.nextObject() as? URL {
                guard kinds.contains(url.pathExtension) else { continue }
                files += 1
                let text = try String(contentsOf: url, encoding: .utf8)
                for (index, line) in text.components(separatedBy: "\n").enumerated()
                where line.range(of: #"\bbeta\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
                    found.append("\(folder) \(url.lastPathComponent):\(index + 1)")
                }
            }
        }
        #expect(files > 250, "the scan read \(files) files under \(root.path)")
        #expect(found.isEmpty, "these lines say beta: \(found)")
    }

    @Test("The reading takes the literals a person can meet and leaves the rest")
    func readingOfAFixedSource() {
        let source = #"""
        // "a region in a comment"
        /* "a region in a block comment" */
        let a = "Delete Region"
        let b = "\(n) region\(n == 1 ? "" : "s")"
        let c = "resultsFinding_handRegions"
        #if DEBUG
        let d = "a debug region"
        #else
        let e = "a release region"
        #endif
        let f = """
            Two regions
            """
        let g = #"a raw "region" \(x)"#
        let h = "\(n == 1 ? "a region" : "two regions")"
        """#
        let read = Self.literals(in: source).map(\.1)
        #expect(read.filter(Self.saysTheWord)
                == ["Delete Region", "\\(…) region\\(…)", "a release region", "\n    Two regions\n    ", #"a raw "region" \(x)"#,
                    "a region", "two regions"])
        #expect(read.contains("resultsFinding_handRegions") && !Self.saysTheWord("resultsFinding_handRegions"))
    }

    // MARK: - The reading

    static func saysTheWord(_ text: String) -> Bool {
        text.range(of: #"\bregions?\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Each `"…"` and `"""…"""` literal with its line, outside comments and
    /// `#if DEBUG` blocks; an interpolation reads as `\(…)`, and a literal
    /// inside one is read as a literal of its own.
    static func literals(in source: String) -> [(Int, String)] {
        let s = Array(source.utf8)
        var out: [(Int, String)] = []
        var i = 0, line = 1
        var debug: [Bool] = []
        func at(_ k: Int, _ text: String) -> Bool {
            let t = Array(text.utf8)
            return k + t.count <= s.count && Array(s[k..<k + t.count]) == t
        }
        func lineEnd(_ k: Int) -> Int { s[k...].firstIndex(of: UInt8(ascii: "\n")) ?? s.count }
        while i < s.count {
            let c = s[i]
            if c == UInt8(ascii: "\n") { line += 1; i += 1; continue }
            if at(i, "//") { i = lineEnd(i); continue }
            if at(i, "/*") {
                var j = i + 2
                while j < s.count, !at(j, "*/") { if s[j] == UInt8(ascii: "\n") { line += 1 }; j += 1 }
                i = j + 2; continue
            }
            if c == UInt8(ascii: "#") {
                // A raw string: no escapes and no interpolation, closed by the same quotes and hashes.
                var h = i
                while h < s.count, s[h] == UInt8(ascii: "#") { h += 1 }
                if h < s.count, s[h] == UInt8(ascii: "\"") {
                    let quotes = at(h, "\"\"\"") ? "\"\"\"" : "\""
                    let close = quotes + String(repeating: "#", count: h - i)
                    var j = h + quotes.utf8.count
                    while j < s.count, !at(j, close) { j += 1 }
                    let text = String(decoding: s[(h + quotes.utf8.count)..<min(j, s.count)], as: UTF8.self)
                    if !debug.contains(true) { out.append((line, text)) }
                    line += text.filter { $0 == "\n" }.count
                    i = j + close.utf8.count; continue
                }
            }
            if c == UInt8(ascii: "#"), i == 0 || [UInt8(ascii: "\n"), UInt8(ascii: " "), UInt8(ascii: "\t")].contains(s[i - 1]) {
                let rest = String(decoding: s[i..<lineEnd(i)], as: UTF8.self)
                if rest.hasPrefix("#if ") { debug.append(rest.dropFirst(4).trimmingCharacters(in: .whitespaces) == "DEBUG"); i = lineEnd(i); continue }
                if rest.hasPrefix("#else") || rest.hasPrefix("#elseif") { if !debug.isEmpty { debug[debug.count - 1] = false }; i = lineEnd(i); continue }
                if rest.hasPrefix("#endif") { _ = debug.popLast(); i = lineEnd(i); continue }
            }
            let hidden = debug.contains(true)
            if at(i, "\"\"\"") {
                var j = i + 3
                while j < s.count, !at(j, "\"\"\"") { j += 1 }
                let text = String(decoding: s[(i + 3)..<j], as: UTF8.self)
                if !hidden { out.append((line, text)) }
                line += text.filter { $0 == "\n" }.count
                i = j + 3; continue
            }
            if c == UInt8(ascii: "\"") {
                var j = i + 1
                var text: [UInt8] = []
                while j < s.count, s[j] != UInt8(ascii: "\""), s[j] != UInt8(ascii: "\n") {
                    if at(j, "\\(") {
                        var k = j + 2, depth = 1
                        while k < s.count, depth > 0 {
                            if s[k] == UInt8(ascii: "(") { depth += 1 }
                            else if s[k] == UInt8(ascii: ")") { depth -= 1 }
                            else if s[k] == UInt8(ascii: "\"") {
                                let e = s[(k + 1)...].firstIndex(of: UInt8(ascii: "\"")) ?? s.count
                                if !hidden { out.append((line, String(decoding: s[(k + 1)..<e], as: UTF8.self))) }
                                k = e
                            }
                            k += 1
                        }
                        text += Array("\\(…)".utf8); j = k; continue
                    }
                    if s[j] == UInt8(ascii: "\\") { text += s[j..<min(j + 2, s.count)]; j += 2; continue }
                    text.append(s[j]); j += 1
                }
                if !hidden { out.append((line, String(decoding: text, as: UTF8.self))) }
                i = j + 1; continue
            }
            i += 1
        }
        return out
    }
}
