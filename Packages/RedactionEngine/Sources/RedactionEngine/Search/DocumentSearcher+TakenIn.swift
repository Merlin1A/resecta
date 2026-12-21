import Foundation

extension DocumentSearcher {
    /// The matches a listed match stands for besides itself. The overlap step
    /// keeps one of a group that shares characters and widens it over them
    /// all (`resolveOverlaps`), so the others are the ones of `matches` that
    /// lie inside its range. Taken are those that clear their own cutoff on
    /// their own range: one that does not is no value Scan would list, and
    /// its words would then be looked for on every page.
    /// Left out: one with the row's own words, one too short to be searched
    /// for, and a name of one word that the row's words hold (a town or a
    /// street read as a name).
    func matchesTakenIn(
        by row: PIIDetector.PIIMatch, among matches: [PIIDetector.PIIMatch], pageText: String
    ) -> [PIIDetector.PIIMatch] {
        guard row.range.length > 0 else { return [] }
        let inside = matches.filter { match in
            match.range.length > 0 && Self.lies(match.range, in: row.range) && match.text != row.text
                && AhoCorasick.isSearchableTerm(match.text)
                && !(match.kind == .name && Self.isOneWord(match.text) && row.text.contains(match.text))
        }
        guard !inside.isEmpty else { return [] }
        return gateAndCompose(inside, pageText: pageText, reportsToSinks: false)
    }

    /// What a row listed beside the rest may take in: of `matches`, those that
    /// no single match of `listed` holds whole. The words of the others go
    /// with that listed row: applied, it brings them itself; left out, the
    /// person kept them, and the wide row would have them reported on every
    /// page where they stay.
    nonisolated static func heldByNoListedRow(
        _ matches: [PIIDetector.PIIMatch], listed: [PIIDetector.PIIMatch]
    ) -> [PIIDetector.PIIMatch] {
        matches.filter { match in !listed.contains { lies(match.range, in: $0.range) } }
    }

    /// Of the matches a listed match took in, those for its own box, or for
    /// the box of one of its `tails` (the parts of its range its own box does
    /// not reach): a match goes with the tail that holds it whole, else with
    /// the row's own box.
    nonisolated static func takenIn(
        _ matches: [PIIDetector.PIIMatch], tails: [NSRange], tail: NSRange? = nil
    ) -> [TakenInMatch] {
        var seen = Set<TakenInMatch>()
        return matches.filter { match in
            if let tail { return lies(match.range, in: tail) }
            return !tails.contains { lies(match.range, in: $0) }
        }.map { TakenInMatch(text: $0.text, category: $0.category) }.filter { seen.insert($0).inserted }
    }

    nonisolated private static func lies(_ range: NSRange, in whole: NSRange) -> Bool {
        range.location >= whole.location && NSMaxRange(range) <= NSMaxRange(whole)
    }

    nonisolated private static func isOneWord(_ text: String) -> Bool {
        text.split(whereSeparator: \.isWhitespace).count <= 1
    }
}
