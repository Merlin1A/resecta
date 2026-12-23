import Testing
import Foundation
@testable import RedactionEngine

// A piece of a covered term counts only beside a box, so where the boxes stand
// is asked first and the text is folded only for the lines that have one. The
// two rules as they were written before, text first, stand here as the ruler:
// both orders must read the same letters for every line, term and place.
//
// Privacy rule (audit-lint M-1): locate/match/cover vocabulary.

@Suite("OCR Check — a piece beside a box: the place asked first answers as the text asked first")
struct Layer2FragmentPlaceFirstTests {

    private typealias Engine = VerificationEngine

    /// The text-first order, word for word but for the names.
    private enum TextFirst {
        static func besideRegion(
            text: String, box: CGRect, term: SensitiveTerm, pageRegions: [RedactionRegion]
        ) -> [[Character]] {
            let normalizedLine = TextNormalizer.normalize(text).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            let line = Engine.fragmentFold(normalizedLine)
            let whole = Engine.fragmentFold(term.text)
            guard whole.count >= 2, !line.isEmpty else { return [] }
            let longest = min(line.count, whole.count - 1)
            guard longest >= 1 else { return [] }
            let words = normalizedLine.split(whereSeparator: { $0.isWhitespace }).map { Engine.fragmentFold(String($0)) }.filter { !$0.isEmpty }
            let lastWord = words.last ?? []
            let firstWord = words.first ?? []
            // The length of the fragment at each end of the line; 0 for none.
            var prefixLength = 0
            var suffixLength = 0
            for length in stride(from: longest, through: 1, by: -1) {
                let prefix = whole.prefix(length)
                let suffix = whole.suffix(length)
                if prefixLength == 0, line.suffix(length).elementsEqual(prefix),
                   length >= Engine.fragmentMinimumLength || lastWord.elementsEqual(prefix) {
                    prefixLength = length
                }
                if suffixLength == 0, line.prefix(length).elementsEqual(suffix),
                   length >= Engine.fragmentMinimumLength || firstWord.elementsEqual(suffix) {
                    suffixLength = length
                }
                if prefixLength > 0 && suffixLength > 0 { break }
            }
            guard prefixLength > 0 || suffixLength > 0, box.height > 0 else { return [] }
            let reach = box.height
            func aRegionStands(within gap: (CGRect) -> CGFloat) -> Bool {
                pageRegions.contains { region in
                    let rect = region.normalizedRect
                    let verticalOverlap = min(box.maxY, rect.maxY) - max(box.minY, rect.minY)
                    guard verticalOverlap >= box.height * 0.5 else { return false }
                    return gap(rect) <= reach && gap(rect) >= -reach
                }
            }
            var letters: [[Character]] = []
            if prefixLength > 0, aRegionStands(within: { $0.minX - box.maxX }) {
                letters.append(line.suffix(whole.count).elementsEqual(whole) ? whole : Array(whole.prefix(prefixLength)))
            }
            if suffixLength > 0, aRegionStands(within: { box.minX - $0.maxX }) {
                letters.append(line.prefix(whole.count).elementsEqual(whole) ? whole : Array(whole.suffix(suffixLength)))
            }
            return letters
        }

        static func acrossLineBreak(
            hit: Engine.OCRHit, text: String, hits: [Engine.OCRHit], term: SensitiveTerm, pageRegions: [RedactionRegion]
        ) -> [[Character]] {
            let termWords = foldedWords(term.text)
            let lineWords = foldedWords(text)
            guard termWords.count >= 2, !lineWords.isEmpty, hit.box.height > 0 else { return [] }
            let pieces = 1..<termWords.count
            let tail = pieces.last { lineWords.prefix($0).elementsEqual(termWords.suffix($0)) }
            let head = pieces.last { lineWords.suffix($0).elementsEqual(termWords.prefix($0)) }
            guard tail != nil || head != nil else { return [] }
            let lineHeight = hit.box.height
            let searchBoxes = pageRegions.compactMap { region -> CGRect? in
                guard case .searchMatch = region.source else { return nil }
                return region.normalizedRect
            }
            func isNextLine(_ gap: CGFloat) -> Bool { gap >= -lineHeight * 0.5 && gap <= lineHeight }
            var letters: [[Character]] = []
            // The box on the line directly above, ending it.
            if let tail, searchBoxes.contains(where: { rect in
                isNextLine(rect.minY - hit.box.maxY)
                    && !hits.contains(where: { sharesBand($0.box, rect) && $0.box.minX >= rect.maxX })
            }) {
                letters.append(Array((lineWords.starts(with: termWords) ? termWords[...] : termWords.suffix(tail)).joined()))
            }
            // The box on the line directly below, opening it.
            if let head, searchBoxes.contains(where: { rect in
                isNextLine(hit.box.minY - rect.maxY)
                    && !hits.contains(where: { sharesBand($0.box, rect) && $0.box.maxX <= rect.minX })
            }) {
                letters.append(Array((lineWords.suffix(termWords.count).elementsEqual(termWords) ? termWords[...] : termWords.prefix(head)).joined()))
            }
            return letters
        }

        private static func foldedWords(_ text: String) -> [[Character]] {
            TextNormalizer.normalize(text).split(whereSeparator: { $0.isWhitespace })
                .map { Engine.fragmentFold(String($0)) }.filter { !$0.isEmpty }
        }

        private static func sharesBand(_ a: CGRect, _ b: CGRect) -> Bool {
            let overlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
            return overlap >= min(a.height, b.height) * 0.5
        }
    }

    /// The last three begin and end alike, so a line that holds one whole also ends
    /// or begins with a part of it. The rule for the next line compares word by word,
    /// commas and all, so only the one without a comma does that there.
    private static let terms = [
        "Marisol Vance-Oduya", "Anna Marek", "Marek", "O\u{2019}Dell", "Marisol O\u{2019}Dell", "Müller", "Jo Li", "12 Elm Street", "AB", "X", " ", "",
        "555-555-5555", "New York, New York", "Walla Walla",
    ].map { SensitiveTerm(text: $0) }

    private static let lines = [
        "The claimant is Marisol", "Vance-Oduya and her counsel.", "Marisol Vance-", "Oduya", "Anna", "Anna Mar", "ek", "k", "k was here", "in a", "Marek",
        "Marek and Anna", "O'Dell signed", "for Marisol O'", "Dell", "Mül", "ler", "Muller", "Li", "Jo", "so Jo", "12", "12 Elm", "Street 12 Elm",
        "Elm Street, 12", "B", "A", "nothing of the kind", "  Anna  ", " ", "", "ANNA", "Marisol\u{00A0}Vance", "x",
        "on file 555-555-5555", "555-555-5555 on file", "555-555-5555", "555-", "of New York, New York", "New York, New York on file", "New York", "York, New York",
        "of Walla Walla", "Walla Walla on file", "Walla",
    ]

    /// Numbers from a fixed seed, so a line that differs is the same one at every run.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// Distances in line heights: each limit of the two rules, both sides of it, and far away.
    /// Halves and quarters, so with a line height that is a power of two a limit is met exactly.
    private static let steps: [CGFloat] = [-3, -1.25, -1, -0.75, -0.5, -0.25, 0, 0.25, 0.5, 0.75, 1, 1.25, 3]
    private static let height: CGFloat = 1 / 64

    @Test("Many pages of lines, words and boxes: each rule reads the same letters as before, and both answers come up often")
    func sameAnswers() throws {
        var random = Seeded(state: 141)
        var counts: [String: Int] = [:]
        var differing: [String] = []
        for _ in 0..<4_000 {
            let line = CGRect(x: 0.375, y: 0.5, width: 0.25, height: Bool.random(using: &random) || Bool.random(using: &random) ? Self.height : (Bool.random(using: &random) ? 0 : Self.height * 2))
            func step() -> CGFloat { Self.steps.randomElement(using: &random)! * Self.height }
            let regions = (0..<Int.random(in: 0...3, using: &random)).map { _ in
                let size = CGSize(width: 0.125, height: Self.height * [0.25, 0.5, 1, 2].randomElement(using: &random)!)
                // Before or after the line, or over a part of the lines next to it.
                let x = [line.maxX + step(), line.minX - size.width + step(), line.minX + step()].randomElement(using: &random)!
                let y = [line.minY + step(), line.maxY + step(), line.minY - size.height + step()].randomElement(using: &random)!
                let source = [.manual, .searchMatch(term: "Anna Marek"), .searchMatch(term: "Anna Marek"), .detectedPII(kind: .name)]
                    .randomElement(using: &random)! as RedactionRegion.Source
                return RedactionRegion(id: UUID(), normalizedRect: CGRect(origin: CGPoint(x: x, y: y), size: size), source: source)
            }
            let text = Self.lines.randomElement(using: &random)!
            let hit = Engine.OCRHit(box: line, wordBoxes: [], text: text, confidence: 0.9)
            // Other print on the page: beside a box on its own line, or on the line itself.
            let others = (0..<Int.random(in: 0...2, using: &random)).map { _ in
                let beside = regions.randomElement(using: &random)?.normalizedRect ?? line
                let x = [beside.maxX + step(), beside.minX - 0.0625 + step()].randomElement(using: &random)!
                return Engine.OCRHit(box: CGRect(x: x, y: beside.minY + step(), width: 0.0625, height: Self.height), wordBoxes: [], text: "other", confidence: 0.9)
            }
            for term in Self.terms {
                let beside = Engine.fragmentLettersBesideRegion(text: text, box: line, term: term, pageRegions: regions)
                let across = Engine.fragmentLettersAcrossLineBreak(hit: hit, text: text, hits: [hit] + others, term: term, pageRegions: regions)
                counts["beside \(!beside.isEmpty)", default: 0] += 1
                counts["across \(!across.isEmpty)", default: 0] += 1
                let whole = Engine.fragmentFold(term.text)
                if beside.contains(whole) { counts["beside, whole", default: 0] += 1 }
                if across.contains(whole) { counts["across, whole", default: 0] += 1 }
                if beside != TextFirst.besideRegion(text: text, box: line, term: term, pageRegions: regions) {
                    differing.append("beside: \(text.debugDescription), \(term.text.debugDescription), \(line), \(regions.map(\.normalizedRect))")
                }
                if across != TextFirst.acrossLineBreak(hit: hit, text: text, hits: [hit] + others, term: term, pageRegions: regions) {
                    differing.append("across: \(text.debugDescription), \(term.text.debugDescription), \(line), \(regions.map(\.normalizedRect)), \(others.map(\.box))")
                }
            }
        }
        #expect(differing.isEmpty, "\(differing.count), first \(differing.first ?? "")")
        print("PLACE FIRST \(counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" })")
        for answer in ["beside true", "across true"] { #expect(counts[answer, default: 0] >= 200, "\(answer): \(counts)") }
        for answer in ["beside, whole", "across, whole"] { #expect(counts[answer, default: 0] >= 10, "\(answer): \(counts)") }
    }
}
