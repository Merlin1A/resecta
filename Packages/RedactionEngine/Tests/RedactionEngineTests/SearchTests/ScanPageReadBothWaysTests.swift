import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// On a page with typed text and a picture, Scan reads both and drops a
// recognised result that repeats a typed one. They are compared by their
// boxes, and a recognised line's box is the whole line: a typed address at its
// start took the number the picture shows at its end. A dropped result whose
// words no listed row holds is listed beside the rest again
// (`DocumentSearcher.withWordsNotHeld`), and a result listed beside the rest
// (`isAddedBeside`) takes no place from another and is never dropped itself.

@Suite("Scan of a page with typed text and a picture lists what each of them shows", .tags(.search))
struct ScanPageReadBothWaysTests {

    // MARK: - Named pages

    /// A page with typed text and a picture of it.
    struct Page: Sendable, CustomTestStringConvertible {
        let scan: CourierPageScan, shown: [String], settings: [SettingsPreset]
        /// Settings at which, where the system's name model is not installed,
        /// no match on the page clears its cutoff, so nothing is there to be
        /// covered.
        let asksNothingWithoutNameModel: [SettingsPreset]
        var testDescription: String { scan.testDescription }

        init(_ typed: [String], read: [String], fast: [String]? = nil, indents: [Int] = [], shows shown: [String],
             at settings: [SettingsPreset] = CourierPageScan.settings, asksNothingWithoutNameModelAt: [SettingsPreset] = []) {
            scan = CourierPageScan(typed: typed, read: read, fast: fast, indents: indents)
            (self.shown, self.settings, asksNothingWithoutNameModel) = (shown, settings, asksNothingWithoutNameModelAt)
        }
    }

    /// `shown`: rows that the picture's own text gives, by name. On the first
    /// three, version 1.4.0 already lists what the picture alone shows.
    static let pages: [Page] = [
        Page(["PO Box 1185", "Suite 100", "Kansas City, MO, 64108"],
             read: ["PO Box 1185 EIN 12-3456789", "Suite 100", "Kansas City, MO, 64108"],
             shows: ["read EIN: 12-3456789"]),
        Page(["1505 O\u{2019}Brien Street", "Springfield, MA 01105"],
             read: ["1505 O\u{2019}Brien Street", "Springfield, MA 01105 1501 Oak Street, Springfield, IL 62704"],
             shows: ["read Address: 1501 Oak Street, Springfield, IL 62704"]),
        Page(["PO Box 1185", "Westborough, MA 01581"], read: ["PO Box 1185 1800 K St NW", "Westborough, MA 01581 Springfield, IL 62704"],
             shows: ["read Address: PO Box 1185 1800 K St NW, Westborough, MA 01581 Springfield, IL 62704"]),
        // A number that stands twice on the recognised line, once on the typed one.
        Page(["MA 02108 DOB: 04/12/1980 MO, 64108", "Seattle, WA, 98101 (206) 555-0147", "Miller  Yelm, WA, 98597, EIN 12-3456789"],
             read: ["MA 02108 DOB: 04/12/1980 MO, 64108", "Seattle, WA, 9810l (206) S55-0147 Seattle, WA 98101",
                    "Miller  Yelm, WA, 98597, EIN 12-3456789 Account 123456789 IL"],
             indents: [6], shows: [], at: [.balanced, .conservative]),
        Page(["Dr.", "Tacoma, 123456789 Main St, SSN"],
             read: ["Dr. MRN 48213 (206) 555-0147", "Tacoma, 123456789 Main 5t, SSN EIN 12-3456789"], indents: [24],
             shows: [], at: [.aggressive, .balanced]),
        // A typed phone over two lines, read again on the first of them.
        Page(["WA 98402 Address:", "Chart 48213 Texas Jane Miller Chart 48213 555-201-", "0147 Illinois Address: 555-201-0147 Jane Miller"],
             read: ["WA 98402 Address: Springfield, MA 01105", "Chart 48213 Texas Jane Miller Chart 48213 555-201- Phone 515-555-0181",
                    "0147 Illinois Address: 555-201-0147 Jane Miller"], indents: [24, 0, 18], shows: []),
        // The rows on the picture's lines touch both of its long addresses, and one of them goes as a repeat.
        Page(["SSN 219-09-9999", "Passport 123456789 Dr WA"],
             read: ["SSN 219-09-9999 Little Rock, Arkansas 72201", "Passport 123456789 Dr WA Kansas City, Missouri 64108"],
             shows: [], at: [.aggressive]),
        // The fast reading's address was covered by a row that itself went as a repeat.
        Page(["12 Main St Chart 48213", "Texas Texas WA 98402 Illinois 219-09-", "1980 Texas Ref: 555-201-0147"],
             read: ["12 Main St Chart 48213", "Texas Texas WA 98402 Illinois 219-09- Washington, Pennsylvania 15301",
                    "1980 Texas Ref: 555-201-0147 12 Main St, Portland, Oregon 97201", "Jane Miller", "12345 Main St", "Seattle, WA 98101"],
             fast: ["12 Main St Chart 48213", "Texas Texas WA 98402 Illinois 219-09- Washington, Pennsylvanja 15301",
                    "1980 Texas Ref: 555-201-0147 12 Main St, Portland, Oregon 97201", "Jane Miller", "12345 Main St", "Seattle, WA 98101"],
             indents: [0, 12], shows: [], at: [.balanced, .conservative]),
        // The fast reading names more on the second line than the corrected one, whose name over both lines gives way to it.
        Page(["MRN  Apt 4  Patient", "Austin, TX Washington NW Washington, D.C. 20001 12 Kansas Ave, Foo, MO, 66101"],
             read: ["MRN  Apt 4  Patient 1505 O\u{2019}Brien Street", "Austin, TX Washington NW Washington, D.C. 20001 12 Kansas Ave, Foo, MO, 6610l"],
             fast: ["MRN  Apt 4  Patjent l505 O\u{2019}Brien Street", "Austin, TX Washington NW Washington, D.C. 20001 12 Kansas Ave, Foo, MO, 6610l"],
             indents: [24], shows: [], at: [.aggressive, .balanced], asksNothingWithoutNameModelAt: [.conservative]),
    ]

    @Test("What the picture shows beside the typed text is covered at every setting", arguments: pages)
    func picturesOwnWords(page: Page) async throws {
        for setting in CourierPageScan.settings {
            let rows = try await page.scan.rows(at: setting), names = rows.map(CourierPageScan.name)
            let open = try await page.scan.open(rows, at: setting)
            let asksNothing = !PIIDetector.isNameNERAvailable() && page.asksNothingWithoutNameModel.contains(setting)
            #expect(open.names == [] && (asksNothing ? open.matches == 0 : open.matches > 0), "\(setting): \(names)")
            if page.settings.contains(setting) {
                #expect(Set(page.shown).isSubset(of: names), "\(setting): \(names)")
            }
        }
    }

    /// The rows beside the list are what covers them: without those the same
    /// pages are open, so the test above is not empty.
    @Test("Without the rows listed beside, each of these pages is open", arguments: pages.dropFirst(3))
    func openWithoutThem(page: Page) async throws {
        if page.scan.fast != nil, !DocumentSearcher.readsFastOCRBeside {
            TestGate.skip("the fast reading is listed on iOS 27 and macOS only")
            return
        }
        for setting in page.settings {
            let own = try await page.scan.rows(at: setting).filter { !$0.isAddedBeside }
            let open = try await page.scan.open(own, at: setting).names
            #expect(open != [], "\(setting)")
        }
    }

    // MARK: - Random pages

    /// Pieces that overlap one another in part, run on over a line break, or
    /// stand twice on a line.
    static let pieces = [
        "DOB: 04/12/1980", "DOB 04/12/1980", "219-09-9999", "SSN 515-50-1855", "Phone 515-555-0181", "555-201-0147", "EIN 12-3456789",
        "Acct 48213", "Chart 48213", "MRN 1550185", "Account 123456789", "Passport 123456789", "Jane Miller", "12 Main St", "12345 Main St",
        "PO Box 1185", "1505 O\u{2019}Brien Street", "Springfield", "Seattle, WA, 98101", "Tacoma, WA 98402", "Springfield, IL 62704", "MO, 64108",
        "WA", "Illinois", "Fooville D.C. 20001", "2018-VA-22914", "April 12", "1980", "555-201-", "0147", "Address:", "$69142.00",
    ]

    static func misread(_ line: String, _ random: inout OptionalSpaceMatchTests.Seeded) -> String {
        String(line.map { character in
            guard let other = (["0": "O", "1": "l", "5": "S", "8": "B", "S": "5", "m": "n"] as [Character: Character])[character],
                  Int.random(in: 0..<16, using: &random) == 0 else { return character }
            return other
        })
    }

    static func page(_ random: inout OptionalSpaceMatchTests.Seeded, typed isTyped: Bool, pictured: Bool) -> CourierPageScan {
        func words(_ most: Int) -> String {
            (0..<Int.random(in: 1...most, using: &random)).map { _ in pieces.randomElement(using: &random)! }
                .joined(separator: [" ", ", ", " "].randomElement(using: &random)!)
        }
        let typed = (0..<Int.random(in: 1...4, using: &random)).map { _ in String(words(3).prefix(60)).trimmingCharacters(in: .whitespaces) }
        var read = typed.map { line in
            misread(line, &random) + (isTyped && Bool.random(using: &random) ? " " + String(words(1).prefix(25)) : "")
        }
        if isTyped, Bool.random(using: &random) { read += [words(1), words(2)].map { String($0.prefix(60)).trimmingCharacters(in: .whitespaces) } }
        let fast = Bool.random(using: &random) ? read.map { misread($0, &random) } : nil
        return CourierPageScan(
            typed: isTyped ? typed : [], read: pictured ? read : [], fast: pictured ? fast : nil,
            indents: typed.map { _ in Bool.random(using: &random) ? 0 : 6 * Int.random(in: 0...2, using: &random) },
            categories: Bool.random(using: &random) ? Set(PIICategory.allCases) : Set(PIICategory.allCases).subtracting([.name]))
    }

    /// A page read both ways, a scanned one and a typed one in turn. On three
    /// pages of set 25 an address begins with words that only 1.4.0's whole
    /// block covers. Sets 1 to 4 have no such page since a street line is
    /// kept whole, so without set 25 a missing block would go unseen here.
    @Test("On random pages every match that clears its cutoff lies in a listed box", arguments: [1, 2, 3, 4, 25])
    func randomPages(seed: UInt64) async throws {
        var random = OptionalSpaceMatchTests.Seeded(state: seed), matches = 0, beside = 0
        for number in 0..<90 {
            let kind = number % 4, setting = CourierPageScan.settings[number % 3]
            let page = Self.page(&random, typed: kind != 1, pictured: kind != 3)
            let rows = try await page.rows(at: setting)
            let open = try await page.open(rows, at: setting)
            #expect(open.names == [], "\(setting): \(page): \(rows.map(CourierPageScan.name))")
            matches += open.matches
            beside += rows.filter(\.isAddedBeside).count
        }
        #expect(matches > 300 && beside > 40, "\(matches) matches, \(beside) rows beside")
    }

    // MARK: - The merge

    static func row(_ words: String, x: Double, width: Double, y: Double = 0.5, height: Double = 0.02, beside: Bool = false) -> SearchResult {
        SearchResult(pageIndex: 0, normalizedRect: CGRect(x: x, y: y, width: width, height: height), matchedText: words, contextSnippet: words,
                     source: .ocr(confidence: 0.9), term: "SSN", piiCategory: .ssn).addedBeside(beside)
    }

    @Test("A row listed beside the rest takes no typed row's box from a recognised one, and is never dropped")
    func besideIsNotCompared() async throws {
        let scan = CourierPageScan(typed: ["SSN 219-09-9999"], read: ["SSN 219-09-9999"])
        nonisolated(unsafe) let page = try #require(scan.document()?.page(at: 0))
        let typed = CGRect(x: 0.1, y: 0.5, width: 0.2, height: 0.02)
        let added = Self.row("beside", x: 0.1, width: 0.2, beside: true), repeated = Self.row("repeated", x: 0.1, width: 0.2)
        for order in [[added, repeated], [repeated, added]] {
            let kept = await DocumentSearcher().hybridOCRLeg(page: page, pageIndex: 0, textLayerRects: [typed], includeOCR: true) { order }
            #expect(kept.map(\.matchedText) == ["beside"])
        }
    }

    /// What `withWordsNotHeld` lists beside, for a recognised line's result
    /// the merge dropped.
    static func listedAgain(_ left: SearchResult, words: String? = nil, copies: Int = 1, merged: [SearchResult] = [],
                            typed: [(rect: CGRect, words: String)]) -> [String] {
        var read = DocumentSearcher.RecognisedScan(results: merged + [left])
        read.words[left.id] = (words ?? left.matchedText, copies)
        let rows = DocumentSearcher.withWordsNotHeld(merged, of: read, by: typed)
        #expect(rows.filter { !$0.isAddedBeside }.map(\.id) == merged.map(\.id), "the merge's own rows stay, in their order")
        return rows.filter(\.isAddedBeside).map(\.matchedText)
    }

    static func typed(_ words: String, x: Double, width: Double, y: Double = 0.5, height: Double = 0.02) -> (rect: CGRect, words: String) {
        (CGRect(x: x, y: y, width: width, height: height), words)
    }

    @Test("A dropped result is listed again unless typed rows at its place hold its words, look-alikes as one")
    func wordsHeldByTypedRows() {
        let line = Self.row("219-09-9999", x: 0.1, width: 0.6)
        #expect(Self.listedAgain(line, typed: [Self.typed("12 Main St", x: 0.1, width: 0.1)]) == ["219-09-9999"])
        #expect(Self.listedAgain(line, typed: [Self.typed("219 09 9999", x: 0.1, width: 0.1)]) == [])
        #expect(Self.listedAgain(line, typed: [Self.typed("SSN 219-09-9999.", x: 0.1, width: 0.15)]) == [])
        #expect(Self.listedAgain(line, typed: [Self.typed("219-09-9999", x: 0.1, width: 0.1, y: 0.2)]) == ["219-09-9999"], "another line's")
        let letters = Self.row("IBOO K St", x: 0.1, width: 0.6)
        #expect(Self.listedAgain(letters, typed: [Self.typed("1800 K St", x: 0.1, width: 0.1)]) == [], "the correction's letters")
        #expect(Self.listedAgain(Self.row("19-09", x: 0.1, width: 0.6), words: "219-09-9999 12", typed: [Self.typed("219-09-9999", x: 0.1, width: 0.1)])
            == ["19-09"], "asked about by the words of its whole range")
    }

    @Test("Words that stand twice on the recognised line are held only by typed rows with two copies")
    func everyCopyIsHeld() {
        let line = Self.row("123456789", x: 0.1, width: 0.8)
        let first = Self.typed("123456789", x: 0.1, width: 0.1), second = Self.typed("123456789", x: 0.5, width: 0.1)
        #expect(Self.listedAgain(line, copies: 2, typed: [first]) == ["123456789"])
        #expect(Self.listedAgain(line, copies: 2, typed: [first, first]) == ["123456789"], "two rows of one copy")
        #expect(Self.listedAgain(line, copies: 2, typed: [first, second]) == [])
        #expect(Self.listedAgain(line, copies: 2, typed: [Self.typed("123456789 and 123456789", x: 0.1, width: 0.5)]) == [])
    }

    @Test("A row listed beside the rest goes where typed rows hold its words, as many copies as there are")
    func addedRowsRepeatNothing() {
        let added = Self.row("219-09-9999", x: 0.1, width: 0.8, beside: true), other = Self.row("219-09-9999", x: 0.1, width: 0.8)
        let first = Self.typed("219 09 9999", x: 0.1, width: 0.1), second = Self.typed("SSN 219-09-9999", x: 0.5, width: 0.15)
        func kept(_ rows: [SearchResult], copies: Int = 1, typed: [(rect: CGRect, words: String)]) -> [Bool] {
            var read = DocumentSearcher.RecognisedScan(results: rows)
            for row in rows { read.words[row.id] = (row.matchedText, copies) }
            return DocumentSearcher.withWordsNotHeld(rows, of: read, by: typed).map(\.isAddedBeside)
        }
        #expect(kept([added], typed: [first]) == [])
        #expect(kept([added], typed: []) == [true])
        #expect(kept([added], typed: [Self.typed("12 Main St", x: 0.1, width: 0.1)]) == [true])
        #expect(kept([added], copies: 2, typed: [first]) == [true], "the picture shows it once more")
        #expect(kept([added], copies: 2, typed: [first, second]) == [])
        #expect(kept([other], typed: [first]) == [false], "the merge kept it, so it stays")
    }

    @Test("A typed row that reaches over another line holds the words only where it covers the result")
    func tallTypedRow() {
        let line = Self.row("219-09-9999", x: 0.1, width: 0.6)
        #expect(Self.listedAgain(line, typed: [Self.typed("12 Main St 219-09-9999", x: 0.1, width: 0.3, y: 0.46, height: 0.06)]) == ["219-09-9999"])
        #expect(Self.listedAgain(line, typed: [Self.typed("12 Main St 219-09-9999", x: 0.05, width: 0.8, y: 0.46, height: 0.07)]) == [])
    }

    @Test("A typed row drawn a hair off the recognised line's box holds its words; one a quarter of its height off does not")
    func typedRowAHairOff() {
        let line = Self.row("219-09-9999", x: 0.1, width: 0.6), added = Self.row("219-09-9999", x: 0.1, width: 0.6, beside: true)
        func block(_ y: Double) -> (rect: CGRect, words: String) { Self.typed("12 Main St 219-09-9999", x: 0.05, width: 0.8, y: y, height: 0.07) }
        var read = DocumentSearcher.RecognisedScan(results: [added])
        read.words[added.id] = (added.matchedText, 1)
        // The line's box starts at 0.5; a quarter of its height is 0.005.
        #expect(Self.listedAgain(line, typed: [block(0.50005)]) == [])
        #expect(DocumentSearcher.withWordsNotHeld([added], of: read, by: [block(0.50005)]).isEmpty, "the one listed beside goes")
        #expect(Self.listedAgain(line, typed: [block(0.5052)]) == ["219-09-9999"])
        #expect(DocumentSearcher.withWordsNotHeld([added], of: read, by: [block(0.5052)]).map(\.matchedText) == ["219-09-9999"])
    }

    @Test("A recognised row that stays holds the words where its box holds the dropped one's")
    func wordsHeldByARecognisedRow() {
        let line = Self.row("219-09-9999", x: 0.1, width: 0.6)
        func again(_ kept: SearchResult) -> [String] { Self.listedAgain(line, merged: [kept], typed: [Self.typed("12 Main St", x: 0.1, width: 0.1)]) }
        #expect(again(Self.row("SSN 219-09-9999", x: 0.1, width: 0.6)) == [])
        #expect(again(Self.row("SSN 219-09-9999", x: 0.1, width: 0.5)) == ["219-09-9999"])
        #expect(again(Self.row("another", x: 0.1, width: 0.6)) == ["219-09-9999"])
        #expect(again(Self.row("SSN 219-09-9999", x: 0.103, width: 0.594, y: 0.5025, height: 0.015)) == [], "its box is not padded")
    }

    @Test("Of two dropped results on one line the longer is listed again, and holds the shorter")
    func longerFirst() {
        let short = Self.row("98101", x: 0.1, width: 0.6), long = Self.row("Seattle, WA 98101", x: 0.1, width: 0.6)
        let read = DocumentSearcher.RecognisedScan(results: [short, long])
        let rows = DocumentSearcher.withWordsNotHeld([], of: read, by: [Self.typed("12 Main St", x: 0.1, width: 0.1)])
        #expect(rows.map(\.matchedText) == ["Seattle, WA 98101"] && rows.allSatisfy(\.isAddedBeside))
    }

    /// `coveredByBox`: what a reading gave up because the boxes of its other
    /// results covered it is asked about again once one of those is dropped.
    @Test("A result given up for a row that the merge drops is listed again; one whose cover stays is not")
    func coverThatWent() {
        let cover = Self.row("12 Main St", x: 0.1, width: 0.6), given = Self.row("219-09-9999", x: 0.2, width: 0.3)
        let typed = [Self.typed("12 Main St", x: 0.1, width: 0.1)]
        let read = DocumentSearcher.RecognisedScan(results: [cover], coveredByBox: [given])
        #expect(DocumentSearcher.withWordsNotHeld([], of: read, by: typed).map(\.matchedText) == ["219-09-9999"])
        #expect(DocumentSearcher.withWordsNotHeld([cover], of: read, by: typed).map(\.matchedText) == ["12 Main St"])
    }
}
