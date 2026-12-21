import CoreGraphics
import Foundation

// A line the page holds more than once (`DocumentSearcher+InkFitAlignment.swift`):
// a name under two headings side by side, or on rows one above the other. Its
// hidden copies agree equally well with each printed one, so the letters alone
// cannot say which print is whose, and neither can distance: a hidden layer can
// sit most of a row above or below its print. The copies are therefore matched
// in reading order, the k-th hidden one to the k-th read one, and only where
// the two orders have the same shape. Anywhere else nothing is placed, and the
// fit paints its wide fallback box.

/// A page's hidden text by line and word, with the places of its copies kept
/// as they are asked for: one per page read, so a page of many equal lines
/// asks PDFKit for each place once.
final class InkLayerText: @unchecked Sendable {
    struct Word: Sendable {
        /// The word as the alignment compares it, never empty.
        let key: String
        /// Its first and last character's index in the page text.
        let start: Int
        let end: Int
    }

    let lines: [(range: NSRange, words: [Word])]
    private let lock = NSLock()
    private var places: [Int: CGRect?] = [:]
    private var found: [Int: DocumentSearcher.InkLineCopies] = [:]

    init(_ pageText: NSString) {
        var lines: [(range: NSRange, words: [Word])] = []
        var location = 0
        while location < pageText.length {
            let range = pageText.lineRange(for: NSRange(location: location, length: 0))
            defer { location = max(NSMaxRange(range), location + 1) }
            let line = pageText.substring(with: range)
            let words = line.split(whereSeparator: \.isWhitespace).compactMap { word -> Word? in
                let key = DocumentSearcher.alignmentKey(word)
                guard !key.isEmpty else { return nil }
                let at = NSRange(word.startIndex..<word.endIndex, in: line)
                return Word(key: key, start: range.location + at.location, end: range.location + NSMaxRange(at) - 1)
            }
            if !words.isEmpty { lines.append((range, words)) }
        }
        self.lines = lines
    }

    /// Where `text` stands in the hidden text as whole words of one line.
    func copies(of text: String) -> [Word] {
        lines.flatMap { line in
            DocumentSearcher.runs(of: text, in: line.words.map(\.key)).map {
                Word(key: text, start: line.words[$0.lowerBound].start, end: line.words[$0.upperBound].end)
            }
        }
    }

    /// The place of `word` (reading frame), from its first and last
    /// character's boxes; nil when the layer gives neither.
    func place(of word: Word, layerBox: (Int) -> CGRect?) -> CGRect? {
        func box(_ index: Int) -> CGRect? {
            if let known = lock.withLock({ places[index] }) { return known }
            let read = layerBox(index)
            lock.withLock { places[index] = .some(read) }
            return read
        }
        guard let first = box(word.start) else { return box(word.end) }
        return box(word.end).map { first.union($0) } ?? first
    }

    func known(at start: Int) -> DocumentSearcher.InkLineCopies? { lock.withLock { found[start] } }
    func keep(_ copies: [Int: DocumentSearcher.InkLineCopies]) { lock.withLock { found.merge(copies) { _, new in new } } }
}

/// The hidden texts of the most recent pages, by the key of the read their
/// copies are matched to (`inkFitReadKey`).
final class InkLayerTextCache: @unchecked Sendable {
    static let shared = InkLayerTextCache()
    static let capacity = 64
    private let lock = NSLock()
    private var texts: [Int: InkLayerText] = [:]
    private var order: [Int] = []

    func text(for key: Int, pageText: String) -> InkLayerText {
        if let known = lock.withLock({ texts[key] }) { return known }
        let made = InkLayerText(pageText as NSString)
        return lock.withLock {
            if let known = texts[key] { return known }
            texts[key] = made
            order.append(key)
            while order.count > Self.capacity { texts.removeValue(forKey: order.removeFirst()) }
            return made
        }
    }
}

extension DocumentSearcher {
    /// The read words a hidden line may be placed on.
    enum InkLineCopies: Sendable {
        /// The hidden text holds the line once, and no two prints of it stand
        /// around its place: the read words near its box.
        case once
        /// It holds it more than once: the read words of this one's own print.
        case own([InkToken])
        /// This one stands apart from the others: placed as a line the page
        /// holds once, on the read words that are not another copy's.
        case apart([InkToken])
        /// Which print is this one's cannot be told: nothing is placed.
        case unsure
    }

    /// The stretches of `keys` that joined read `text`, none sharing a key.
    nonisolated static func runs(of text: String, in keys: [String]) -> [ClosedRange<Int>] {
        var found: [ClosedRange<Int>] = []
        var first = 0
        while first < keys.count {
            var rest = Substring(text), last = first
            while last < keys.count, !rest.isEmpty, rest.hasPrefix(keys[last]) {
                rest = rest.dropFirst(keys[last].count)
                last += 1
            }
            if rest.isEmpty, last > first { found.append(first...(last - 1)); first = last } else { first += 1 }
        }
        return found
    }

    /// Which print the hidden line at `lineRange` belongs to. Its group is
    /// every copy of the line, hidden or read, joined to it by steps no longer
    /// than twice the drift bound: the whole group is counted, never only what
    /// is near the box, because a layer set low has other rows near a box than
    /// its print has. A hidden copy whose place is not known counts as in the
    /// group, in the page text's order.
    nonisolated static func lineCopies(at lineRange: NSRange, layer: InkLayerText, tokens: [InkToken],
                                       layerBox: (Int) -> CGRect?) -> InkLineCopies {
        guard let words = layer.lines.first(where: { $0.range == lineRange })?.words, let start = words.first?.start
        else { return .once }
        if let known = layer.known(at: start) { return known }
        let text = words.map(\.key).joined()
        let hidden = layer.copies(of: text)
        let read = readRows(near: .infinite, tokens: tokens).flatMap { row in
            runs(of: text, in: row.map(\.key)).map { Array(row[$0]) }
        }
        guard hidden.count > 1 || read.count > 1, let mine = hidden.firstIndex(where: { $0.start == start }) else {
            layer.keep([start: .once])
            return .once
        }
        let prints = read.map { copy in copy.dropFirst().reduce(copy[0].rect) { $0.union($1.rect) } }
        let places = hidden.map { layer.place(of: $0, layerBox: layerBox) }
        let known = places.compactMap { $0 }
        guard known.count == places.count else {
            // The page text's order says which is which only along one row or
            // down one column.
            let order = readingOrder(prints, rowHeight: prints.map(\.height).max() ?? 0)
            let oneColumn = (prints.map(\.minX).max() ?? 0) < (prints.map(\.maxX).min() ?? 0)
            guard order.rows.count == 1 || oneColumn, read.count == hidden.count else { return .unsure }
            return .own(read[order.places[mine]])
        }

        let own = known[mine]
        let wide = wideCharacters(before: NSRange(location: 0, length: (text as NSString).length), in: text)
        let bound = driftBound(around: own, wideBefore: wide, fromLineStart: own.width)
        let group = chained(from: mine, known + prints, along: 2 * (own.minX - bound.minX), across: 2 * (own.minY - bound.minY))
        let inLayer = group.filter { $0 < known.count }, onPage = group.filter { $0 >= known.count }.map { $0 - known.count }
        if inLayer.count == 1, onPage.count < 2 {
            guard hidden.count > 1 else {
                layer.keep([start: .once])
                return .once
            }
            let apart = InkLineCopies.apart(notOfOthers(
                tokens.filter { $0.rect.maxY > bound.minY && $0.rect.minY < bound.maxY }, within: bound,
                prints: prints.indices.filter { !onPage.contains($0) }.map { prints[$0] },
                bounds: known.indices.filter { $0 != mine }.map { driftBound(around: known[$0], wideBefore: wide, fromLineStart: known[$0].width) }))
            layer.keep([start: apart])
            return apart
        }
        let layerOrder = readingOrder(inLayer.map { known[$0] }, rowHeight: own.height)
        let readOrder = readingOrder(onPage.map { prints[$0] }, rowHeight: own.height)
        let agree = layerOrder.rows == readOrder.rows
        var copies: [Int: InkLineCopies] = [:]
        for (k, member) in layerOrder.places.enumerated() {
            copies[hidden[inLayer[member]].start] = agree ? .own(read[onPage[readOrder.places[k]]]) : .unsure
        }
        layer.keep(copies)
        return copies[start] ?? .unsure
    }

    /// `tokens` less those of a repeated line's other copies: the ones in
    /// their `prints`, and the ones in their drift `bounds` that lie outside
    /// this copy's (`own`), where a copy was misread. A word near no other
    /// copy stays, however far off: a layer can drift past its bound, and a
    /// line that stands alone is still told by its letters.
    nonisolated static func notOfOthers(_ tokens: [InkToken], within own: CGRect, prints: [CGRect], bounds: [CGRect]) -> [InkToken] {
        tokens.filter { token in
            !prints.contains { $0.insetBy(dx: -0.01, dy: -0.01).contains(token.rect) }
                && (token.rect.intersects(own) || !bounds.contains { $0.intersects(token.rect) })
        }
    }

    /// The members of `rects` joined to the one at `first` by steps no longer
    /// than `along` and `across`, edge to edge, in the order of `rects`.
    nonisolated static func chained(from first: Int, _ rects: [CGRect], along: CGFloat, across: CGFloat) -> [Int] {
        var inside = [Bool](repeating: false, count: rects.count)
        inside[first] = true
        var ends = [first]
        while let end = ends.popLast() {
            let near = rects[end].insetBy(dx: -along, dy: -across)
            for i in rects.indices where !inside[i] && near.intersects(rects[i]) {
                inside[i] = true
                ends.append(i)
            }
        }
        return rects.indices.filter { inside[$0] }
    }

    /// `rects` in reading order (rows from the top, each from the left), and
    /// how many each row holds. Centres within half of `rowHeight` of a row's
    /// first are on that row.
    nonisolated static func readingOrder(_ rects: [CGRect], rowHeight: CGFloat) -> (places: [Int], rows: [Int]) {
        var rows: [[Int]] = []
        for i in rects.indices.sorted(by: { rects[$0].midY > rects[$1].midY }) {
            if let row = rows.last, rects[row[0]].midY - rects[i].midY <= 0.5 * rowHeight {
                rows[rows.count - 1].append(i)
            } else {
                rows.append([i])
            }
        }
        return (rows.flatMap { $0.sorted { rects[$0].minX < rects[$1].minX } }, rows.map(\.count))
    }

    /// Whether the hidden text around `box` holds `word` more often than it
    /// was read there: a copy was misread, and the read one near the box can
    /// be another copy's. Counted over the word's whole group, as a line's
    /// copies are. A word of more than three letters is counted inside longer
    /// ones too, as `tokenBox` places it.
    nonisolated static func heldMoreThanRead(_ word: String, near box: CGRect, tokens: [InkToken], layer: InkLayerText,
                                             layerBox: (Int) -> CGRect?) -> Bool {
        func holds(_ key: String) -> Bool { word.count > 3 ? key.contains(word) : key == word }
        let hidden = layer.lines.flatMap(\.words).filter { holds($0.key) }
        guard hidden.count > 1 else { return false }
        let known = hidden.compactMap { layer.place(of: $0, layerBox: layerBox) }
        let bound = driftBound(around: box)
        let group = chained(from: 0, [box] + known + tokens.filter { holds($0.key) }.map(\.rect),
                            along: 2 * (box.minX - bound.minX), across: 2 * (box.minY - bound.minY))
        let read = group.filter { $0 > known.count }.count
        return group.count - 1 - read + (hidden.count - known.count) > read
    }
}
