import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// One searcher asked for many words on one recognised page, as the checks
// after an export do. Their searcher makes what does not depend on the word
// once for the page and uses it again, so each answer has to be the one a new
// searcher gives that keeps nothing, whatever was asked before it.

@Suite("Many words on one recognised page")
struct ManyTermsOnOnePageTests {

    static let words = [
        "Account number", "Hartwell", "555-0147", "100", "Núñez", "jensen", "a line", "the", "12", "Lee Lee", "x",
        "Brightwater", "Bright-water", "123-45-6789", "ID 4471", "$1,000", "Maria Jensen",
    ]

    /// A page of print with a word broken at a line end, a number read with
    /// spaces beside its hyphens, and letters read for digits.
    static let accurate = [
        "Account number 123- 45- 6789 for Hartwell", "Signed by Maria Jensen on the 12th, Bright-",
        "water Supply, tel. 555- 0147", "Nunez and Núñez owe $1,OOO and $1,000", "The 1D 4471 is on a line of its own",
        "Lee Lee Lee paid IOO of 100", "THE END OF THE PAGE",
    ]
    /// The same page as another reading has it: no accents, one line lost.
    static let fast = [
        "Account number 123-45-6789 for Hartwell", "Signed by Maria Jensen on the 12th, Bright-",
        "water Supply, tel. 555-0147", "Nunez and Nunez owe $1,000 and $1,000", "Lee Lee Lee paid 100 of 100",
    ]
    static let other = ["Another page for Hartwell", "with 100 of the same words, Jensen", "and Brightwater whole"]

    static func lines(_ texts: [String]) -> [OCREngine.TextLine] {
        PrintLayout.recognised(texts.enumerated().map { PrintLayout.line($1, x: 72, top: 80 + CGFloat($0) * 20) }, page: PrintLayout.letter)
    }

    /// What a person sees of a result. A match's own ids are new each time.
    struct Row: Equatable {
        let page: Int, rect: CGRect, text: String, snippet: String, range: String, term: String, source: String, overLines: Bool, beside: Bool

        init(_ r: SearchResult) {
            (page, rect, text, snippet, term) = (r.pageIndex, r.normalizedRect, r.matchedText, r.contextSnippet, r.term)
            (range, source) = (String(describing: r.matchRangeInSnippet), "\(r.source)")
            (overLines, beside) = (r.occurrenceID != nil, r.isAddedBeside)
        }
    }

    /// `keeping`: as the checks make theirs. Else as Search and Scan do.
    static func searcher(keeping: Bool = false) async -> DocumentSearcher {
        let searcher = keeping ? OutputRecheck.pageSearcher([:], regexTimeoutOverride: nil) : DocumentSearcher()
        await searcher._testSeedOCRLines(lines(accurate), forPageIndex: 0)
        await searcher._testSeedOCRFastLines(lines(fast), forPageIndex: 0)
        await searcher._testSeedOCRLines(lines(other), forPageIndex: 1)
        await searcher._testSeedOCRFastLines(lines(other), forPageIndex: 1)
        return searcher
    }

    static func rows(_ searcher: DocumentSearcher, _ word: String, page: Int, wholeWord: Bool, size: CGSize = PrintLayout.letter) async -> [Row] {
        await searcher.searchPageViaOCR(
            page: OCRLineJoinDirectionTests.blankPage(size), pageIndex: page, query: word,
            options: SearchOptions(wholeWord: wholeWord), term: word).map(Row.init)
    }

    @Test("Each word's matches are those of a searcher that was asked for nothing else", arguments: [false, true])
    func asAlone(wholeWordFirst: Bool) async {
        let shared = await Self.searcher(keeping: true)
        var found = 0
        // Page, options and word change in turn; nothing one question left
        // behind may answer another.
        for round in 0..<2 {
            for (index, word) in Self.words.enumerated() {
                for (page, wholeWord) in [(0, wholeWordFirst), (0, !wholeWordFirst), ((index + round) % 2, wholeWordFirst)] {
                    let together = await Self.rows(shared, word, page: page, wholeWord: wholeWord)
                    let alone = await Self.rows(await Self.searcher(), word, page: page, wholeWord: wholeWord)
                    #expect(together == alone, "\(word), page \(page), whole word \(wholeWord), round \(round)")
                    found += together.count
                }
            }
        }
        #expect(found > 60, "\(found) rows compared")
        print("MANY TERMS \(found) rows compared")
    }

    @Test("A page read anew is searched in its new lines, and a page turned since is boxed as it stands")
    func readAnew() async {
        let searcher = await Self.searcher(keeping: true)
        let before = await Self.rows(searcher, "Hartwell", page: 0, wholeWord: false)
        #expect(before.count == 1 && before.allSatisfy { $0.snippet.contains("Account") }, "\(before)")
        await searcher._testSeedOCRLines(Self.lines(Self.other), forPageIndex: 0)
        await searcher._testSeedOCRFastLines(Self.lines(Self.other), forPageIndex: 0)
        let now = await Self.rows(searcher, "Hartwell", page: 0, wholeWord: false)
        #expect(now.count == 1 && now.allSatisfy { $0.snippet.contains("Another page") }, "\(now)")
        #expect(await Self.rows(searcher, "Account number", page: 0, wholeWord: false).isEmpty)
        let turned = CGSize(width: 792, height: 612)
        // Three lines of a few words set no print direction; the padding of a
        // box is in page points, so the turned page's box is another one.
        let after = await Self.rows(searcher, "Hartwell", page: 0, wholeWord: false, size: turned)
        let fresh = await Self.searcher()
        await fresh._testSeedOCRLines(Self.lines(Self.other), forPageIndex: 0)
        await fresh._testSeedOCRFastLines(Self.lines(Self.other), forPageIndex: 0)
        let alone = await Self.rows(fresh, "Hartwell", page: 0, wholeWord: false, size: turned)
        #expect(after == alone && after != now, "\(after)")
    }

    /// A read of the page that fails comes back with no line, while the
    /// page's lines are held or come with the next read.
    static func readThatFailed(on searcher: isolated DocumentSearcher, wholeWord: Bool) -> Bool {
        searcher.ocrMatchingPage(
            lines: [], isFast: false, options: SearchOptions(wholeWord: wholeWord),
            page: OCRLineJoinDirectionTests.blankPage(PrintLayout.letter), pageIndex: 0, spacing: .asListed) == nil
    }

    @Test("A read that failed leaves nothing behind: the next search has the page's matches", arguments: [false, true])
    func afterAReadThatFailed(wholeWord: Bool) async {
        let searcher = await Self.searcher(keeping: true)
        #expect(await Self.readThatFailed(on: searcher, wholeWord: wholeWord))
        for word in ["Hartwell", "Maria Jensen", "100"] {
            let after = await Self.rows(searcher, word, page: 0, wholeWord: wholeWord)
            let alone = await Self.rows(await Self.searcher(), word, page: 0, wholeWord: wholeWord)
            #expect(after == alone, "\(word), whole word \(wholeWord)")
            #expect(!alone.isEmpty, "\(word), whole word \(wholeWord): the page prints it")
        }
    }

    static func keptPages(_ searcher: isolated DocumentSearcher) -> Int { searcher.ocrPageCache.matchingPages.count }

    @Test("Only the checks' own searcher keeps a page made ready; the one of Search and Scan never does")
    func whoKeepsAPage() async {
        let checks = await Self.searcher(keeping: true), search = await Self.searcher()
        for (index, word) in Self.words.enumerated() {
            for wholeWord in [false, true] {
                _ = await Self.rows(checks, word, page: index % 2, wholeWord: wholeWord)
                _ = await Self.rows(search, word, page: index % 2, wholeWord: wholeWord)
                #expect(await Self.keptPages(checks) > 0, "\(word)")
                #expect(await Self.keptPages(search) == 0, "\(word)")
            }
        }
    }

    /// Both kinds of searcher list the same rows, so a run cannot tell which
    /// one the pass makes for a page: its source is read. Another searcher
    /// there would cost the time this one saves and nothing else.
    @Test("The checks' pass makes that searcher for each page, and asks no other")
    func thePassAsksTheOneThatKeeps() throws {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/RedactionEngine/Verification/OutputRecheck.swift")
        let code = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.hasPrefix("//") }
        try #require(code.count > 100, "the pass's source is read")
        let made = code.filter { $0.contains("DocumentSearcher(") || $0.contains("DocumentSearcher.init") }
        #expect(made.count == 1 && made.allSatisfy { $0.contains("keepsMatchingPages: true") }, "\(made)")
        #expect(code.filter { $0.contains("pageSearcher(") && !$0.contains("func ") }
                == ["let searcher = Self.pageSearcher(status, regexTimeoutOverride: regexTimeoutOverride)"])
        let asked = code.filter { $0.contains(".search(") }
        #expect(asked.count == 1 && asked.allSatisfy { $0.hasPrefix("let stream = searcher.search(") }, "\(asked)")
    }

    @Test("A page is made ready once for all its words, one page at a time, and anew when its lines change")
    func madeOnce() throws {
        var cache = OCRPageCache()
        var made = 0
        func ask(_ page: Int, wholeWord: Bool = false, isFast: Bool = false, spacing: DocumentSearcher.OCRSpacing = .asListed, nothing: Bool = false) -> Bool {
            cache.matchingPage(for: OCRPageCache.MatchingKey(
                pageIndex: page, isFast: isFast, spacing: spacing, options: SearchOptions(wholeWord: wholeWord), pageSize: PrintLayout.letter)) {
                made += 1
                return nothing ? nil : DocumentSearcher.OCRMatchingPage.stub
            } != nil
        }
        #expect(ask(0) && ask(0) && made == 1)
        // A page where no word can match is remembered as that.
        #expect(!ask(0, spacing: .hyphensClosed, nothing: true) && !ask(0, spacing: .hyphensClosed) && made == 2)
        #expect(ask(0, wholeWord: true) && ask(0, isFast: true) && ask(0) && made == 4)
        #expect(ask(1) && made == 5)
        #expect(ask(0) && made == 6, "one page is kept at a time")
        cache.insert(Self.lines(Self.other), fast: nil, for: 0, picture: nil)
        #expect(ask(0) && made == 7, "the page was read anew")
        cache.insert(Self.lines(Self.other), fast: nil, for: 3, picture: nil)
        #expect(ask(0) && ask(0) && made == 8)
    }
}

private extension DocumentSearcher.OCRMatchingPage {
    static var stub: Self {
        let reading = Reading(text: "", offsetMap: nil, prepared: SearchCore.preparePage("", options: SearchOptions()), isSkeleton: false)
        return Self(lines: [], spans: [], raw: reading, corrected: reading, options: SearchOptions(), spacing: .asListed, shown: "")
    }
}
