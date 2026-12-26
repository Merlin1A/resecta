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
        let taken = inside.isEmpty ? [] : gateAndCompose(inside, pageText: pageText, reportsToSinks: false)
        // Of a value that was widened to its printed end, the row's own or one
        // taken in, the part its pattern reads goes along (`patternText`).
        return taken + ([row] + taken).compactMap { match -> PIIDetector.PIIMatch? in
            guard let words = match.patternText, AhoCorasick.isSearchableTerm(words) else { return nil }
            return PIIDetector.PIIMatch(text: words, range: match.range, kind: match.kind, confidence: match.confidence)
        }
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

    /// What one row of the list takes in. One listed beside the rest asks
    /// among the matches no listed row holds (`unlisted`), any other among all
    /// of the page's (`raw`).
    /// An address put together from lines may have no range: it met nothing
    /// in the overlap step, yet every character of its lines counts as held,
    /// so a match on them that this step or a cutoff left off gets no row
    /// (`matchesLeftOut`). Listed, it takes in those of `unlisted` whose
    /// letters and digits all lie on its lines. Letters and digits alone,
    /// since the spaces between the words of typed text are on no line.
    func matchesTakenIn(
        by row: PIIDetector.PIIMatch, isAdded: Bool, of raw: [PIIDetector.PIIMatch], unlisted: [PIIDetector.PIIMatch],
        assembly: AddressAssembly, pageText: String
    ) -> [PIIDetector.PIIMatch] {
        if isAdded { return matchesTakenIn(by: row, among: unlisted, pageText: pageText) }
        let lines = row.range.length > 0 ? IndexSet() : assembly.characters(of: row)
        guard let first = lines.first, let last = lines.last else { return matchesTakenIn(by: row, among: raw, pageText: pageText) }
        let text = pageText as NSString
        let placed = PIIDetector.PIIMatch(
            text: row.text, range: NSRange(location: first, length: last - first + 1), kind: row.kind, confidence: row.confidence)
        return matchesTakenIn(by: placed, among: unlisted.filter { match in
            let words = Self.lettersAndDigits(IndexSet(match.range), in: text)
            return !words.isEmpty && lines.isSuperset(of: words)
        }, pageText: pageText)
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
