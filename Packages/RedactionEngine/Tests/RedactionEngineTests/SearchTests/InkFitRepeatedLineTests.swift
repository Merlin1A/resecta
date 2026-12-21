import Foundation
import Testing
@testable import RedactionEngine

/// The ink fit on a scan whose hidden text holds one line twice: a name under
/// two headings side by side, or on neighbouring rows. Each match's box starts
/// on its own copy's place in the hidden text, and the fit moves it onto the
/// print. It must stay with its own copy, or place nothing, in which case the
/// caller takes the wide fallback box: a box on the other copy leaves this one
/// uncovered.
@Suite("Ink fit: a line the page prints twice")
struct InkFitRepeatedLineTests {

    typealias Token = DocumentSearcher.InkToken

    static let name = "Maria Jensen"
    static let left: CGFloat = 72
    static let right: CGFloat = 330

    /// The ranges of each copy of `text` in `pageText`, in order.
    private func copies(of text: String, in pageText: NSString) -> [NSRange] {
        var found: [NSRange] = []
        var from = 0
        while from < pageText.length {
            let next = pageText.range(of: text, range: NSRange(location: from, length: pageText.length - from))
            guard next.location != NSNotFound else { break }
            found.append(next)
            from = NSMaxRange(next)
        }
        return found
    }

    /// Read tokens for one printed line, 5 pt a character.
    private func read(_ text: String, x: CGFloat, y: CGFloat, line: Int) -> [Token] {
        InkFitOrdinalTests.row(text.components(separatedBy: " "), x: x, y: y, line: line)
    }

    private func box(_ text: String, x: CGFloat, y: CGFloat) -> CGRect {
        CGRect(x: x, y: y, width: CGFloat(text.count) * 5, height: 10)
    }

    enum Reading: CaseIterable, Sendable { case asOneLine, asTwoLines }

    @Test("Two columns print the same line at one height: each copy's match is placed on its own copy",
          arguments: Reading.allCases, [0, 1])
    func twoColumns(reading: Reading, copy: Int) throws {
        let pageText = "\(Self.name)\n\(Self.name)\n" as NSString
        let tokens = read(Self.name, x: Self.left, y: 600, line: 0)
            + read(Self.name, x: Self.right, y: 600, line: reading == .asOneLine ? 0 : 1)
        let range = try #require(copies(of: Self.name, in: pageText).dropFirst(copy).first)
        let own = box(Self.name, x: copy == 0 ? Self.left : Self.right, y: 600)
        var model: DocumentSearcher.InkLineModel?
        let placed = DocumentSearcher.alignedBox(range: range, pageText: pageText, near: own, tokens: tokens, model: &model)
        #expect(placed.map { abs($0.rect.midX - own.midX) < 5 } ?? true,
                "copy \(copy + 1) is printed at \(own), its box was placed at \(String(describing: placed?.rect))")
    }

    @Test("Two columns, one copy misread by a letter: neither match is placed on the other copy",
          arguments: [0, 1], [0, 1])
    func twoColumnsOneMisread(misread: Int, copy: Int) throws {
        let pageText = "\(Self.name)\n\(Self.name)\n" as NSString
        let tokens = read(misread == 0 ? "Varia Jensen" : Self.name, x: Self.left, y: 600, line: 0)
            + read(misread == 1 ? "Varia Jensen" : Self.name, x: Self.right, y: 600, line: 1)
        let range = try #require(copies(of: Self.name, in: pageText).dropFirst(copy).first)
        let own = box(Self.name, x: copy == 0 ? Self.left : Self.right, y: 600)
        var model: DocumentSearcher.InkLineModel?
        let placed = DocumentSearcher.alignedBox(range: range, pageText: pageText, near: own, tokens: tokens, model: &model)
        #expect(placed.map { abs($0.rect.midX - own.midX) < 5 } ?? true,
                "copy \(copy + 1) is printed at \(own), its box was placed at \(String(describing: placed?.rect))")
    }

    /// How far the hidden text sits above its print (below it where
    /// negative). 7 points below is about the most measured on real pages.
    static let shifts: [CGFloat] = [-7, -3, 2, 3]

    @Test("Three rows print the same line at single spacing: each copy's match is placed on its own row",
          arguments: shifts, [0, 1, 2])
    func neighbouringRows(shift: CGFloat, copy: Int) throws {
        let pageText = "\(Self.name)\n\(Self.name)\n\(Self.name)\n" as NSString
        let rows: [CGFloat] = [612, 612 - 12.65, 612 - 2 * 12.65]
        let tokens = rows.enumerated().flatMap { read(Self.name, x: Self.left, y: $1, line: $0) }
        let range = try #require(copies(of: Self.name, in: pageText).dropFirst(copy).first)
        let own = box(Self.name, x: Self.left, y: rows[copy])
        // The hidden text's box is a line tall, the read word's a capital.
        let hidden = CGRect(x: own.minX, y: own.midY + shift - 12.65 / 2, width: own.width, height: 12.65)
        var model: DocumentSearcher.InkLineModel?
        let placed = DocumentSearcher.alignedBox(range: range, pageText: pageText, near: hidden, tokens: tokens, model: &model)
        #expect(placed.map { abs($0.rect.midY - own.midY) < 4 } ?? true,
                "copy \(copy + 1) is printed at \(own), its box was placed at \(String(describing: placed?.rect))")
    }

    @Test("The control: two columns with different lines are each placed on their own print", arguments: [0, 1])
    func differentLines(copy: Int) throws {
        let lines = ["Maria Jensen", "Erik Hartwell"]
        let pageText = "\(lines[0])\n\(lines[1])\n" as NSString
        let tokens = read(lines[0], x: Self.left, y: 600, line: 0) + read(lines[1], x: Self.right, y: 600, line: 0)
        let own = box(lines[copy], x: copy == 0 ? Self.left : Self.right, y: 600)
        var model: DocumentSearcher.InkLineModel?
        let placed = try #require(DocumentSearcher.alignedBox(
            range: pageText.range(of: lines[copy]), pageText: pageText, near: own, tokens: tokens, model: &model))
        #expect(abs(placed.rect.midX - own.midX) < 5, "printed at \(own), placed at \(placed.rect)")
    }
}
