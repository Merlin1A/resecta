import Foundation
import Testing
@testable import RedactionEngine

// A person's own Scan terms on a page read by text recognition, which can
// lose an accent: "García" comes back as "Garcia". A term is looked for as it
// is written first, and what the comparison with the accents off both sides
// adds is marked. A page's own text is compared as before.

@Suite("Custom terms on a recognised page are also found without their accents", .tags(.search))
struct UserTermMatcherRecognisedPageTests {

    struct Case: Sendable, CustomTestStringConvertible {
        let terms: [String], page: String
        /// The words found, in page order; a star marks those found only
        /// without accents.
        let found: [String]
        var testDescription: String { "\(terms) on \"\(page)\"" }
        init(_ terms: [String], _ page: String, _ found: [String]) { (self.terms, self.page, self.found) = (terms, page, found) }
    }

    private static func matcher(_ terms: [String], patterns: [String] = []) -> UserTermMatcher {
        UserTermMatcher.compile(alwaysFlag: terms.map { UserTerm(pattern: $0, isRegex: false) } + patterns.map { UserTerm(pattern: $0, isRegex: true) },
                                neverFlag: [])
    }

    private static func words(_ hits: [AlwaysFlagPageResult.Hit], in page: String) -> [String] {
        hits.sorted { $0.range.location < $1.range.location }
            .map { (page as NSString).substring(with: $0.range) + ($0.isWithoutAccents ? "*" : "") }
    }

    static let cases = [
        Case(["García"], "Call Garcia or García.", ["Garcia*", "García"]),
        Case(["Garcia"], "Call Garcia or García.", ["Garcia", "García*"]),
        Case(["García"], "GARCIA, Ana", ["GARCIA*"]),
        Case(["Garcia"], "GARCÍA, Ana", ["GARCÍA*"]),
        // Terms alike without accents are one question.
        Case(["Peña", "Pena"], "Pena and Peña", ["Pena", "Peña"]),
        Case(["Peña", "Pêna"], "Pena", ["Pena*"]),
        // A letter that is no plain one with a mark stays what it is.
        Case(["Łukasz"], "Lukasz and Łukasz", ["Łukasz"]),
        Case(["José García"], "Jose Garcia, José Garcia", ["Jose Garcia*", "José Garcia*"]),
        // The page's own places, past an emoji and a joined letter.
        Case(["García"], "\u{1F4CC} o\u{FB03}ce: Garcia", ["Garcia*"]),
        // A page whose characters cannot be told apart one by one: a Greek
        // word in capitals ends in a small letter of its own.
        Case(["García"], "ΟΔΟΣ Garcia", ["Garcia*"]),
        Case(["Garcia"], "ΟΔΟΣ García Garcia", ["García*", "Garcia"]),
        // An accent stored after its letter.
        Case(["Garcia"], "Garci\u{301}a", ["Garci\u{301}a*"]),
        // Without accents a term counts only as a whole word.
        Case(["Inés"], "business lines for Ines", ["Ines*"]),
        Case(["Peña", "Léa", "Mía"], "A penalty, please, in Miami", []),
        // With its accents it counts inside a longer word too, as on typed text.
        Case(["Inés"], "BUSINÉSS of INÉS", ["INÉS", "INÉS"]),
        Case(["Inês"], "businéss (Inés), Inés's, Inés-Ana", ["Inés*", "Inés*", "Inés*"]),
        Case(["José"], "San Jose", ["Jose*"]),
        Case(["Martín"], "Martinez, Martínez", ["Martín"]),
        Case(["García"], "Garcia_2 Garcia2 2Garcia", []),
        Case(["García"], "ΟΔΟΣ Garcias Garcia", ["Garcia*"]),
        // In writing with no spaces a word is what stands between signs.
        Case(["ガス"], "カスタム、カス。ガスタム", ["カス*", "ガス"]),
        // Turkish İ is an I with a mark; ı is a letter of its own.
        Case(["İbrahim"], "Ibrahim, ibrahim", ["Ibrahim*", "ibrahim*"]),
        Case(["Yılmaz"], "AYDIN YILMAZ", []),
        // Marks alone are no term without them.
        Case(["\u{301}"], "Garcia", []),
    ]

    @Test("What a recognised page gives, and which of it is found only without accents", arguments: cases)
    func recognised(_ test: Case) {
        let hits = Self.matcher(test.terms).alwaysFlagHits(in: test.page, recognised: true).hits
        #expect(Self.words(hits, in: test.page) == test.found)
        #expect(hits.allSatisfy { test.terms.contains($0.pattern) })
    }

    @Test("The hits of the comparison with accents are the same ones, in their order, and all that typed text gives", arguments: cases)
    func addsAlone(_ test: Case) {
        let matcher = Self.matcher(test.terms, patterns: ["Garc[ií]a", #"\w+"#])
        let typed = matcher.alwaysFlagHits(in: test.page).hits
        #expect(typed.allSatisfy { !$0.isWithoutAccents })
        #expect(matcher.alwaysFlagHits(in: test.page, recognised: true).hits.filter { !$0.isWithoutAccents } == typed)
    }

    @Test("A pattern keeps its accents")
    func patterns() {
        #expect(Self.matcher([], patterns: ["García"]).alwaysFlagHits(in: "Garcia", recognised: true).hits.isEmpty)
        #expect(Self.matcher([], patterns: ["García"]).matchesAlwaysFlag("Garcia", recognised: true) == nil)
    }

    @Test("A page with no time left says so once and looks for nothing")
    func outOfTime() {
        let result = Self.matcher(["García"]).alwaysFlagHits(in: "Garcia", recognised: true, timeoutOverride: .zero)
        #expect(result.hits.isEmpty && result.timedOutPatterns == ["García"])
    }

    @Test("One text is a term's own exactly where a page of it gives it whole", arguments: cases)
    func wholeText(_ test: Case) {
        let matcher = Self.matcher(test.terms)
        for word in Set(test.page.split(separator: " ").map(String.init) + test.terms + ["Garcia", "Garcias", "Pena", "Lukasz", "ΟΔΟΣ"]) {
            for recognised in [false, true] {
                let whole = matcher.alwaysFlagHits(in: word, recognised: recognised).hits.contains { $0.range.length == word.utf16.count }
                #expect((matcher.matchesAlwaysFlag(word, recognised: recognised) != nil) == whole, "\(word), recognised \(recognised)")
            }
        }
    }
}
