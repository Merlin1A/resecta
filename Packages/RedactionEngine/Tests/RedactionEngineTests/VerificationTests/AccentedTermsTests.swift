import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// Redacted terms, asked of both readings: the fast one of Text Recognition of
// Each Page, which returns no accents and can lose a line that stands close to
// a box, and the accurate one the run makes for the Detection Sweep. The
// second answer joins the first on Text Recognition's row.

@Suite("Redacted terms are looked for by the accurate reading too")
struct AccentedTermsTests {

    static let terms = [
        SensitiveTerm(text: "José", requiresTokenBoundary: true), SensitiveTerm(text: "Signed by José Núñez"),
        SensitiveTerm(text: "Maria", requiresTokenBoundary: true), SensitiveTerm(text: "Łukasz", requiresTokenBoundary: true),
        SensitiveTerm(text: "Müller", requiresTokenBoundary: true),
    ]

    @Test("One request for whole words and one for the rest; only a term the accurate reading does not return is not asked for")
    func requests() {
        let kinds = AccentedTerms(among: Self.terms).requests.map(\.record.query)
        #expect(kinds == [
            AppliedSearchQuery(kind: .multiTerm(["José", "Maria", "Müller"]), options: SearchOptions(wholeWord: true)),
            AppliedSearchQuery(kind: .multiTerm(["Signed by José Núñez"]), options: SearchOptions(wholeWord: false)),
        ])
        #expect(AccentedTerms(among: [Self.terms[3]]).requests.isEmpty)
        // A plain term is asked for where Text Recognition's own reading
        // looks for it: from three characters on.
        let plain = ["1,250.00", "Jo", "SSN", "4", "Maria Jensen", "ab c"].map { SensitiveTerm(text: $0) }
        #expect(AccentedTerms(among: plain).terms.map(\.text) == ["1,250.00", "SSN", "Maria Jensen", "ab c"])
        // One accented letter alone would be asked for as "a" or "E".
        let short = ["à", "É.", "10é", "Zé", "É. Dupont"].map { SensitiveTerm(text: $0) }
        #expect(AccentedTerms(among: short).terms.map(\.text) == ["Zé", "É. Dupont"], "a row's text is asked for whole")
    }

    @Test("What is asked for leaves the words not looked for; the others stay")
    func leftOut() {
        let words = WordsNotLookedFor(covered: ["José", "Núñez", "Łukasz", "Zé"], searches: [["Иван"]], scanTerms: ["Иван"])
        let left = AccentedTerms(among: Self.terms).leftOut(of: words)
        #expect(left == WordsNotLookedFor(covered: ["Zé", "Łukasz"], searches: [["Иван"]], scanTerms: ["Иван"]))
        #expect(left.covered == ["Zé", "Łukasz"], "no request holds the first, and no reading returns the second")
        #expect(AccentedTerms(among: []).leftOut(of: words) == words)
    }

    @Test("A word whose letters the fast reading does not return as plain ones is asked for whole, and the reason stays")
    func askedForAndStillNamed() {
        let texts = ["Weiß", "François", "Lætitia", "Müller"]
        let accented = AccentedTerms(among: texts.map { SensitiveTerm(text: $0, requiresTokenBoundary: true) })
        #expect(accented.terms.map(\.text) == texts)
        #expect(accented.leftOut(of: WordsNotLookedFor(covered: texts)).covered == ["François", "Lætitia", "Weiß"])
        #expect(Set(ReadableLetters.accented).subtracting(ReadableLetters.accentedReadPlain) == ["ç", "ß", "æ"])
        for letter in ReadableLetters.accentedReadPlain {
            #expect(ReadableLetters.accented.contains(letter), "\(letter): the accurate reading returns it too")
            let plain = TextNormalizer.foldDiacritics(String(letter)).normalized
            #expect(plain.utf8.count == 1, "\(letter) has a plain form, \(plain)")
        }
        #expect(AccentedTerms(among: [SensitiveTerm(text: "Benoît"), SensitiveTerm(text: "Dvořák")]).terms.isEmpty, "no reading returns these")
    }

    static func page(_ index: Int, _ counts: [Int: [String: Int]], route: PageSearchCoverage.Route? = .ocr) -> RecheckObservation {
        RecheckObservation(pageIndex: index, route: route, regexTimedOut: false, counts: counts.mapValues {
            RecheckObservation.Count(remaining: $0.values.reduce(0, +), hitCap: false, perTerm: $0)
        })
    }

    @Test("The answer names the pages and the terms, and says when a page that was read gave none")
    func answers() {
        // Request 0 is the run's own; 1 and 2 are the accented terms'.
        let pages = [
            Self.page(2, [0: [:], 1: ["Müller": 1], 2: ["Signed by José Núñez": 1]]),
            Self.page(0, [0: ["Maria": 4], 1: [:], 2: [:]]),
            Self.page(1, [0: [:], 1: ["José": 2], 2: [:]]),
        ]
        #expect(AccentedTerms.answer(from: pages, at: 1..<3)
                == AccentedTerms.Answer(pages: [1, 2], texts: ["José", "Müller", "Signed by José Núñez"], unanswered: false))
        #expect(AccentedTerms.answer(from: [Self.page(0, [0: [:], 1: [:]])], at: 1..<3).unanswered, "a count is missing")
        #expect(!AccentedTerms.answer(from: [Self.page(0, [:], route: .unopenable), Self.page(1, [0: [:]], route: .ocrSkippedOversize)], at: 1..<3).unanswered,
                "a page not read is named by the check that folds the pass")
        var late = Self.page(0, [0: [:], 1: [:], 2: [:]])
        late.counts[2]?.timedOut = true
        #expect(AccentedTerms.answer(from: [late], at: 1..<3).unanswered)
    }

    // MARK: - The result

    static let sentence = "Text matching your redactions is still readable on"

    static func result(_ status: VerificationStatus, pages: [Int]? = nil, terms: [String]? = nil, couldNot: Bool = false,
                       fragment: Bool = false, part: String? = nil, partPages: [Int]? = nil) -> LayerResult {
        LayerResult(name: "Text Recognition of Each Page", symbolName: "eye", status: status, shortDescription: "before",
                    detailDescription: "", pageReferences: pages, durationSeconds: 1.5, reviewTermTexts: terms, layer: .ocrCheck,
                    couldNotVerify: couldNot, reviewIsFragment: fragment, couldNotVerifyPart: part, couldNotVerifyPartPages: partPages)
    }

    /// The parts of a result the answer may change.
    struct Shape: Equatable {
        var status: VerificationStatus, short: String, pages: [Int]?, terms: [String]?, couldNot = false, fragment = false
        var part: String? = nil, partPages: [Int]? = nil

        init(_ r: LayerResult) {
            (status, short, pages, terms) = (r.status, r.shortDescription, r.pageReferences, r.reviewTermTexts)
            (couldNot, fragment, part, partPages) = (r.couldNotVerify, r.reviewIsFragment, r.couldNotVerifyPart, r.couldNotVerifyPartPages)
        }
        init(review pages: [Int], _ terms: [String], part: String? = nil, partPages: [Int]? = nil) {
            let list = pages.map { String($0 + 1) }.joined(separator: ", ")
            short = "\(AccentedTermsTests.sentence) \(pages.count == 1 ? "page \(list)" : "\(pages.count) pages: \(list)") — read by OCR outside every redacted region"
            (status, self.pages, self.terms, self.part, self.partPages) = (.attention(short), pages, terms, part, partPages)
        }
    }

    @Test("Found: every earlier result becomes what the check's own order says")
    func found() {
        let answer = AccentedTerms.Answer(pages: [1], texts: ["José"])
        func after(_ before: LayerResult) -> Shape { Shape(AccentedTerms.result(before, adding: answer)) }
        #expect(after(Self.result(.pass)) == Shape(review: [1], ["José"]))
        #expect(after(Self.result(.info("fill"), pages: [0])) == Shape(review: [1], ["José"]))
        #expect(after(Self.result(.warn("OCR could not be run on 1 page"), pages: [2], couldNot: true))
                == Shape(review: [1], ["José"], part: "OCR could not be run on 1 page", partPages: [2]))
        // A whole term the check read itself, with the page both name.
        #expect(after(Self.result(.attention("own"), pages: [0, 1], terms: ["Maria", "José"], part: "p", partPages: [3]))
                == Shape(review: [0, 1], ["Maria", "José"], part: "p", partPages: [3]))
        // A part of a term beside a box: the whole term leads.
        #expect(after(Self.result(.attention("beside"), pages: [0], terms: ["Maria"], fragment: true)) == Shape(review: [1], ["José"]))
        let failed = Self.result(.fail("in a box"), pages: [0])
        #expect(after(failed).status == .fail("in a box") && after(failed).pages == [0], "a failure stays the failure")
        for untouched in [Self.result(.skipped), Self.result(.notApplicable("n"))] { #expect(after(untouched) == Shape(untouched)) }
        #expect(AccentedTerms.result(Self.result(.pass), adding: answer).durationSeconds == 1.5)
    }

    @Test("Not found: nothing changes. No answer for a page that was read: could not verify, beside any issue")
    func notFound() {
        let befores = [
            Self.result(.pass), Self.result(.info("fill"), pages: [0]), Self.result(.warn("w"), pages: [2], couldNot: true),
            Self.result(.attention("own"), pages: [0], terms: ["Maria"]), Self.result(.attention("beside"), pages: [0], terms: ["Maria"], fragment: true),
            Self.result(.fail("in a box"), pages: [0]),
        ]
        let reason = WordsNotLookedForCopy.covered
        for before in befores {
            #expect(Shape(AccentedTerms.result(before, adding: AccentedTerms.Answer())) == Shape(before))
            let after = AccentedTerms.result(before, adding: AccentedTerms.Answer(unanswered: true))
            if before.status.isAttention || before.status == .fail("in a box") {
                #expect(after.status == before.status && after.pageReferences == before.pageReferences && after.reviewTermTexts == before.reviewTermTexts)
                #expect(after.couldNotVerifyPart == reason && after.reviewIsFragment == before.reviewIsFragment)
            } else {
                #expect(after.couldNotVerify && after.status.isWarn && after.shortDescription.hasSuffix(reason.dropFirst()), "\(after.status)")
            }
        }
        let twice = Self.result(.warn(reason), couldNot: true)
        #expect(Shape(AccentedTerms.result(twice, adding: AccentedTerms.Answer(unanswered: true))).status == .warn(reason), "said once")
        // Said already behind another reason, where it goes on with a small letter.
        let behind = "OCR could not be run on 1 page; " + reason.prefix(1).lowercased() + reason.dropFirst()
        let still = Self.result(.warn(behind), pages: [2], couldNot: true)
        #expect(Shape(AccentedTerms.result(still, adding: AccentedTerms.Answer(unanswered: true))).status == .warn(behind), "said once")
    }

    // MARK: - The schedule

    static let sweep = SearchRecheckRequest(
        record: AppliedSearchRecord(
            query: AppliedSearchQuery(kind: .piiScan(categories: Set(PIICategory.allCases)), options: SearchOptions()), foundCount: 0),
        appliedCount: 0, appliedPages: [], origin: .sweep)

    @Test("The run asks the pass behind its own requests, and the report has the answer on Text Recognition's row")
    func schedule() async throws {
        let sweep = Self.sweep
        let words = WordsNotLookedFor(covered: ["José"])
        func report(_ own: [SearchRecheckRequest], found: [String: Int], counted: Bool = true,
                    term: String = "José", notLookedFor: WordsNotLookedFor? = nil) async throws -> (VerificationReport, [Int], [String]) {
            let document = try #require(PDFDocument(data: TestFixtures.textPagesPDF(["A page of plain words."])))
            let asked = Asked()
            var events: [String] = []
            let orchestrator = VerificationOrchestrator(outputPassStandIn: { _, requests in
                asked.set(requests.count)
                var counts: [Int: [String: Int]] = [0: [:]]
                if counted, requests.count > 1 { counts[1] = found }
                return PostSequentialBatch(observations: [Self.page(0, counts)], seconds: 0)
            })
            let report = try await orchestrator.run(
                outputDocument: SendablePDFDocument(document), sourcePageCount: 1, regions: [:],
                sensitiveTerms: [SensitiveTerm(text: term, requiresTokenBoundary: true)], pipelineMode: .secureRasterization,
                filterDigests: [nil], perPageModes: [.secureRasterization], perPageFallbackReasons: [nil], appliedSearches: own,
                notLookedFor: notLookedFor ?? words, provisionLayerDocuments: { _ in nil },
                events: { if case .layerFinished(let layer, _, _) = $0 { events.append(layer.rawValue) } })
            return (report, asked.counts, events)
        }
        func text(_ report: VerificationReport) throws -> LayerResult { try #require(report.layers.first { $0.layer == .ocrCheck }) }

        let (left, asked, events) = try await report([sweep], found: ["José": 1])
        #expect(asked == [2], "one pass, one more request")
        #expect(try Shape(text(left)) == Shape(review: [0], ["José"]))
        #expect(events.filter { $0 == VerificationLayer.ocrCheck.rawValue }.count == 1 && events.count == left.layers.count)

        let (clear, _, _) = try await report([sweep], found: [:])
        let passed = try text(clear)
        #expect(!passed.couldNotVerify && !passed.status.isAttention, "\(passed.status)")

        let (silent, _, _) = try await report([sweep], found: [:], counted: false)
        #expect(try text(silent).couldNotVerify)

        // No check has the pass made: the word was looked for by no reading.
        let (none, noneAsked, _) = try await report([], found: ["José": 1])
        #expect(noneAsked.isEmpty)
        #expect(try text(none).couldNotVerify)

        // A plain term the check's own reading did not see on the page.
        let (plain, plainAsked, _) = try await report([sweep], found: ["Maria": 1], term: "Maria", notLookedFor: WordsNotLookedFor())
        #expect(plainAsked == [2])
        #expect(try Shape(text(plain)) == Shape(review: [0], ["Maria"]))
    }

    // MARK: - The whole run, over an export

    /// Six pages, each with a name and the same name again on the line right
    /// above it (the first three) or right below it, and one box a page, over
    /// the first copy and two points past its line: a hair from the letters of
    /// the second. In points from the top of a US Letter page, Helvetica 11.
    static func nameBesideItsBox() throws -> (data: Data, regions: [Int: [RedactionRegion]]) {
        let height: CGFloat = 792, ascent: CGFloat = 10.12, step: CGFloat = 12.65, over: CGFloat = 2
        let font = CTFontCreateWithName("Helvetica" as CFString, 11, nil)
        func line(_ text: String) -> CTLine {
            CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
        }
        let data = NSMutableData()
        var paper = CGRect(x: 0, y: 0, width: 612, height: height)
        let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &paper, nil))
        let name = line("Maria Jensen"), wide = CTLineGetTypographicBounds(name, nil, nil, nil)
        var regions: [Int: [RedactionRegion]] = [:]
        for isAbove in [true, false] {
            for top: CGFloat in [100, 300, 500] {
                let lines = [(name, top), (name, isAbove ? top - step : top + step),
                             (line("Both parties received a copy of it on the same day."), top + 100)]
                context.beginPDFPage(nil)
                for (text, top) in lines {
                    context.textPosition = CGPoint(x: 72, y: height - top - ascent)
                    CTLineDraw(text, context)
                }
                context.endPDFPage()
                let bottom = top + step + (isAbove ? 0 : over)
                regions[regions.count] = [RedactionRegion(
                    id: UUID(), normalizedRect: CGRect(x: 71 / 612, y: 1 - bottom / height, width: (wide + 2) / 612, height: (step + over) / height),
                    source: .manual)]
            }
        }
        context.closePDF()
        return (data as Data, regions)
    }

    @Test("A covered plain name printed again on the line beside its box is named, on every page of the export", .timeLimit(.minutes(5)))
    func nameAgainBesideItsBox() async throws {
        let (source, regions) = try Self.nameBesideItsBox()
        let (url, made) = try await TestPipeline.productionRun(source, mode: .secureRasterization, regions: regions, dpi: 300)
        defer { try? FileManager.default.removeItem(at: url) }
        let output = try #require(PDFDocument(url: url))
        try #require(output.pageCount == 6 && output.string?.contains("Maria") != true, "six pages, pictures alone")
        let report = try await VerificationOrchestrator().run(
            outputDocument: SendablePDFDocument(output), sourcePageCount: 6, regions: regions,
            sensitiveTerms: [SensitiveTerm(text: "Maria Jensen")], pipelineMode: .secureRasterization,
            filterDigests: made.filterDigests, perPageModes: made.perPageModes, perPageFallbackReasons: made.perPageFallbackReasons,
            appliedSearches: [Self.sweep], provisionLayerDocuments: { _ in nil }, events: { _ in })
        let row = try #require(report.layers.first { $0.layer == .ocrCheck })
        // The sentence's end is the check's own; what counts is the pages.
        #expect(row.status.isAttention && row.pageReferences == [0, 1, 2, 3, 4, 5] && row.reviewTermTexts == ["Maria Jensen"],
                "\(row.status) on \(row.pageReferences ?? [])")
    }

    /// A result a box already covered hands its words on (`isAddedWord`). They
    /// are asked of both readings like the box's own: the fast one returns no
    /// accents, so only the accurate one can name this copy.
    @Test("A name with accents that a covered result handed on is named where it is printed again", .timeLimit(.minutes(5)))
    func addedWordWithAccents() async throws {
        let source = TestFixtures.textPagesPDF(["4471 Hélène Müller\n\n\n\nThe letter was sent to Hélène Müller on Monday."], fontSize: 18)
        // Over the first line whole; the second copy stands four lines below.
        // "4471" is under the box alone: named, the box missed its line.
        let paper = CGSize(width: 612, height: 792)
        let box = CGRect(x: 70 / paper.width, y: 1 - 96 / paper.height, width: 300 / paper.width, height: 26 / paper.height)
        let regions = [0: [RedactionRegion(id: UUID(), normalizedRect: box, source: .manual)]]
        let (url, made) = try await TestPipeline.productionRun(source, mode: .secureRasterization, regions: regions, dpi: 300)
        defer { try? FileManager.default.removeItem(at: url) }
        let output = try #require(PDFDocument(url: url))
        try #require(output.pageCount == 1 && output.string?.contains("4471") != true, "one page, a picture alone")
        let report = try await VerificationOrchestrator().run(
            outputDocument: SendablePDFDocument(output), sourcePageCount: 1, regions: regions,
            sensitiveTerms: [SensitiveTerm(text: "4471"), SensitiveTerm(text: "Hélène Müller", isAddedWord: true)],
            pipelineMode: .secureRasterization,
            filterDigests: made.filterDigests, perPageModes: made.perPageModes, perPageFallbackReasons: made.perPageFallbackReasons,
            appliedSearches: [Self.sweep], provisionLayerDocuments: { _ in nil }, events: { _ in })
        let row = try #require(report.layers.first { $0.layer == .ocrCheck })
        #expect(row.status.isAttention && row.pageReferences == [0] && row.reviewTermTexts == ["Hélène Müller"],
                "\(row.status) on \(row.pageReferences ?? []): \(row.reviewTermTexts ?? [])")
    }

    /// How many requests each call of the pass was given.
    private final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var given: [Int] = []
        func set(_ count: Int) { lock.withLock { given.append(count) } }
        var counts: [Int] { lock.withLock { given } }
    }
}
