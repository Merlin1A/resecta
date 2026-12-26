import CoreGraphics
import CryptoKit
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// Scan's overlap step keeps one match of each group and the cutoffs are asked
// after it, so a match that the setting leaves out took its whole group with
// it: the date of birth in "Chart 48213 DOB 04/12/1980 12 Main St" was on no
// row. What version 1.4.0 lists stays exactly as it was, row for row, and what
// it left out that way is listed beside it (`DocumentSearcher.matchesLeftOut`),
// marked `isAddedBeside`.

@Suite("Scan lists beside 1.4.0's rows what a match under its cutoff had taken along", .tags(.search))
struct ScanRowsBesideTests {

    // MARK: - Against the lists of 1.4.0

    /// A page, and what version 1.4.0 lists of it at each setting (recorded
    /// from a run of that version): named ones, and random ones of pieces
    /// that overlap, half of them set in, every kind but names.
    struct RecordedPage: Decodable {
        let scan: CourierPageScan
        /// By setting, in the order of `CourierPageScan.settings`.
        let rows: [[Row]]

        struct Row: Decodable {
            let term: String, text: String, isRead: Bool, score: Double?, box: [Double]?

            init(from decoder: any Decoder) throws {
                var parts = try decoder.unkeyedContainer()
                term = try parts.decode(String.self)
                text = try parts.decode(String.self)
                isRead = try parts.decode(Bool.self)
                score = try parts.decode(Double?.self)
                box = try parts.decode([Double]?.self)
            }
        }

        private enum Key: CodingKey { case typed, read, indents, rows }

        init(from decoder: any Decoder) throws {
            let page = try decoder.container(keyedBy: Key.self)
            scan = CourierPageScan(
                typed: try page.decodeIfPresent([String].self, forKey: .typed) ?? [],
                read: try page.decodeIfPresent([String].self, forKey: .read) ?? [],
                indents: try page.decodeIfPresent([Int].self, forKey: .indents) ?? [],
                categories: Set(PIICategory.allCases).subtracting([.name]))
            // A setting that lists what the one before it does is recorded as null.
            rows = try page.decode([[Row]?].self, forKey: .rows).reduce(into: []) { $0.append($1 ?? $0.last ?? []) }
        }
    }

    static let recordedSHA256 = "1842b260428870f5d831f9b180bb67f5bb5e4443bfbfe2c259da455e4a13622a"
    static let recordedCount = 104

    static func recordedPages() throws -> [RecordedPage] {
        let url = try #require(Bundle.module.url(forResource: "scan-rows-1.4.0-vectors", withExtension: "jsonl", subdirectory: "TestResources"))
        let raw = try Data(contentsOf: url)
        #expect(SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined() == recordedSHA256)
        return try String(decoding: raw, as: UTF8.self).split(separator: "\n").map { try JSONDecoder().decode(RecordedPage.self, from: Data($0.utf8)) }
    }

    /// What is wrong with a row for a recorded one, nil for nothing. Its box
    /// is fitted to drawn glyphs, so it may differ by half a point.
    static func difference(_ row: SearchResult, from recorded: RecordedPage.Row) -> String? {
        let name = CourierPageScan.name(row), box = row.normalizedRect
        let wanted = "\(recorded.isRead ? "read" : "typed") \(recorded.term): \(recorded.text.replacingOccurrences(of: "\n", with: " / "))"
        guard name == wanted else { return "\(name) for \(wanted)" }
        guard abs((row.piiConfidence ?? -1) - (recorded.score ?? -1)) < 0.0006 else { return "\(name) scores \(String(describing: row.piiConfidence))" }
        guard let edges = recorded.box else { return row.hasBox ? "\(name) has a box" : nil }
        let off = zip([box.minX, box.minY, box.maxX, box.maxY], edges).map { abs(Double($0) - $1) }.max() ?? 1
        return row.hasBox && off < 0.001 ? nil : "\(name) at \(box) for \(edges)"
    }

    /// The recording's lines, counted from 1, that version 1.4.0 lists
    /// otherwise than the recording (made on macOS) where the phone pattern
    /// takes no line break beside a separator (before iOS 27): on these two
    /// pages the number is broken over a line after a separator, so there
    /// 1.4.0 lists no row at any setting, where the recording has one Phone at
    /// each (measured on the iOS 26.4.1 simulator, both versions side by side).
    static let recordedOtherwiseWithoutLineBreakInPhone: [Int: [[RecordedPage.Row]]] = [66: [[], [], []], 101: [[], [], []]]

    @Test("On recorded pages every row of 1.4.0 is listed as it was, in its order, at three settings")
    func recordedRowsStay() async throws {
        let pages = try Self.recordedPages()
        #expect(pages.count == Self.recordedCount)
        var rowsAsked = 0
        for (index, page) in pages.enumerated() {
            var rows = page.rows
            if !PhoneDetector.toleratesSeparatorSpaces, let otherwise = Self.recordedOtherwiseWithoutLineBreakInPhone[index + 1] {
                #expect(page.rows.map { $0.map(\.term) } == [["Phone"], ["Phone"], ["Phone"]], "line \(index + 1)")
                rows = otherwise
            }
            for (setting, recorded) in zip(CourierPageScan.settings, rows) {
                let listed = try await page.scan.rows(at: setting).filter { !$0.isAddedBeside }
                #expect(listed.count == recorded.count, "\(page.scan) at \(setting): \(listed.map(CourierPageScan.name))")
                for (row, was) in zip(listed, recorded) {
                    let wrong = Self.difference(row, from: was)
                    #expect(wrong == nil, "\(page.scan) at \(setting)")
                }
                rowsAsked += recorded.count
            }
        }
        #expect(rowsAsked > 400, "\(rowsAsked)")
    }

    @Test("On recorded pages every match that clears its cutoff lies in a listed box, and the rows beside are why")
    func recordedPagesLeaveNothingOpen() async throws {
        var matches = 0, openWithoutThem = 0
        for page in try Self.recordedPages() {
            for setting in CourierPageScan.settings {
                let rows = try await page.scan.rows(at: setting)
                let open = try await page.scan.open(rows, at: setting)
                #expect(open.names == [], "\(page.scan) at \(setting): \(rows.map(CourierPageScan.name))")
                matches += open.matches
                let own = rows.filter { !$0.isAddedBeside }
                if own.count < rows.count { openWithoutThem += try await page.scan.open(own, at: setting).names.isEmpty ? 0 : 1 }
            }
        }
        #expect(matches > 600, "\(matches) asked about")
        #expect(openWithoutThem > 60, "\(openWithoutThem) lists leave something open without the rows beside")
    }

    // MARK: - The step itself

    typealias Match = PIIDetector.PIIMatch

    static func match(_ kind: RedactionRegion.PIIKind, _ text: String, in page: String, _ confidence: Double) -> Match {
        Match(text: text, range: (page as NSString).range(of: text), kind: kind, confidence: confidence)
    }

    /// Kinds whose cutoff is asked on the score alone.
    static let cutoffs = PresetThresholdVector(thresholdsByWireName: ["phone": 0.6, "email": 0.9, "ein": 0.6, "passport": 0.6, "address": 0.6])

    static func shown(_ matches: [Match]) -> [String] { matches.map { "\($0.kind) \($0.range.location)+\($0.range.length)" } }

    /// The list as Scan makes it, and what it lists beside it.
    static func lists(_ matches: [Match], page: String) async -> (listed: [Match], beside: [Match]) {
        let searcher = DocumentSearcher()
        await searcher.setThresholdVector(cutoffs)
        let listed = await searcher.gateAndCompose(DetectionOrchestrator.resolveOverlaps(matches).surviving, pageText: page)
        return (listed, await searcher.matchesLeftOut(of: listed, among: matches, assembly: .init(), pageText: page))
    }

    @Test("A winner its cutoff leaves out takes nothing with it: what it held is grouped again without it")
    func winnerLeftOut() async {
        let page = "Ref A1234567 then 555-201-0147 end"
        let winner = Match(text: page, range: NSRange(location: 0, length: 34), kind: .email, confidence: 0.8)
        let passport = Self.match(.passport, "A1234567", in: page, 0.62), phone = Self.match(.phone, "555-201-0147", in: page, 0.7)
        let apart = await Self.lists([winner, passport, phone], page: page)
        #expect(Self.shown(apart.listed) == [], "the e-mail wins the group and is under its cutoff")
        #expect(Self.shown(apart.beside) == ["passport 4+8", "phone 18+12"], "joined only by the winner, each has its own row")
        let number = Match(text: "67 then 555", range: NSRange(location: 10, length: 11), kind: .ein, confidence: 0.61)
        let joined = await Self.lists([winner, passport, phone, number], page: page)
        #expect(Self.shown(joined.beside) == ["phone 4+26"], "a match that clears its cutoff joins them: one row as wide as both")
        let weak = Match(text: number.text, range: number.range, kind: .ein, confidence: 0.59)
        #expect(Self.shown(await Self.lists([winner, passport, phone, weak], page: page).beside) == ["passport 4+8", "phone 18+12"],
                "one that does not clear it joins nothing")
    }

    @Test("A match is listed beside only for a letter or digit no listed row holds, not for a space or a sign")
    func signsAndSpacesAddNothing() async {
        let page = "Call (206) 555-0147. Now A1234567!"
        let phone = Self.match(.phone, "206) 555-0147", in: page, 0.9)
        let wider = Self.match(.ein, "(206) 555-0147. ", in: page, 0.7), further = Self.match(.ein, "0147. Now", in: page, 0.7)
        let searcher = DocumentSearcher()
        await searcher.setThresholdVector(Self.cutoffs)
        func beside(_ match: Match) async -> [String] {
            Self.shown(await searcher.matchesLeftOut(of: [phone], among: [phone, match], assembly: .init(), pageText: page))
        }
        #expect(await beside(wider) == [])
        #expect(await beside(further) == ["ein \(further.range.location)+9"])
    }

    /// Random pages of overlapping matches. The rows beside hold every match
    /// that clears its cutoff and is not held yet, share no character, and
    /// each holds a letter or digit that the list does not.
    @Test("On random matches the list and the rows beside it hold every match that clears its cutoff, and no row adds nothing")
    func randomMatches() async {
        var random = OptionalSpaceMatchTests.Seeded(state: 20_261_218)
        let kinds: [RedactionRegion.PIIKind] = [.address, .phone, .ein, .passport, .email], signs = Array("ab1 2-c,")
        var added = 0
        for number in 0..<3_000 {
            let page = String((0..<70).map { _ in signs.randomElement(using: &random)! })
            let matches = (0..<Int.random(in: 1...9, using: &random)).map { _ -> Match in
                let range = NSRange(location: Int.random(in: 0...50, using: &random), length: Int.random(in: 1...20, using: &random))
                return Match(text: (page as NSString).substring(with: range), range: range, kind: kinds.randomElement(using: &random)!,
                             confidence: Double(Int.random(in: 6...19, using: &random)) / 20)
            }
            let (listed, beside) = await Self.lists(matches, page: page), searcher = DocumentSearcher()
            await searcher.setThresholdVector(Self.cutoffs)
            var clearing: [Match] = []
            for match in matches { clearing += await searcher.gateAndCompose([match], pageText: page) }
            func characters(_ matches: [Match]) -> IndexSet { matches.reduce(into: IndexSet()) { $0.formUnion(IndexSet($1.range)) } }
            func words(_ characters: IndexSet) -> IndexSet { DocumentSearcher.lettersAndDigits(characters, in: page as NSString) }
            let open = words(characters(clearing)).subtracting(characters(listed + beside))
            let addsNothing = beside.filter { characters([$0]).isSubset(of: characters(listed)) }
            let apart = characters(beside).count == beside.map(\.range.length).reduce(0, +)
            guard open.isEmpty, addsNothing.isEmpty, apart else {
                Issue.record("page \(number) '\(page)': \(Self.shown(matches)): \(Self.shown(listed)) beside \(Self.shown(beside))")
                return
            }
            added += beside.count
        }
        #expect(added > 250, "\(added) rows beside")
    }

    @Test("Two thousand overlapping matches that the setting leaves out are judged in time")
    func longRun() async {
        let page = String(repeating: "a1 b2 ", count: 2_000)
        let matches = (0..<2_000).map {
            Match(text: "a1 b2 a1", range: NSRange(location: $0 * 5, length: 8), kind: $0 % 2 == 0 ? .email : .phone, confidence: $0 % 2 == 0 ? 0.8 : 0.6)
        }
        let clock = ContinuousClock(), start = clock.now
        let lists = await Self.lists(matches, page: page)
        #expect(clock.now - start < .seconds(30), "\(clock.now - start)")
        #expect(lists.listed.isEmpty && lists.beside.count == 1_000, "\(lists.listed.count), \(lists.beside.count)")
    }

    // MARK: - Addresses with no range of their own

    /// Two copies of one address over two lines, typed ones with no place in
    /// the text: each match beside the list has its own copy's box.
    @Test("Two assembled copies of one text keep the box of their own lines")
    func copiesKeepTheirBoxes() async throws {
        let lines = ["12 Main St", "Seattle, WA 98101", "", "", "12 Main St", "Seattle, WA 98101"]
        let recognised = lines.enumerated().filter { !$1.isEmpty }.map {
            OCREngine.TextLine(text: $1, normalizedRect: CGRect(x: 0.1, y: 0.9 - 0.03 * Double($0), width: 0.3, height: 0.02), confidence: 1)
        }
        var assembly = await DocumentSearcher().assembledAddressMatches(
            lines: recognised, lineRanges: [], haystack: "no such text", boxOf: { _ in nil })
        let matches = assembly.matches
        try #require(matches.count == 2 && matches.allSatisfy { $0.range.length == 0 })
        let boxes = matches.map { assembly.takePlaced(for: $0, isAdded: true)?.box.rect.minY }
        #expect(Set(boxes).count == 2 && !boxes.contains(nil), "\(boxes)")
    }

    @Test("An address with no range of its own holds every character of its lines, and no other")
    func addressHoldsItsLines() async throws {
        let lines = ["Jane Miller", "12 Main St", "Seattle, WA 98101"], page = lines.joined(separator: "\n") as NSString
        let recognised = lines.enumerated().map {
            OCREngine.TextLine(text: $1, normalizedRect: CGRect(x: $0 == 0 ? 0.6 : 0.1, y: 0.9 - 0.03 * Double($0), width: 0.3, height: 0.02), confidence: 1)
        }
        let assembly = await DocumentSearcher().assembledAddressMatches(
            lines: recognised, lineRanges: lines.map { [page.range(of: $0)] }, haystack: page, boxOf: { _ in nil })
        let address = try #require(assembly.matches.first)
        #expect(address.range.length == 0)
        #expect(assembly.characters(of: address) == IndexSet(12..<22).union(IndexSet(23..<40)))
    }

    /// The address over two lines of a page read by recognition alone has
    /// nothing to add once listed rows touch both lines, as each covers its
    /// whole line; beside typed text a listed row may go as a repeat, so there
    /// the address counts by its characters.
    @Test("An address over lines that listed rows touch is listed beside only where typed text is listed too",
          arguments: [false, true])
    func touchedLines(besideTypedText: Bool) async throws {
        let page = "12 Main St\nSeattle WA 98101\n"
        var assembly = DocumentSearcher.AddressAssembly()
        assembly.blocks = [(DocumentSearcher.TextLayerBox(rect: .zero, textLayerRect: nil), IndexSet(0..<10).union(IndexSet(11..<27)))]
        if !besideTypedText { assembly.wholeLines = [NSRange(location: 0, length: 10), NSRange(location: 11, length: 16)] }
        var address = Match(text: "12 Main St, Seattle WA 98101", range: NSRange(location: 27, length: 0), kind: .address, confidence: 0.8)
        address.block = 0
        let searcher = DocumentSearcher()
        await searcher.setThresholdVector(Self.cutoffs)
        func beside(_ words: [String]) async -> Int {
            await searcher.matchesLeftOut(
                of: words.map { Self.match(.phone, $0, in: page, 0.9) }, among: [address], assembly: assembly, pageText: page).count
        }
        #expect(await beside(["Main", "98101"]) == (besideTypedText ? 1 : 0))
        #expect(await beside(["98101"]) == 1, "its first line is touched by none")
        #expect(await beside(["12 Main St", "Seattle WA 98101"]) == 0)
    }

    /// 1.4.0 gives an address with no box kept at its place the box of the
    /// first address of the same text, here a line above. Its own line is
    /// then under no row, so the address there is listed beside, in its place.
    @Test("An address listed on the line of its first copy is listed beside on its own line", arguments: CourierPageScan.settings)
    func addressOnItsFirstCopysLine(setting: SettingsPreset) async throws {
        let copy = "12 Oak Ave, Foo, WA 98101", lines = [copy, copy + " 48213 12 Main St Kansas"]
        let page = CourierPageScan(read: lines, indents: [0, 24]), rows = try await page.rows(at: setting)
        let names = rows.map(CourierPageScan.name), open = try await page.open(rows, at: setting).names
        #expect(open == [], "\(names)")
        #expect(page.covers(copy, onLine: 1, of: lines, by: rows), "\(names)")
        #expect(!page.covers(copy, onLine: 1, of: lines, by: rows.filter { !$0.isAddedBeside }), "\(names)")
    }

    // MARK: - The limit, and the order

    @Test("A row beside the list counts toward a limit of its own and takes no listed row's place")
    func limitOfTheirOwn() async throws {
        func rows(_ marked: (SearchResult) -> SearchResult) -> [SearchResult] {
            (0..<5).map { _ in
                marked(SearchResult(pageIndex: 0, normalizedRect: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.01), matchedText: "x",
                                    contextSnippet: "x", source: .ocr(confidence: 0.9), term: "Phone", piiCategory: .phone))
            }
        }
        // First the terms found only without their accents: they take no
        // place from the others beside the list either.
        let page = rows { $0.foundWithoutAccents() } + rows { $0.addedBeside(true) } + rows { $0 }
        let (stream, continuation) = AsyncStream<SearchResult>.makeStream()
        var total = 0, additions = 0, added = 0, withoutAccents = 0
        await DocumentSearcher.$resultCapOverride.withValue(3) {
            await DocumentSearcher().emitCappedScan(page, into: continuation, total: &total, additions: &additions, added: &added,
                                                    withoutAccents: &withoutAccents)
        }
        continuation.finish()
        var listed: [SearchResult.ScanLimit] = []
        for await row in stream { listed.append(row.scanLimit) }
        #expect(listed == [.withoutAccents, .addedBeside, .listed].flatMap { Array(repeating: $0, count: 3) })
        #expect(total == 3 && additions == 0 && added == 3 && withoutAccents == 3)
    }

    @Test("On typed lines too, the rows beside do not use up the limit of the list")
    func typedLimit() async throws {
        let page = CourierPageScan(typed: Array(repeating: "PO Box 1185, Acct 123456789", count: 4))
        for limit in [5, 1_000] {
            let rows = try await DocumentSearcher.$resultCapOverride.withValue(limit) { try await page.rows(at: .conservative) }
            #expect(rows.filter { !$0.isAddedBeside }.count == 4 && rows.filter(\.isAddedBeside).count == 4, "at most \(limit)")
        }
    }

    @Test("The list and the rows beside it are in page order, a listed one first where two start together")
    func pageOrder() {
        let page = "a1234567 b1234567 c1234567"
        let listed = [Self.match(.phone, "b1234567", in: page, 1)]
        let beside = ["a1234567", "b1234567", "c1234567"].map { Self.match(.ein, $0, in: page, 1) }
        let order = DocumentSearcher.inPageOrder(listed, beside: beside).map { "\($0.match.text) \($0.isAdded)" }
        #expect(order == ["a1234567 true", "b1234567 false", "b1234567 true", "c1234567 true"])
    }
}
