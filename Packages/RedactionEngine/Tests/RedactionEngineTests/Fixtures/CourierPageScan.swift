import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

/// A page of lines in a fixed-width font, so that the place of every
/// character is known: typed, scanned (its recognised lines seeded), or typed
/// with a picture beside it, where recognition reads lines of its own over
/// the typed ones. A whole Scan reads it, and `open` gives what that Scan
/// should have covered and did not.
struct CourierPageScan: Sendable, CustomTestStringConvertible {
    /// The typed lines; empty on a scanned page.
    var typed: [String] = []
    /// What recognition reads, line for line over the typed ones, then on;
    /// empty on a page with no picture.
    var read: [String] = []
    /// What iOS 27's fast recognition reads of the same lines; nil for none.
    var fast: [String]?
    /// How many characters in from the margin each line starts; none for a
    /// line past the end.
    var indents: [Int] = []
    var categories = Set(PIICategory.allCases)
    var alwaysFlag: [String] = []
    var alwaysFlagPatterns: [String] = []

    var testDescription: String {
        [typed.isEmpty ? nil : "typed " + typed.joined(separator: " / "),
         read.isEmpty ? nil : "read " + read.joined(separator: " / "),
         fast.map { "fast " + $0.joined(separator: " / ") }].compactMap { $0 }.joined(separator: " | ")
    }

    // MARK: - The page

    private static let width = 612.0, height = 792.0

    /// Characters `from..<from + count` of a line, as a share of the page.
    private func box(_ line: Int, _ from: Int, _ count: Int) -> CGRect {
        CGRect(x: (40 + 6 * Double(indent(line) + from)) / Self.width, y: (737.5 - 22 * Double(line)) / Self.height,
               width: 6 * Double(max(count, 1)) / Self.width, height: 10.5 / Self.height)
    }

    private func indent(_ line: Int) -> Int { line < indents.count ? indents[line] : 0 }

    private func recognised(_ lines: [String]) -> [OCREngine.TextLine] {
        lines.enumerated().filter { !$1.isEmpty }
            .map { OCREngine.TextLine(text: $1, normalizedRect: box($0, 0, $1.utf16.count), confidence: 0.9) }
    }

    func document() -> PDFDocument? {
        let data = NSMutableData()
        var page = CGRect(x: 0, y: 0, width: Self.width, height: Self.height)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &page, nil),
              let pixels = CGContext(data: nil, width: 600, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        pixels.setFillColor(gray: 0.95, alpha: 1)
        pixels.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
        guard let picture = pixels.makeImage() else { return nil }
        context.beginPDFPage(nil)
        if !read.isEmpty { context.draw(picture, in: typed.isEmpty ? page : CGRect(x: 30, y: 20, width: 550, height: 300)) }
        let font = CTFontCreateWithName("Courier" as CFString, 10, nil)
        for (index, line) in typed.enumerated() {
            context.textPosition = CGPoint(x: 40 + 6 * Double(indent(index)), y: 740 - 22 * Double(index))
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(
                string: line, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])), context)
        }
        context.endPDFPage()
        context.closePDF()
        return PDFDocument(data: data as Data)
    }

    // MARK: - The Scan

    static let settings: [SettingsPreset] = [.aggressive, .balanced, .conservative]

    /// Whether the Scan runs where version 1.4.0 lists some of these pages
    /// otherwise than on macOS: the iOS 26 simulator, measured on iOS 26.4.1
    /// with both versions on the same pages. A test that differs there names
    /// what is listed. iOS 27 was not measured on these pages and keeps the
    /// expectations of macOS.
    static var listsAsOnIOS26: Bool {
        #if targetEnvironment(simulator)
        if #available(iOS 27, *) { return false }
        return true
        #else
        return false
        #endif
    }
    private static let cutoffs = PresetThresholdBundle.loadFromEngineBundle()
    private static let detector = PIIDetector.loadWithDiagnostics().detector
    private static let context = ContextScorerWeights.loadFromEngineBundle()

    /// What a whole Scan of the page lists, in its order.
    func rows(at setting: SettingsPreset) async throws -> [SearchResult] {
        let searcher = DocumentSearcher()
        await searcher.setThresholdVector(Self.cutoffs.presets[setting])
        if !(alwaysFlag + alwaysFlagPatterns).isEmpty {
            await searcher.setUserTerms(UserTermsIndex(matcher: UserTermMatcher.compile(
                alwaysFlag: alwaysFlagPatterns.map { UserTerm(pattern: $0, isRegex: true) }
                    + alwaysFlag.map { UserTerm(pattern: $0, isRegex: false) }, neverFlag: [])))
        }
        if !read.isEmpty { await searcher._testSeedOCRLines(recognised(read), forPageIndex: 0) }
        if let fast { await searcher._testSeedOCRFastLines(recognised(fast), forPageIndex: 0) }
        guard let document = document() else { throw Failure.noPage }
        var rows: [SearchResult] = []
        for await row in searcher.search(SendablePDFDocument(document), mode: .piiScan(categories: categories, options: SearchOptions(includeOCR: true)),
                                         progress: { _, _ in }) { rows.append(row) }
        return rows
    }

    enum Failure: Error { case noPage, textNotReadAsDrawn }

    /// A row as the tests name it: "typed" or "read", its kind, its text.
    static func name(_ row: SearchResult) -> String {
        var isRead = false
        if case .ocr = row.source { isRead = true }
        return "\(isRead ? "read" : "typed") \(row.term): \(row.matchedText.replacingOccurrences(of: "\n", with: " / "))"
    }

    /// Whether the boxes of `rows` cover the middle of every letter and digit
    /// of `words` where they first stand on a line.
    func covers(_ words: String, onLine line: Int, of lines: [String], by rows: [SearchResult]) -> Bool {
        let place = (lines[line] as NSString).range(of: words)
        return place.location != NSNotFound
            && uncovered(line, Array(place.location..<NSMaxRange(place)), of: lines, by: rows).isEmpty
    }

    private func uncovered(_ line: Int, _ places: [Int], of lines: [String], by rows: [SearchResult]) -> String {
        let text = lines[line] as NSString
        return places.filter { place in
            let box = box(line, place, 1)
            return !rows.contains { $0.hasBox && $0.normalizedRect.contains(CGPoint(x: box.midX, y: box.midY)) }
        }.map { text.substring(with: NSRange(location: $0, length: 1)) }.joined().filter { $0.isLetter || $0.isNumber }
    }

    // MARK: - What the Scan should cover

    /// Every match of the page, on the typed text and on each reading, that
    /// clears the setting's cutoff by itself and has a letter or digit in no
    /// box of `rows`: the match, and those letters and digits. `matches`
    /// counts those asked about. An assembled address taken with lines above
    /// its own clears it at the score 1.4.0 gave it, as it is listed; at its
    /// own score the block of its own lines is (`Assembled.listedBeside`).
    func open(_ rows: [SearchResult], at setting: SettingsPreset) async throws -> (names: [String], matches: Int) {
        let vector = Self.cutoffs.presets[setting]!, normalizer = OCRTextNormalizer()
        var readings: [(text: String, lines: [String])] = []
        if !typed.isEmpty { readings.append((document()?.page(at: 0)?.string ?? "", typed)) }
        for reading in read.isEmpty ? [] : [read, read.map(normalizer.normalize)] + (fast.map { [$0.map(normalizer.normalize)] } ?? []) {
            readings.append((reading.joined(separator: "\n") + "\n", reading))
        }
        var names: [String] = [], matches = 0
        for (text, lines) in readings {
            guard let places = Self.places(of: text, in: lines) else { throw Failure.textNotReadAsDrawn }
            func ask(_ name: String, _ held: [(line: Int, place: Int)]) {
                matches += 1
                let left = Dictionary(grouping: held, by: \.line).sorted { $0.key < $1.key }
                    .map { uncovered($0.key, $0.value.map(\.place), of: lines, by: rows) }.joined()
                if !left.isEmpty { names.append("\(name): \(left)") }
            }
            for match in await Self.detector.detect(in: text, categories: categories) where match.range.length > 0 {
                let (scored, rest) = [match].partitionedByScoredFamily()
                guard !rest.applyingCountingDrops(thresholdVector: vector).survivors.isEmpty
                    || !DocumentSearcher.composedSurvivors(scored, pageText: text, thresholdVector: vector,
                                                           calibratedScorer: CalibratedScorer(), contextScorer: Self.context).isEmpty else { continue }
                ask("\(match.kind) \(match.text)", (match.range.location..<NSMaxRange(match.range)).compactMap { places[$0] })
            }
            guard categories.contains(.address), let cutoff = vector.threshold(for: .address) else { continue }
            let printed = lines.indices.filter { !lines[$0].isEmpty }
            for address in AddressSpatialAssembler().assemble(lines: recognised(lines))
            where (address.listedBeside ? address.confidence : address.confidenceBefore ?? 0) >= cutoff {
                ask("address \(address.text)", address.lineIndexes.map { printed[$0] }
                    .flatMap { line in (0..<lines[line].utf16.count).map { (line, $0) } })
            }
        }
        return (names, matches)
    }

    /// Each character of `text` (by UTF-16 offset) with its drawn line and
    /// its place in it, by the line's characters: PDFKit can list a line that
    /// is set in before the one above it. Nil where the two do not agree.
    private static func places(of text: String, in lines: [String]) -> [Int: (line: Int, place: Int)]? {
        func printed(_ line: String) -> [(offset: Int, unit: UInt16)] {
            line.utf16.enumerated().filter { $0.element != 0x20 && $0.element != 0xA0 }.map { ($0.offset, $0.element) }
        }
        let drawn = lines.map(printed)
        var left = lines.indices.filter { !drawn[$0].isEmpty }
        var places: [Int: (line: Int, place: Int)] = [:], start = 0
        for part in text.utf16.split(omittingEmptySubsequences: false, whereSeparator: { $0 == 0x0A || $0 == 0x0D }) {
            let own = printed(String(part) ?? "")
            defer { start += part.count + 1 }
            if own.isEmpty { continue }
            guard let index = left.firstIndex(where: { drawn[$0].map(\.unit) == own.map(\.unit) }) else { return nil }
            let line = left.remove(at: index)
            for (character, place) in zip(own, drawn[line]) { places[start + character.offset] = (line, place.offset) }
        }
        return left.isEmpty ? places : nil
    }
}
