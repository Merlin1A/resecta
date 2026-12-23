import Testing
import Foundation
@testable import RedactionEngine

// A piece of a covered term counts only beside a box, so where the boxes stand
// is asked first and the text is folded only for the lines that have one. The
// two rules as they were written before, text first, stand here as the ruler:
// both orders must answer the same for every line, term and place.
//
// Privacy rule (audit-lint M-1): locate/match/cover vocabulary.

@Suite("OCR Check — a piece beside a box: the place asked first answers as the text asked first")
struct Layer2FragmentPlaceFirstTests {

    private typealias Engine = VerificationEngine

    /// The text-first order, word for word but for the names.
    private enum TextFirst {
        static func besideRegion(text: String, box: CGRect, term: SensitiveTerm, pageRegions: [RedactionRegion]) -> Bool {
            let normalizedLine = TextNormalizer.normalize(text).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            let line = Engine.fragmentFold(normalizedLine)
            let whole = Engine.fragmentFold(term.text)
            guard whole.count >= 2, !line.isEmpty else { return false }
            let longest = min(line.count, whole.count - 1)
            guard longest >= 1 else { return false }
            let words = normalizedLine.split(whereSeparator: { $0.isWhitespace }).map { Engine.fragmentFold(String($0)) }.filter { !$0.isEmpty }
            let lastWord = words.last ?? []
            let firstWord = words.first ?? []
            var endsWithPrefix = false
            var beginsWithSuffix = false
            for length in stride(from: longest, through: 1, by: -1) {
                let prefix = whole.prefix(length)
                let suffix = whole.suffix(length)
                if !endsWithPrefix, line.suffix(length).elementsEqual(prefix) {
                    endsWithPrefix = length >= Engine.fragmentMinimumLength || lastWord.elementsEqual(prefix)
                }
                if !beginsWithSuffix, line.prefix(length).elementsEqual(suffix) {
                    beginsWithSuffix = length >= Engine.fragmentMinimumLength || firstWord.elementsEqual(suffix)
                }
                if endsWithPrefix && beginsWithSuffix { break }
            }
            guard endsWithPrefix || beginsWithSuffix, box.height > 0 else { return false }
            let reach = box.height
            return pageRegions.contains { region in
                let rect = region.normalizedRect
                let verticalOverlap = min(box.maxY, rect.maxY) - max(box.minY, rect.minY)
                guard verticalOverlap >= box.height * 0.5 else { return false }
                let before = endsWithPrefix && rect.minX - box.maxX <= reach && rect.minX - box.maxX >= -reach
                let after = beginsWithSuffix && box.minX - rect.maxX <= reach && box.minX - rect.maxX >= -reach
                return before || after
            }
        }

        static func acrossLineBreak(
            hit: Engine.OCRHit, text: String, hits: [Engine.OCRHit], term: SensitiveTerm, pageRegions: [RedactionRegion]
        ) -> Bool {
            let termWords = foldedWords(term.text)
            let lineWords = foldedWords(text)
            guard termWords.count >= 2, !lineWords.isEmpty, hit.box.height > 0 else { return false }
            let pieces = 1..<termWords.count
            let opensWithTail = pieces.contains { lineWords.prefix($0).elementsEqual(termWords.suffix($0)) }
            let endsWithHead = pieces.contains { lineWords.suffix($0).elementsEqual(termWords.prefix($0)) }
            guard opensWithTail || endsWithHead else { return false }
            let lineHeight = hit.box.height
            return pageRegions.contains { region in
                guard case .searchMatch = region.source else { return false }
                let rect = region.normalizedRect
                if opensWithTail {
                    let gap = rect.minY - hit.box.maxY
                    if gap >= -lineHeight * 0.5, gap <= lineHeight,
                       !hits.contains(where: { sharesBand($0.box, rect) && $0.box.minX >= rect.maxX }) {
                        return true
                    }
                }
                if endsWithHead {
                    let gap = hit.box.minY - rect.maxY
                    if gap >= -lineHeight * 0.5, gap <= lineHeight,
                       !hits.contains(where: { sharesBand($0.box, rect) && $0.box.maxX <= rect.minX }) {
                        return true
                    }
                }
                return false
            }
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

    private static let terms = [
        "Marisol Vance-Oduya", "Anna Marek", "Marek", "O\u{2019}Dell", "Marisol O\u{2019}Dell", "Müller", "Jo Li", "12 Elm Street", "AB", "X", " ", "",
    ].map { SensitiveTerm(text: $0) }

    private static let lines = [
        "The claimant is Marisol", "Vance-Oduya and her counsel.", "Marisol Vance-", "Oduya", "Anna", "Anna Mar", "ek", "k", "k was here", "in a", "Marek",
        "Marek and Anna", "O'Dell signed", "for Marisol O'", "Dell", "Mül", "ler", "Muller", "Li", "Jo", "so Jo", "12", "12 Elm", "Street 12 Elm",
        "Elm Street, 12", "B", "A", "nothing of the kind", "  Anna  ", " ", "", "ANNA", "Marisol\u{00A0}Vance", "x",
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

    @Test("Many pages of lines, words and boxes: each rule answers as before, and both answers come up often")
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
                let beside = Engine.fragmentBesideRegion(text: text, box: line, term: term, pageRegions: regions)
                let across = Engine.fragmentAcrossLineBreak(hit: hit, text: text, hits: [hit] + others, term: term, pageRegions: regions)
                counts["beside \(beside)", default: 0] += 1
                counts["across \(across)", default: 0] += 1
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
    }
}
