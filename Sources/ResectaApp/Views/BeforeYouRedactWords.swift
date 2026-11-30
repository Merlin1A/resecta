import Foundation
import RedactionEngine

// The stop's own words: its name line and a row for every reason. A typed or
// pattern search's row is the Search sheet's line for that reason, word for
// word; a Scan's and a mixed group's change only the verb.

extension BeforeYouRedactWords {

    static let stop = BeforeYouRedactWords(
        nameLine: { names, withOptions, allUnits in
            let line = StopWords.nameLine(names, withOptions: withOptions, allUnits: allUnits)
            return NotSearchedListContent.NameLine(shown: line, spoken: line)
        },
        row: { group, names in StopWords.row(group, names: names) })
}

enum StopWords {

    // MARK: - The name line

    static func nameLine(_ names: [RedactStopUnit], withOptions: Set<RedactStop.NamedText>,
                         allUnits: [RedactStopUnit]) -> String {
        var phrases: [String] = []
        for kind in [RedactStopUnit.Kind.text, .pattern] {
            let ofKind = names.filter { $0.kind == kind }
            let plain = ofKind.filter { !withOptions.contains(RedactStop.NamedText(kind: kind, text: $0.text)) }
            var seen = Set<String>()
            let texts = plain.map(\.text).filter { seen.insert($0).inserted }
            if !texts.isEmpty { phrases.append(searchPhrase(kind, texts: texts)) }
            for unit in ofKind where withOptions.contains(RedactStop.NamedText(kind: kind, text: unit.text)) {
                let others = allUnits.filter { $0.kind == kind && $0.text == unit.text }
                phrases.append(searchPhrase(kind, texts: [unit.text]) + " with " + list(differing(unit, among: others)))
            }
        }
        if names.contains(where: { $0.kind == .scan }) { phrases.append("Scan") }
        let joined = phrases.enumerated().map { index, phrase in (index == 0 ? "For your " : "for your ") + phrase }
        return list(joined) + ":"
    }

    private static func searchPhrase(_ kind: RedactStopUnit.Kind, texts: [String]) -> String {
        let quoted = list(texts.map { "\u{201C}\($0)\u{201D}" })
        switch (kind, texts.count) {
        case (.pattern, 1): return "pattern search " + quoted
        case (.pattern, _): return "pattern searches " + quoted
        case (_, 1): return "search for " + quoted
        default: return "searches for " + quoted
        }
    }

    /// The options whose value differs among a text's units, in the Search
    /// sheet's chip order, each with this unit's own value.
    private static func differing(_ unit: RedactStopUnit, among others: [RedactStopUnit]) -> [String] {
        let options: [(String, (RedactStopUnit) -> Bool)] = [
            ("Case-sensitive", { $0.caseSensitive }), ("Whole word", { $0.wholeWord }),
            ("Digit separators", { $0.digitSeparators }), ("Quotes & dashes", { $0.quotesAndDashes }),
            ("Accents", { $0.accents }),
        ]
        return options.compactMap { name, value in
            Set(others.map(value)).count > 1 ? "\(name) \(value(unit) ? "on" : "off")" : nil
        }
    }

    /// Two: "a and b"; three or more: "a, b, and c".
    static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        case 2: return items[0] + " and " + items[1]
        default: return items.dropLast().joined(separator: ", ") + ", and " + items[items.count - 1]
        }
    }

    // MARK: - The stop's rows

    /// The row for every reason, for a group that names searches, a Scan, or
    /// both. Pages follow the strings table's rule: a run of three or more
    /// as "3–9".
    static func row(_ group: RedactStop.Group, names: [RedactStopUnit]) -> String {
        let scans = names.contains { $0.kind == .scan }
        let searches = names.contains { $0.kind != .scan }
        let mixed = scans && searches
        let pages = list(VerificationResultsView.pageRanges(group.pages.sorted()))
        let one = group.pages.count == 1
        // The verb of a negative row: Search before Scan, "or" in the negative.
        let not = mixed ? "searched or scanned" : scans ? "scanned" : "searched"
        let page = one ? "Page \(pages)" : "Pages \(pages)"
        let onPage = one ? "page \(pages)" : "pages \(pages)"
        let was = one ? "was" : "were"
        let has = one ? "has" : "have"
        let itWas = one ? "it was" : "they were"
        let it = one ? "it" : "them"
        switch group.reason {
        case .searchedInPart:
            let verb = mixed ? "searched and scanned" : scans ? "scanned" : "searched"
            return "Page \(group.pages.sorted().first.map { $0 + 1 } ?? 0) was \(verb) in part."
        case .line(.notReached):
            let subject = mixed ? "the search and the Scan" : scans ? "the Scan" : "the search"
            let they = mixed ? "they" : "it"
            let cause: String
            switch group.notReachedEnding {
            case .stopped?: cause = "\(subject) stopped before \(they) reached \(it)"
            case .atResultLimit?: cause = "\(subject) reached \(mixed ? "their" : "its") limit of 1,000 results first"
            case .differs?, nil: cause = "\(subject) ended before \(they) reached \(it)"
            }
            return "\(page) \(was) not \(not), because \(cause)."
        case .line(.couldNotBeOpened):
            return "\(page) could not be opened, so \(itWas) not \(not)."
        case .line(.recognitionFailed):
            return "Text recognition could not read \(onPage), so \(itWas) not \(not)."
        case .line(.recognitionFoundNoText):
            return one
                ? "Text recognition found no text on \(onPage), but the page may not be blank. Check it by eye."
                : "Text recognition found no text on \(onPage), but the pages may not be blank. Check them by eye."
        case .line(.tooLarge):
            return "\(page) \(was) too large for text recognition, so \(itWas) not \(not)."
        case .line(.recognitionOff):
            return "\(page) \(has) little or no typed text and \(was) not \(not), because Include OCR Pages was off."
        case .line(.picturesNotRead(let cause)):
            switch cause {
            case .recognitionOff:
                return "The pictures on \(onPage) were not \(not), because Include OCR Pages was off."
            case .recognitionFailed:
                return "The pictures on \(onPage) were not \(not), because text recognition could not read "
                    + (one ? "the page." : "those pages.")
            case .recognitionFoundNoText:
                return "Text recognition found no text in the pictures on \(onPage), but they may still hold text. Check them by eye."
            case .tooLarge:
                return "The pictures on \(onPage) were not \(not), because "
                    + (one ? "the page was" : "the pages were") + " too large for text recognition."
            case .notReported:
                return "The pictures on \(onPage) have no record of being \(not). Check them by eye."
            }
        case .line(.patternTimedOut):
            let part = mixed ? "searched and scanned" : scans ? "scanned" : "searched"
            let who = mixed ? "the search and a custom term in the Scan" : scans ? "a custom term" : "the search"
            return "\(page) \(was) \(part) in part, because \(who) ran out of time there."
        case .line(.noReport):
            return "\(page) \(has) no record of being \(not). Check \(it) by eye."
        }
    }
}
