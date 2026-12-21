import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// One value can be printed in many ways: with a long dash for a hyphen, with
// a line break after it, with a curly apostrophe, with letters joined. Each
// part of the engine that looks for a value reads such a form by its own
// rules. The two tables below hold what each of them answers TODAY, misses
// included; they do not say what it should answer. A change to one matcher
// turns its own cells red and no others: put the new answer in the cell.
//
// To add a form, add a line. A cell is
//   yes   the form is matched from its first character to its last,
//   a…h   it is not, for the reason under that letter in `reasons`,
//   27    matched where the phone rule of iOS 27 runs (and on the Mac), not before,
//   -     not asked: the matcher never meets the form.
//
// The columns, each by the call the app makes:
//   Search   typed Search on a typed page
//   Preview  the count beside the search field while it is typed
//   Regex    Search with the pattern option, the value typed as a plain pattern
//   Scanned  typed Search on a line that text recognition read
//   Always   a custom term set to be always flagged
//   Never    a custom term set to be never flagged, asked of the match's text
//   Check    Text Recognition of Each Page: the line reads as typed, and the
//            words under the box are stored as the page prints them
//   SSN…Date Scan, on a typed page, each kind after its own label
// Search Re-check has no column. It runs the same typed Search on the
// exported file, so it answers as Scanned does on a page kept as a picture
// and as Search does on a typed one (`wholePage`).

@Suite("How a value is written, against every matcher", .tags(.search))
struct WrittenFormsMatrixTests {

    static let reasons: [Character: String] = [
        "a": "a space after a hyphen in typed text is kept: two numbers can stand there",
        "b": "the page's quotes, dashes and character forms are made plain for a pattern, and nothing else: a break, a run of spaces or a mark inside a word stays, and the pattern is taken as typed",
        "c": "a custom term is compared with letters and case folded, and nothing else: no quote, dash, break mark or run of spaces",
        "d": "the check keeps a space before a hyphen: it parts two numbers",
        "e": "Scan's rule for this kind takes a plain hyphen, or some other plain separator, and no other",
        "f": "Scan's rules do not go on after a hyphen that ends a line, or has a space after it",
        "g": "accents tell names apart, unless the option to ignore them is on",
        "h": "the minus sign is not among the dashes Search reads as a hyphen",
        "i": "a sharp s is not read as two letters where capitals are set aside",
        "j": "the kind's own check takes plain digits only",
    ]

    // MARK: - Numbers

    /// The kinds, each as its rule reads it at its plainest.
    static let kinds: [(name: String, kind: PIICategory, label: String, plain: String)] = [
        ("SSN", .ssn, "SSN:", "123-45-6789"),
        ("Card", .creditCard, "Card number:", "4111-1111-1111-1111"),
        ("EIN", .ein, "EIN:", "12-3456789"),
        ("Phone", .phone, "Phone:", "208-555-0147"),
        ("Date", .dateOfBirth, "Date of birth:", "04-12-1980"),
    ]

    struct Form: Sendable, CustomTestStringConvertible {
        let name: String
        /// The plain form as the page prints it.
        let printed: @Sendable (String) -> String
        /// The plain form as a person types it.
        let typed: @Sendable (String) -> String
        let cells: [String]
        var testDescription: String { name }

        init(_ name: String, _ cells: String, typed: @escaping @Sendable (String) -> String = { $0 },
             printed: @escaping @Sendable (String) -> String) {
            self.name = name
            self.cells = cells.split(separator: " ").map(String.init)
            self.typed = typed
            self.printed = printed
        }

        /// Every hyphen as `mark`.
        static func every(_ mark: String) -> @Sendable (String) -> String {
            { $0.replacingOccurrences(of: "-", with: mark) }
        }

        /// The last hyphen as `mark`.
        static func last(_ mark: String) -> @Sendable (String) -> String {
            { plain in
                guard let hyphen = plain.range(of: "-", options: .backwards) else { return plain }
                return plain.replacingCharacters(in: hyphen, with: mark)
            }
        }

        static let wideDigits: @Sendable (String) -> String = { plain in
            String(String.UnicodeScalarView(plain.unicodeScalars.map {
                ("0"..."9").contains($0) ? Unicode.Scalar($0.value + 0xFEE0)! : $0
            }))
        }
    }

    static let numberColumns = Matcher.allCases.map(\.rawValue) + kinds.map(\.name)

    /// The matchers' cells hold for all five kinds.
    static let numbers: [Form] = [
        //                                     Search Preview Regex Scanned Always Never Check   SSN Card EIN Phone Date
        Form("plain hyphens",                 "yes    yes     yes   yes     yes    yes   yes     yes yes  yes yes   yes", printed: { $0 }),
        Form("short hyphens, U+2010",         "yes    yes     yes   yes     c      c     yes     e   e    e   e     e", printed: Form.every("\u{2010}")),
        Form("unbroken hyphens, U+2011",      "yes    yes     yes   yes     c      c     yes     yes e    e   e     e", printed: Form.every("\u{2011}")),
        Form("en dashes, U+2013",             "yes    yes     yes   yes     c      c     yes     yes e    e   e     e", printed: Form.every("\u{2013}")),
        Form("em dashes, U+2014",             "yes    yes     yes   yes     c      c     yes     yes e    e   e     e", printed: Form.every("\u{2014}")),
        Form("minus signs, U+2212",           "h      h       h     h       c      c     h       e   e    e   e     e", printed: Form.every("\u{2212}")),
        Form("no-break spaces",               "yes    yes     yes   yes     yes    yes   yes     e   yes  e   yes   e",
             typed: Form.every(" "), printed: Form.every("\u{00A0}")),
        Form("a line break after a hyphen",   "yes    yes     b     -       c      c     -       f   f    f   27    f", printed: Form.last("-\n")),
        Form("a space after a hyphen",        "a      a       b     yes     c      c     yes     f   f    f   27    f", printed: Form.last("- ")),
        Form("spaces beside every hyphen",    "a      a       b     yes     c      c     d       f   f    f   27    f", printed: Form.every(" - ")),
        Form("full-width digits",             "yes    yes     yes   yes     yes    yes   yes     yes j    yes yes   j", printed: Form.wideDigits),
    ]

    @Test("A number, in each form", arguments: numbers)
    func number(_ form: Form) async throws {
        var today: [String] = []
        for matcher in Matcher.allCases {
            var answers: [String] = []
            for kind in Self.kinds {
                answers.append(try await Self.answer(matcher, typed: form.typed(kind.plain), printed: form.printed(kind.plain),
                                                     before: kind.label + " ", after: ""))
            }
            // One answer for the five kinds, or each kind's own.
            today.append(Set(answers).count == 1 ? answers[0] : zip(Self.kinds, answers).map { "\($0.name)=\($1)" }.joined(separator: ","))
        }
        for kind in Self.kinds {
            let printed = form.printed(kind.plain), page = "\(kind.label) \(printed)"
            let matches = await Self.detector.detect(in: page, categories: [kind.kind]).filter { $0.kind == kind.kind.piiKind }
            today.append(Self.word(Self.hold(matches.map(\.range), printed, in: page)))
        }
        Self.expect(today, form.cells, columns: Self.numberColumns, form.name)
    }

    /// The Mac runs the phone rule of iOS 27, so the rule before it is asked
    /// by itself here.
    @Test("Before iOS 27 the phone rule does not go on after a hyphen that ends a line or has a space after it")
    func phoneBeforeSystem27() {
        for form in Self.numbers {
            let printed = form.printed("208-555-0147"), page = "Phone: \(printed)"
            let ranges = PhoneDetector.shippedPhonePattern.matches(in: page, range: NSRange(location: 0, length: page.utf16.count)).map(\.range)
            let cell = form.cells[Self.numberColumns.firstIndex(of: "Phone")!]
            #expect(Self.hold(ranges, printed, in: page) == (cell == "yes"), "\(form.name)")
        }
    }

    // MARK: - Words

    struct Word: Sendable, CustomTestStringConvertible {
        let name: String, typed: String, printed: String
        let cells: [String]
        var testDescription: String { "\(typed): \(name)" }

        init(_ typed: String, _ name: String, _ printed: String, _ cells: String) {
            self.typed = typed
            self.name = name
            self.printed = printed
            self.cells = cells.split(separator: " ").map(String.init)
        }
    }

    static let words: [Word] = [
        //                                                                            Search Preview Regex Scanned Always Never Check
        Word("O'Brien", "a curly apostrophe on the page", "O\u{2019}Brien",          "yes    yes     yes   yes     c      c     yes"),
        Word("O\u{2019}Brien", "a curly apostrophe typed", "O'Brien",                "yes    yes     b     yes     c      c     yes"),
        Word("Johanson", "a soft hyphen inside", "Johan\u{00AD}son",                 "yes    yes     b     yes     c      c     yes"),
        Word("Johanson", "a zero-width space inside", "Johan\u{200B}son",            "yes    yes     b     yes     c      c     yes"),
        Word("Jane Doe", "two spaces", "Jane  Doe",                                  "yes    yes     b     yes     c      c     yes"),
        Word("Jane Doe", "a tab", "Jane\tDoe",                                       "yes    yes     b     yes     c      c     yes"),
        Word("Jane Doe", "a no-break space", "Jane\u{00A0}Doe",                      "yes    yes     yes   yes     yes    yes   yes"),
        Word("Jane Doe", "a line break", "Jane\nDoe",                                "yes    yes     b     -       c      c     -"),
        Word("Vance-Oduya", "a line break after the hyphen", "Vance-\nOduya",        "yes    yes     b     -       c      c     -"),
        Word("Griffin", "joined letters, U+FB03", "Gri\u{FB03}n",                    "yes    yes     yes   yes     yes    yes   yes"),
        Word("ACME", "full-width letters", "\u{FF21}\u{FF23}\u{FF2D}\u{FF25}",       "yes    yes     yes   yes     yes    yes   yes"),
        Word("Jose", "an accent on the page", "Jos\u{00E9}",                         "g      g       g     yes     g      g     g"),
        Word("STRASSE", "a sharp s on the page", "Stra\u{00DF}e",                    "i      i       yes   i       i      i     yes"),
    ]

    @Test("A name or word, in each form", arguments: words)
    func word(_ word: Word) async throws {
        var today: [String] = []
        for matcher in Matcher.allCases {
            today.append(try await Self.answer(matcher, typed: word.typed, printed: word.printed, before: "Signed by ", after: " today"))
        }
        Self.expect(today, word.cells, columns: Matcher.allCases.map(\.rawValue), word.testDescription)
    }

    // MARK: - Scan alone

    static let scanAlone: [(page: String, printed: String, kind: PIICategory, cell: String)] = [
        ("ITIN: 912-70-1234", "912-70-1234", .itin, "yes"),
        ("ITIN: 912-70-\n1234", "912-70-\n1234", .itin, "f"),
        ("Write to jane.doe@exam-ple.com", "jane.doe@exam-ple.com", .email, "yes"),
        ("Write to jane.doe@exam-\nple.com", "jane.doe@exam-\nple.com", .email, "f"),
    ]

    @Test("Two more kinds, whole and broken after a hyphen, against Scan's rules")
    func moreKinds() async {
        for row in Self.scanAlone {
            let matches = await Self.detector.detect(in: row.page, categories: [row.kind]).filter { $0.kind == row.kind.piiKind }
            Self.expect([Self.word(Self.hold(matches.map(\.range), row.printed, in: row.page))], [row.cell], columns: ["Scan"], row.page.debugDescription)
        }
    }

    // MARK: - Whole pages

    /// A number in a form that typed Search matches and Scan's rules do not,
    /// on typed pages, by the calls of the tables put together.
    static let pages: [(lines: [String], typed: String, printed: String)] = [
        (["SSN: 123-45-", "6789"], "123-45-6789", "123-45-\n6789"),
        (["Card number: 4111-1111-1111-", "1111"], "4111-1111-1111-1111", "4111-1111-1111-\n1111"),
        (["Card number: 4111\u{2013}1111\u{2013}1111\u{2013}1111"], "4111-1111-1111-1111", "4111\u{2013}1111\u{2013}1111\u{2013}1111"),
        (["Date of birth: 04\u{2013}12\u{2013}1980"], "04-12-1980", "04\u{2013}12\u{2013}1980"),
    ]

    @Test("On a typed page, Search and Search Re-check match a form that Scan lists at no setting", arguments: 0..<4)
    func wholePage(_ index: Int) async throws {
        let (lines, typed, printed) = Self.pages[index]
        let page = CourierPageScan(typed: ["The blue folder stays on the shelf beside the green door."] + lines
            + ["The garden gate is painted every spring before the first warm week.",
               "Tea and bread are set out on the long table in the hall."])
        let document = try #require(page.document())
        let text = document.page(at: 0)?.string ?? ""
        try #require(text.contains(printed), "the page's text reads \(text.debugDescription)")

        var found: [SearchResult] = []
        for await row in DocumentSearcher().search(SendablePDFDocument(document), mode: .text(typed, options: SearchOptions()), progress: { _, _ in }) {
            found.append(row)
        }
        #expect(!found.isEmpty && found.allSatisfy(\.hasBox), "typed Search: \(found.map(CourierPageScan.name))")

        let again = SendablePDFDocument(try #require(page.document()))
        let left = await TestFixtures.recheck(again, requests: [TestFixtures.textRequest(typed)])
        #expect(left.status == .attention(""), "Search Re-check on a page that still prints the number: \(left.status)")

        for setting in CourierPageScan.settings {
            let rows = try await page.rows(at: setting)
            #expect(rows.isEmpty, "\(setting): Scan lists \(rows.map(CourierPageScan.name))")
        }
    }

    // MARK: - The tables themselves

    @Test("Every line of the tables is whole: a cell in each column, and a reason for each miss that is used")
    func tablesAreWhole() {
        let lines = Self.numbers.map(\.cells) + Self.words.map(\.cells) + Self.scanAlone.map { [$0.cell] }
        #expect(Self.numbers.allSatisfy { $0.cells.count == Self.numberColumns.count })
        #expect(Self.words.allSatisfy { $0.cells.count == Matcher.allCases.count })
        let cells = lines.joined(), letters = Set(cells).subtracting(["yes", "27", "-"])
        #expect(letters == Set(Self.reasons.keys.map { String($0) }), "a miss without a reason, or a reason no cell uses")
        #expect(cells.count == 11 * 12 + 13 * 7 + 4)
    }

    // MARK: - Asking a matcher

    enum Matcher: String, CaseIterable, Sendable {
        case search = "Search", preview = "Preview", regex = "Regex", scanned = "Scanned"
        case always = "Always", never = "Never", check = "Check"
    }

    static let detector = PIIDetector()

    static func word(_ matched: Bool) -> String { matched ? "yes" : "no" }

    /// Whether one of `ranges` holds the whole of `printed`, where it stands on `page`.
    static func hold(_ ranges: [NSRange], _ printed: String, in page: String) -> Bool {
        let place = (page as NSString).range(of: printed, options: .literal)
        return place.location != NSNotFound && ranges.contains { NSIntersectionRange($0, place) == place }
    }

    /// A matcher's answer for `typed` on a page that prints `printed`
    /// between `before` and `after`: "yes", "no", or "-" where it never meets
    /// the form (a recognised line holds no line break).
    static func answer(_ matcher: Matcher, typed: String, printed: String, before: String, after: String) async throws -> String {
        let page = before + printed + after
        switch matcher {
        case .search:
            let (prepared, query) = JoinedLetterSearchTests.prepare(page, typed)
            let spans = SearchCore.literalSpans(in: prepared, query: query, comparison: [], wholeWord: false, cap: nil).spans
            return word(hold(spans.compactMap { prepared.rawNSRange(of: $0) }, printed, in: page))
        case .preview:
            return word(hold(await previewed(.text(typed, options: SearchOptions()), page), printed, in: page))
        case .regex:
            return word(hold(await previewed(.regex(NSRegularExpression.escapedPattern(for: typed), options: SearchOptions()), page), printed, in: page))
        case .scanned:
            guard !printed.contains("\n") else { return "-" }
            let line = OCRConfusableSearchTests.line(page)
            let rows = try await OCRHyphenSpaceListingTests.search(accurate: [line], OCRConfusableSearchTests.text(typed))
            // The form's words, by the middle of each one's box.
            let place = (page as NSString).range(of: printed, options: .literal)
            let boxes = line.wordBoxes.filter { NSIntersectionRange($0.range, place).length > 0 }.map(\.normalizedRect)
            return word(!boxes.isEmpty && boxes.allSatisfy { box in
                rows.contains { $0.hasBox && $0.normalizedRect.contains(CGPoint(x: box.midX, y: box.midY)) }
            })
        case .always:
            let terms = UserTermMatcher.compile(alwaysFlag: [UserTerm(pattern: typed, isRegex: false)], neverFlag: [])
            return word(hold(terms.alwaysFlagHits(in: page).hits.map(\.range), printed, in: page))
        case .never:
            let terms = UserTermMatcher.compile(alwaysFlag: [], neverFlag: [UserTerm(pattern: typed, isRegex: false)])
            return word(terms.shouldSuppress(printed) != nil)
        case .check:
            guard !printed.contains("\n") else { return "-" }
            return word(VerificationEngine.containsTerm(before + typed + after, SensitiveTerm(text: printed, requiresTokenBoundary: true)))
        }
    }

    private static func previewed(_ mode: SearchMode, _ page: String) async -> [NSRange] {
        await DocumentSearcher().previewMatches(
            mode: mode, scope: .wholeDocument, currentPageIndex: 0, totalPageCount: 1, pageTextProvider: { _ in page }).currentPageRawRanges
    }

    /// Compares today's answers with a line's cells and names each column
    /// that differs.
    static func expect(_ today: [String], _ cells: [String], columns: [String], _ line: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let pinned = cells.map { cell in
            switch cell {
            case "yes", "-": cell
            case "27": word(PhoneDetector.toleratesSeparatorSpaces)
            default: "no"
            }
        }
        #expect(today.count == cells.count && cells.count == columns.count, "\(line)", sourceLocation: sourceLocation)
        var moved: [String] = []
        for index in today.indices where index < pinned.count && today[index] != pinned[index] {
            moved.append("\(columns[index]): \(cells[index]) in the table, \(today[index]) today")
        }
        #expect(moved == [], "\(line)", sourceLocation: sourceLocation)
    }
}
