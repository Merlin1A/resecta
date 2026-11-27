import Testing
import Foundation
import CoreGraphics
import PDFKit
import RedactionEngine

// The clear-page fixtures (Scripts/generate_uitest_clear_page.py) are what
// their screen tests take them for. Each one-word page opens; its page has
// the stated size, crop box and rotation; a search for the one word returns
// exactly one match, centred as displayed within 2 pt of the stated point; no
// other text lies in the clear block; no text lies within 16 pt of the left
// or the top edge as displayed. The two-page fixture holds its pair, its
// wrap and its two marks, each found as stated, and nothing else in its
// blocks. The screen test carries every word's, mark's and line's box as
// PDFKit reports it. The map from the stored page to the page as displayed
// is worked out here by hand, apart from the app's own geometry.

@Suite("The clear-page fixtures")
struct UITestClearPageFixtureTests {

    struct Fixture: CustomTestStringConvertible, Sendable {
        let name: String
        let media: CGRect
        let crop: CGRect
        let rotation: Int
        /// The page as displayed, y up from its bottom-left corner.
        let displayed: CGSize
        let clearBlock: CGRect
        let wordCentre: CGPoint
        var testDescription: String { name }

        /// A rectangle on the stored page, as displayed.
        func displayedRect(_ r: CGRect) -> CGRect {
            switch rotation {
            case 0:
                return r.offsetBy(dx: -crop.minX, dy: -crop.minY)
            case 90:
                // Shown a quarter clockwise: the stored bottom edge is the left
                // edge as displayed, and the stored right edge its bottom.
                return CGRect(x: r.minY - crop.minY, y: crop.maxX - r.maxX, width: r.height, height: r.width)
            case 270:
                // Shown a quarter anticlockwise: the stored top edge is the left
                // edge as displayed, and the stored left edge its bottom.
                return CGRect(x: crop.maxY - r.maxY, y: r.minX - crop.minX, width: r.height, height: r.width)
            default:
                Issue.record("no map written for rotation \(rotation)")
                return .null
            }
        }
    }

    nonisolated static let fixtures = [
        Fixture(name: "uitest_clear_page", media: CGRect(x: 0, y: 0, width: 612, height: 792),
                crop: CGRect(x: 0, y: 0, width: 612, height: 792), rotation: 0,
                displayed: CGSize(width: 612, height: 792),
                clearBlock: CGRect(x: 156, y: 246, width: 300, height: 300), wordCentre: CGPoint(x: 214, y: 515)),
        Fixture(name: "uitest_clear_page_turned", media: CGRect(x: 0, y: 0, width: 612, height: 792),
                crop: CGRect(x: 36, y: 54, width: 540, height: 684), rotation: 90,
                displayed: CGSize(width: 684, height: 540),
                clearBlock: CGRect(x: 192, y: 170, width: 300, height: 200), wordCentre: CGPoint(x: 239, y: 351)),
        Fixture(name: "uitest_clear_page_turned270", media: CGRect(x: 0, y: 0, width: 612, height: 792),
                crop: CGRect(x: 22, y: 48, width: 552, height: 696), rotation: 270,
                displayed: CGSize(width: 696, height: 552),
                clearBlock: CGRect(x: 198, y: 176, width: 300, height: 200), wordCentre: CGPoint(x: 432, y: 205)),
    ]

    static let word = "Wrenlowe"

    static func url(_ name: String) -> URL {
        URL(fileURLWithPath: "\(#filePath)")
            .deletingLastPathComponent()   // Tests/ResectaAppTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // the repository
            .appendingPathComponent("UITestFixtures/\(name).pdf")
    }

    @Test("Each clear-page fixture is the page its screen tests take it for", arguments: fixtures)
    func fixtureIsAsStated(_ f: Fixture) throws {
        let document = try #require(PDFDocument(url: Self.url(f.name)), "\(f.name) opens")
        #expect(document.pageCount == 1)
        let page = try #require(document.page(at: 0))
        #expect(page.bounds(for: .mediaBox) == f.media)
        #expect(page.bounds(for: .cropBox) == f.crop)
        #expect(page.rotation == f.rotation)
        let shown = f.displayedRect(f.crop)
        #expect(shown.size == f.displayed && shown.origin == .zero)

        // The one word: one match, centred where stated.
        let matches = document.findString(Self.word, withOptions: [])
        #expect(matches.count == 1, "\(matches.count) matches")
        let match = try #require(matches.first)
        let box = f.displayedRect(match.bounds(for: page))
        #expect(abs(box.midX - f.wordCentre.x) <= 2 && abs(box.midY - f.wordCentre.y) <= 2,
                "the word's centre as displayed is \(box.midX), \(box.midY)")
        // Its width along the line, which the screen test reads the scale by:
        // Helvetica's advances for the word at 12 pt.
        #expect(abs(box.width - 53.34) <= 0.5, "the word's box is \(box.width) wide as displayed")

        // Every other letter: outside the clear block, and clear of the left
        // and top edges as displayed.
        let text = try #require(page.string) as NSString
        var inBlock = ""
        var letters = 0
        for i in 0..<text.length {
            let character = text.substring(with: NSRange(location: i, length: 1))
            guard !character.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            // A one-letter selection's bounds, in the stored page's space.
            // (`characterBounds(at:)` is not: on these pages it runs an index
            // off the string, and on a turned page it comes back turned.)
            guard let r = page.selection(for: NSRange(location: i, length: 1))?.bounds(for: page),
                  !r.isNull, !r.isEmpty else { continue }
            letters += 1
            let d = f.displayedRect(r)
            if f.clearBlock.contains(CGPoint(x: d.midX, y: d.midY)) { inBlock += character }
            #expect(d.minX >= 16 && d.maxY <= f.displayed.height - 16,
                    "'\(character)' at \(d) lies within 16 pt of the left or top edge")
        }
        #expect(inBlock == Self.word, "the clear block holds \"\(inBlock)\"")
        #expect(letters > 60, "the page has a text layer around the block (\(letters) letters)")
    }

    // MARK: - Two pages of different sizes

    static let mixed = "uitest_clear_pages_mixed"

    static func near(_ a: CGRect, _ b: CGRect, within: CGFloat = 0.001) -> Bool {
        abs(a.minX - b.minX) <= within && abs(a.minY - b.minY) <= within
            && abs(a.width - b.width) <= within && abs(a.height - b.height) <= within
    }

    /// A rectangle on `page`'s stored page, as displayed, y up from its bottom-left.
    static func shown(_ r: CGRect, on page: PDFPage) -> CGRect {
        let crop = page.bounds(for: .cropBox)
        switch page.rotation {
        case 90: return CGRect(x: r.minY - crop.minY, y: crop.maxX - r.maxX, width: r.height, height: r.width)
        case 270: return CGRect(x: crop.maxY - r.maxY, y: r.minX - crop.minX, width: r.height, height: r.width)
        default: return r.offsetBy(dx: -crop.minX, dy: -crop.minY)
        }
    }

    @Test("The two-page fixture holds its pair, its wrap and its marks, and nothing else in its blocks")
    func mixedPagesAreAsStated() async throws {
        let document = try #require(PDFDocument(url: Self.url(Self.mixed)), "the two-page fixture opens")
        try #require(document.pageCount == 2, "\(document.pageCount) pages")
        let first = try #require(document.page(at: 0)), second = try #require(document.page(at: 1))
        let letter = CGRect(x: 0, y: 0, width: 612, height: 792)
        #expect(first.bounds(for: .mediaBox) == letter && first.bounds(for: .cropBox) == letter)
        #expect(second.bounds(for: .mediaBox) == letter)
        #expect(Self.near(second.bounds(for: .cropBox), CGRect(x: 40.2, y: 31.6, width: 500.3, height: 700.7)),
                "the second page's crop box is \(second.bounds(for: .cropBox))")
        #expect(first.rotation == 0 && second.rotation == 0)

        // The pair: two matches on one line, centred at 562, a space apart.
        let pair = document.findString("Quillon", withOptions: []).map { Self.shown($0.bounds(for: first), on: first) }
            .sorted { $0.minX < $1.minX }
        #expect(pair.count == 2, "\(pair.count) matches for the pair")
        if pair.count == 2 {
            #expect(abs(pair[0].midY - pair[1].midY) < 0.5 && abs(pair[0].midY - 562) <= 2,
                    "the pair stands at \(pair[0]) and \(pair[1])")
            #expect(pair[1].minX > pair[0].maxX, "the two words touch")
        }
        // The marks: each once in the whole file.
        for mark in ["!", "#"] {
            #expect(document.findString(mark, withOptions: .literal).count == 1, "\(mark) is not found once")
        }

        // The wrap: the app's own searcher matches it once, with a box on each line.
        var found: [SearchResult] = []
        for await result in DocumentSearcher().search(SendablePDFDocument(document),
                                                      mode: .text("Brindle Oakhurst", options: SearchOptions()),
                                                      progress: { _, _ in }) {
            found.append(result)
        }
        let boxes = found.map { r in
            CGRect(x: r.normalizedRect.minX * 612, y: r.normalizedRect.minY * 792,
                   width: r.normalizedRect.width * 612, height: r.normalizedRect.height * 792)
        }
        let described = zip(found, boxes).map { "page \($0.pageIndex) \($1) occurrence \($0.occurrenceID?.uuidString ?? "none")" }
        #expect(found.allSatisfy { $0.pageIndex == 0 }, "the wrap is found off its page: \(described)")
        #expect(Set(found.map(\.occurrenceID)).count == 1, "the wrap is not found once: \(described)")
        #expect(boxes.count == 2 && boxes.contains { abs($0.midY - 482) <= 2 && abs($0.minX - 396) <= 2 }
                    && boxes.contains { abs($0.midY - 467.6) <= 2 && abs($0.minX - 150) <= 2 },
                "the wrap's boxes are not one on each line: \(described)")

        // Every letter: clear of the left and top edges as displayed; the first
        // page's block holds only its four things, the second's nothing.
        let blocks = [CGRect(x: 96, y: 172, width: 420, height: 440), CGRect(x: 290, y: 440.7, width: 200, height: 200)]
        let held = ["QuillonQuillonBrindleOakhurst!#", ""]
        for (index, page) in [first, second].enumerated() {
            let height = page.bounds(for: .cropBox).height
            let text = try #require(page.string) as NSString
            var inBlock = ""
            for i in 0..<text.length {
                let character = text.substring(with: NSRange(location: i, length: 1))
                guard !character.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      let r = page.selection(for: NSRange(location: i, length: 1))?.bounds(for: page),
                      !r.isNull, !r.isEmpty else { continue }
                let d = Self.shown(r, on: page)
                if blocks[index].contains(CGPoint(x: d.midX, y: d.midY)) { inBlock += character }
                #expect(d.minX >= 16 && d.maxY <= height - 16,
                        "page \(index + 1): '\(character)' at \(d) lies within 16 pt of the left or top edge")
            }
            #expect(String(inBlock.sorted()) == String(held[index].sorted()),
                    "page \(index + 1)'s clear block holds \"\(inBlock)\"")
        }
    }

    // MARK: - The boxes the screen test carries

    /// A rectangle as the screen test's source writes it: points of the page
    /// as displayed, from its bottom-left, to a thousandth.
    static func literal(_ r: CGRect) -> String {
        func number(_ v: CGFloat) -> String {
            var text = String(format: "%.3f", Double(v))
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
            return text
        }
        return "CGRect(x: \(number(r.minX)), y: \(number(r.minY)), width: \(number(r.width)), height: \(number(r.height)))"
    }

    static let screenTest = URL(fileURLWithPath: "\(#filePath)")
        .deletingLastPathComponent()   // Tests/ResectaAppTests
        .deletingLastPathComponent()   // Tests
        .appendingPathComponent("ResectaAppUITests/CanvasSeenIsStoredUITests.swift")

    /// The screen test reads where each word and mark is, and where each line
    /// of text is on every page (the ink a case allows outside its fills), from
    /// literals; they are PDFKit's own boxes, so the two cannot drift.
    @Test("The screen test carries every word's, mark's and line's box as PDFKit reports it")
    func theScreenTestCarriesTheRecordedBoxes() throws {
        let source = try String(contentsOf: Self.screenTest, encoding: .utf8)
        var missing: [String] = []
        for name in Self.fixtures.map(\.name) + [Self.mixed] {
            let document = try #require(PDFDocument(url: Self.url(name)), "\(name) opens")
            for index in 0..<document.pageCount {
                let page = try #require(document.page(at: index))
                let lines = page.selection(for: page.bounds(for: .cropBox))?.selectionsByLine() ?? []
                #expect(!lines.isEmpty, "\(name) page \(index + 1) has no lines")
                for line in lines {
                    let text = Self.literal(Self.shown(line.bounds(for: page), on: page))
                    if !source.contains(text) { missing.append("\(name) page \(index + 1), a line: \(text)") }
                }
            }
            for word in [Self.word, "Quillon", "Brindle", "Oakhurst", "!", "#"] {
                for match in document.findString(word, withOptions: .literal) {
                    for page in match.pages {
                        let text = Self.literal(Self.shown(match.bounds(for: page), on: page))
                        if !source.contains(text) { missing.append("\(name), \(word): \(text)") }
                    }
                }
            }
        }
        #expect(missing.isEmpty, "the screen test does not carry: \(missing.joined(separator: "; "))")
    }
}
