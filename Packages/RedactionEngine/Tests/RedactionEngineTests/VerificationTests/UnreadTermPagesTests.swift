import CoreGraphics
import Foundation
import os
import PDFKit
import Testing
@testable import RedactionEngine

// On which pages the Detection Sweep says that it could not look for a
// person's own term. The rule never leaves out a page that can hold the term:
// a page is left out only where its own text is readable, no picture on it
// holds more, and that text holds none of the term's unread letters. A fact
// that is missing never leaves a page out.

@Suite("The pages where a custom term the sweep cannot read could stand")
struct UnreadTermPagesTests {

    private static let english = "Dear Counsel, please see enclosed the records you requested on Monday."

    // MARK: - Letters

    @Test("A term's unread letters, in every case a page can print them in")
    func letters() {
        func unread(_ text: String) -> Set<Unicode.Scalar> { ReadableLetters.unreadLetters(of: text, by: .accurate) }
        #expect(unread("Łukasz") == ["Ł", "ł"] && unread("ŁUKASZ") == ["Ł", "ł"])
        #expect(unread("Иван") == ["И", "и", "В", "в", "А", "а", "Н", "н"])
        #expect(unread("Μαρία") == ["Μ", "μ", "α", "Α", "ρ", "Ρ", "ί", "Ί"], "µ counts inside a Greek word")
        #expect(unread("\u{1F0}") == ["\u{1F0}", "\u{30C}"], "its capital is a J and a mark")
        #expect(unread("García").isEmpty && unread("Straße").isEmpty && unread("10 Å").isEmpty)
        #expect(ReadableLetters.unreadLetters(of: "García", by: .accurateWithAccents) == ["Í", "í"])
        #expect(ReadableLetters.hidesInAnotherCase("Straße", by: .accurateWithAccents) && !ReadableLetters.hidesInAnotherCase("Straße", by: .accurate),
                "a pattern with ß can match STRASSE")
        #expect(ReadableLetters.hidesInAnotherCase("Yıldız", by: .accurate) && ReadableLetters.hidesInAnotherCase("GROẞE", by: .accurate))
        for text in ["Łukasz", "Иван", "Μαρία", "García", "ILDIZ"] { #expect(!ReadableLetters.hidesInAnotherCase(text, by: .accurate), "\(text)") }
    }

    @Test("Every letter of the alphabets of Europe that is not read counts on a page that prints its word, in any case, composed or not")
    func everyLetter() {
        var words = 0
        for value in [0xC0...0x24F, 0x370...0x52F, 0x1E00...0x1FFF].joined() {
            guard let letter = Unicode.Scalar(UInt32(value)), letter.properties.isAlphabetic else { continue }
            let word = "x\(letter)y"
            let kept = WordsNotLookedFor(scanTerms: [word])
            guard kept.holdsScanTerms else { continue }
            let rule = UnreadTermPages(kept)
            for print in [word, word.uppercased(), word.lowercased(), word.capitalized] {
                for text in [print, print.decomposedStringWithCanonicalMapping, print.precomposedStringWithCanonicalMapping] {
                    #expect(rule.couldStand(in: "\(Self.english) \(text)."), "\(word) as \(text), U+\(String(value, radix: 16))")
                }
            }
            #expect(!rule.couldStand(in: Self.english), "\(word)")
            words += 1
        }
        #expect(words > 850, "\(words) words")
    }

    // MARK: - A page's text

    struct Text: Sendable, CustomTestStringConvertible {
        let terms: [String], patterns: [String], text: String, counts: Bool
        var testDescription: String { "\(terms + patterns) in \(text): \(counts)" }
        init(_ terms: [String] = [], patterns: [String] = [], _ text: String, _ counts: Bool) {
            (self.terms, self.patterns, self.text, self.counts) = (terms, patterns, text, counts)
        }
    }

    static let texts: [Text] = [
        Text(["Łukasz"], "Paid to ŁUKASZ KOWALSKI", true), Text(["ŁUKASZ"], "Paid to Łukasz", true), Text(["Łukasz"], "Paid to Lukasz", false),
        Text(["Benoît"], "Paid to Benoi\u{302}t", true), Text(["Benoît"], "Paid to BENOÎT", true), Text(["Benoît"], "Résumé, El Niño, café", false),
        // Older files store an accent beside its letter.
        Text(["Benoît"], "Paid to Beno\u{2C6}\u{131}t", true), Text(["Dvořák"], "Dvor\u{2C7}\u{E1}k", true),
        Text(["Иван Петров"], "Paid to Beno\u{2C6}\u{131}t", false),
        // Any word with one of its letters; one with none of them does not.
        Text(["Иван Петров"], "Согласие", true), Text(["Иван"], "Ющук", false), Text(["Иван"], "Date: 12 May 2026", false),
        Text(["Иван"], "Paid to \u{FFFD}\u{FFFD}", true),
        Text(["Πέτρος"], "a dose of 50 \u{B5}g", false), Text(["Μαρία"], "a dose of 50 \u{B5}g", true),
        // Turkish ı prints as I in capitals, which is read, and no longer as the saved word.
        Text(["Yılmaz"], "AYDIN YILMAZ", true), Text(["Yıldız"], "Paid to YILDIZ", true), Text(["Yıldız"], "Paid to Smith", false), Text(["Yıldız Çelik"], "ÇELIK", false),
        // İ is taken before small letters are made; a mark beside i as well.
        Text(["İbrahim"], "Paid to İBRAHİM", true), Text(["İbrahim"], "Paid to I\u{307}brahim", true), Text(["İbrahim"], "Paid to Ibrahim", false),
        // Letters stored in their presentation or half-width forms.
        Text(["محمد"], "\u{FEE3}\u{FEA4}\u{FEE4}\u{FEAA}", true), Text(["カナ"], "\u{FF76}\u{FF85}", true),
        // A pattern: any letter it could need.
        Text(patterns: ["[А-Я][а-я]+"], "Петров", true),
        Text(patterns: ["Łu.*"], "Paid to Dvořák", true), Text(patterns: ["Łu.*"], "Paid to Hélène", true), Text(patterns: ["Łu.*"], "Согласие", true),
        Text(patterns: ["Łu.*"], "Résumé, café", true), Text(patterns: ["Łu.*"], "Paid to Lukasz", false), Text(patterns: ["Garc[ií]a"], "Paid to García", true), Text(patterns: ["Garc[ií]a"], Self.english, false),
        Text(["Łukasz"], patterns: ["Garc[ií]a"], "ŁUKASZ", true),
    ]

    @Test("Which texts could hold the term", arguments: texts)
    func text(of page: Text) {
        let words = WordsNotLookedFor(scanTerms: page.terms, scanPatterns: page.patterns)
        #expect(words.holdsScanTerms)
        #expect(UnreadTermPages(words).couldStand(in: page.text) == page.counts)
    }

    // MARK: - The page

    private static func document(_ data: Data) throws -> SendablePDFDocument { SendablePDFDocument(try #require(PDFDocument(data: data))) }

    /// The pages where `term` could stand in `data`, asked of `count` pages.
    private static func pages(_ term: String, in data: Data, count: Int = 1) async throws -> [Int] {
        let source = try document(data)
        return try UnreadTermPages.pages(for: await WordsNotLookedFor(scanTerms: [term]).withTextPages(of: source), in: source, pageCount: count)
    }

    @Test("A page counts unless its own text is readable, no picture on it holds more, and none of the letters is in it")
    func pagesByWhatTheyHold() async throws {
        let name = "Иван Петров"
        #expect(try await Self.pages(name, in: TestFixtures.textPagesPDF([Self.english])).isEmpty)
        let five = [Self.english, "\(Self.english) \(name)", Self.english, "\(Self.english) Согласие", Self.english]
        #expect(try await Self.pages(name, in: TestFixtures.textPagesPDF(five), count: 5) == [1, 3])
        let counted: [(String, Data)] = [
            ("a scan with a stamp", TestFixtures.stampedScanPDF()), ("a scan under a full text layer", TestFixtures.vendorLayerOverScanPDF()),
            ("a letter with a pasted ID", TestFixtures.letterWithImagePDF(width: 741, height: 469)),
            ("a text layer that cannot be read", TestFixtures.garbledLayerOutlinedWordPDF()),
            ("very little text", TestFixtures.sparseHeaderScannedPagePDF()), ("no text", TestFixtures.blankPage()),
        ]
        for (page, data) in counted { #expect(try await Self.pages(name, in: data) == [0], "\(page)") }
        #expect(try await Self.pages(name, in: TestFixtures.letterWithLogoPDF()).isEmpty, "a small logo, a named limit")
        // A pattern with a letter that prints as a plain one in another case.
        let source = try Self.document(TestFixtures.textPagesPDF([Self.english]))
        let hidden = await WordsNotLookedFor(scanPatterns: ["Y[ıi]ld.z"]).withTextPages(of: source)
        #expect(try UnreadTermPages.pages(for: hidden, in: source, pageCount: 1) == [0])
    }

    @Test("A page is judged as Search routes it: each one Search reads by recognition counts")
    func asSearchRoutesIt() async throws {
        let sources = [TestFixtures.textPagesPDF([Self.english]), TestFixtures.stampedScanPDF(), TestFixtures.letterWithImagePDF(width: 741, height: 469),
                       TestFixtures.letterWithLogoPDF(), TestFixtures.garbledLayerOutlinedWordPDF(), TestFixtures.sparseHeaderScannedPagePDF(),
                       TestFixtures.shortTitlePagePDF()]
        var recognised = 0
        for data in sources {
            let document = try Self.document(data), page = try #require(document.document.page(at: 0))
            let status = TextLayerDetector.unreadableForSearch(page) ? TextLayerStatus.sparse : TextLayerDetector.detectTextLayer(page)
            let reports = OSAllocatedUnfairLock(initialState: [PageSearchCoverage]())
            let searcher = DocumentSearcher(textLayerStatusByPage: [0: status])
            await searcher.setPageCoverageSink { report in reports.withLock { $0.append(report) } }
            for await _ in searcher.search(document, mode: .text("Counsel", options: SearchOptions()), progress: { _, _ in }) {}
            // In place of the page's own text, or beside it for its pictures.
            let all = reports.withLock { $0 }
            try #require(!all.isEmpty)
            guard all.contains(where: { $0.route != .textLayer || $0.pictures == .required }) else { continue }
            #expect(try await Self.pages("Иван", in: data) == [0], "\(all)")
            recognised += 1
        }
        #expect(recognised >= 4, "\(recognised) pages read by recognition")
    }

    @Test("What is missing never leaves a page out: no source, a locked one, a page past its end or one that does not open")
    func missingFacts() async throws {
        let words = WordsNotLookedFor(scanTerms: ["Иван"])
        #expect(try UnreadTermPages.pages(for: words, in: nil, pageCount: 3) == [0, 1, 2])
        let two = TestFixtures.textPagesPDF([Self.english, Self.english])
        #expect(try await Self.pages("Иван", in: two, count: 2).isEmpty)
        #expect(try await Self.pages("Иван", in: two, count: 4) == [2, 3])
        // Three pages, one of which does not open: PDFKit says at which place.
        let broken = TestFixtures.brokenSecondPagePDF(term: "ENCLOSED RECORDS"), opened = try #require(PDFDocument(data: broken))
        let unopened = (0..<3).filter { opened.page(at: $0)?.string == nil }
        #expect(unopened.count == 1)
        #expect(try await Self.pages("Иван", in: broken, count: 3) == unopened)
        let open = try #require(PDFDocument(data: two))
        let closed = try #require(open.dataRepresentation(options: [PDFDocumentWriteOption.userPasswordOption: "secret", .ownerPasswordOption: "owner"]))
        let locked = try #require(PDFDocument(data: closed))
        try #require(locked.isLocked)
        let ofLocked = await words.withTextPages(of: SendablePDFDocument(locked))
        #expect(try UnreadTermPages.pages(for: ofLocked, in: SendablePDFDocument(locked), pageCount: 2) == [0, 1])
        // Terms that are read name no page, with or without a source.
        #expect(try UnreadTermPages.pages(for: WordsNotLookedFor(covered: ["Иван"], scanTerms: ["García", "José"]), in: nil, pageCount: 3).isEmpty)
    }

    @Test("A page the check was told nothing about is named, however plain its text")
    func pageNotToldOf() async throws {
        let words = WordsNotLookedFor(scanTerms: ["Иван"])
        let one = try Self.document(TestFixtures.textPagesPDF([Self.english])), two = try Self.document(TestFixtures.textPagesPDF([Self.english, Self.english]))
        #expect(try UnreadTermPages.pages(for: words, in: two, pageCount: 2) == [0, 1], "told of none")
        #expect(try UnreadTermPages.pages(for: await words.withTextPages(of: one), in: two, pageCount: 2) == [1], "told of the first alone")
        #expect(try UnreadTermPages.pages(for: await words.withTextPages(of: nil), in: two, pageCount: 2) == [0, 1], "asked of no source")
        // A run stopped while the pages are asked is told of none it did not come to.
        let stopped = Task { () -> WordsNotLookedFor in
            while !Task.isCancelled { await Task.yield() }
            return await words.withTextPages(of: two)
        }
        stopped.cancel()
        #expect(await stopped.value == words)
    }

    @Test("A cancelled run stops before the next page")
    func cancelled() async throws {
        let document = try Self.document(TestFixtures.textPagesPDF([Self.english]))
        let task = Task { () throws -> [Int] in
            while !Task.isCancelled { await Task.yield() }
            return try UnreadTermPages.pages(for: WordsNotLookedFor(scanTerms: ["Иван"]), in: document, pageCount: 1)
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    // MARK: - The check's row

    private static func sweep(_ output: SendablePDFDocument, source: SendablePDFDocument?, terms: [String]) async -> LayerResult {
        let count = output.document.pageCount
        let request = SearchRecheckRequest(
            record: AppliedSearchRecord(
                query: AppliedSearchQuery(kind: .piiScan(categories: Set(PIICategory.allCases)), options: SearchOptions()), foundCount: 0,
                scanConfiguration: ScanRunConfiguration(thresholdVector: nil, alwaysFlag: terms.map { UserTerm(pattern: $0, isRegex: false) })),
            appliedCount: 0, appliedPages: [], origin: .sweep)
        return await VerificationEngine().runLayer(
            .detectionSweep, outputDocument: output, sourcePageCount: count, regions: [:], sensitiveTerms: [], pipelineMode: .secureRasterization,
            filterDigests: Array(repeating: nil, count: count), perPageModes: Array(repeating: .secureRasterization, count: count),
            appliedSearches: [request], notLookedFor: await WordsNotLookedFor(scanTerms: terms).withTextPages(of: source), sourceDocument: source)
    }

    @Test("The row names the pages by the run's own source: none of them, and it passes")
    func theRow() async throws {
        let output = try Self.document(TestFixtures.textPagesPDF([Self.english, Self.english, Self.english]))
        let plain = await Self.sweep(output, source: output, terms: ["García", "Иван"])
        #expect(plain.status == .pass && plain.pageReferences == nil && !plain.couldNotVerify, "\(plain.status)")
        let source = try Self.document(TestFixtures.textPagesPDF([Self.english, "\(Self.english) ИВАН", Self.english]))
        let named = await Self.sweep(output, source: source, terms: ["García", "Иван"])
        #expect(named.status.isWarn && named.couldNotVerify && named.pageReferences == [1], "\(named.status)")
        #expect(TestFixtures.message(of: named.status)?.contains(WordsNotLookedForCopy.scanTerms) == true)
        #expect(await Self.sweep(output, source: source, terms: ["García"]).status == .pass, "only the second term adds the reason")
        let none = await Self.sweep(output, source: nil, terms: ["Иван"])
        #expect(none.status.isWarn && none.pageReferences == [0, 1, 2], "\(none.status)")
    }

    @Test("A form field's words are not in an export, so a name that stands only there needs no reason")
    func formField() async throws {
        let source = TestFixtures.acroFormPDF(fields: [("applicant", "Garcia"), ("other", "Garcia")])
        let widgets = try #require(PDFDocument(data: source)?.page(at: 0)).annotations.filter { $0.type == "Widget" }
        try #require(widgets.contains { $0.widgetStringValue == "Garcia" })
        let url = try await TestPipeline.processAndExport(source, regions: [:])
        defer { try? FileManager.default.removeItem(at: url) }
        let output = try #require(PDFDocument(url: url))
        #expect(output.page(at: 0)?.annotations.isEmpty == true)
        let row = await Self.sweep(SendablePDFDocument(output), source: try Self.document(source), terms: ["García"])
        #expect(row.status == .pass, "\(row.status)")
    }
}
