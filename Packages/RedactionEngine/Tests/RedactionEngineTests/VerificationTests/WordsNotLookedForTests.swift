import CoreGraphics
import Foundation
import Testing
@testable import RedactionEngine

// A check that looks for a word its reading does not return says "Could not
// verify". Three parts: which letters each reading returns, which of a run's
// words are kept as not looked for, and what the reason does to each check's
// row. The row's rule: the reason turns a pass or a note into "Could not
// verify", stands beside every other reason, a warning, a failure or a match
// to review, and takes no page, no term and no sentence away.

@Suite("Words a check cannot look for")
struct WordsNotLookedForTests {

    // MARK: - Letters

    static let plain = [
        "Maria Jensen", "O\u{2019}Brien", "123-45-6789", "jane.doe@example.com", "Gri\u{FB03}th", "50 \u{B5}g", "\u{3BC}m",
        "10 k\u{3A9}", "\u{394}t", "\u{3B2}2", "\u{3B1}-tocopherol", "\u{3B1}, \u{3B2}, \u{3B3}", "1\u{BA}", "M\u{AA}", "m\u{B2}",
        "\u{BD}", "\u{2460}", "\u{2163}", "Hawai\u{2BB}i", "10 \u{C5}", "10 \u{212B}", "\u{1D404}\u{1D42C}", "\u{2139}\u{FE0F}",
        "Johan\u{AD}son", "\u{A7} 4 \u{2014} \u{A9} 2026\u{2122} \u{20AC}5 \u{2022} \u{2026}", "\u{1F600}", "",
    ]
    static let accurateAlone = [
        "M\u{FC}ller", "Wei\u{DF}", "Fran\u{E7}ois", "H\u{E9}l\u{E8}ne", "N\u{FA}\u{F1}ez", "Jo\u{E3}o", "Niccol\u{F2}",
        "Jos\u{E9}", "Jose\u{301}", "caf\u{E9}", "\u{DC}BER", "Maria Mu\u{F1}oz",
    ]
    static let neither = [
        "山田太郎", "张小明", "李 明", "明", "홍길동", "สมชายใจดี", "राजेश कुमार", "محمد الأحمد", "דוד כהן", "Иван Петров", "Νίκος",
        "\u{141}ukasz", "Dvo\u{159}\u{E1}k", "Nguy\u{1EC5}n", "\u{D8}ystein", "\u{C5}sa", "\u{661}\u{662}\u{663}", "\u{967}\u{968}",
        "Invoice for Иван", "二\u{3007}二六", "\u{152}uvre", "Lac\u{153}ur", "Beno\u{EE}t",
    ]

    @Test("Each reading's letters: the fast one returns A to Z, the accurate one six languages' accents as well")
    func letters() {
        func unread(_ text: String, _ reading: ReadableLetters.Reading) -> Bool {
            ReadableLetters.holdsUnreadableLetter(in: text, by: reading)
        }
        for text in Self.plain {
            #expect(!unread(text, .fast) && !unread(text, .accurate), "\(text)")
        }
        for text in Self.accurateAlone {
            #expect(unread(text, .fast) && !unread(text, .accurate), "\(text)")
        }
        for text in Self.neither {
            #expect(unread(text, .fast) && unread(text, .accurate), "\(text)")
        }
    }

    @Test("Every plain letter, digit and sign alone and inside a word, and every accented letter of the list")
    func everyReadableLetter() {
        let signs = "\u{2018}\u{2019}\u{201C}\u{201D}\u{2013}\u{2014}\u{2026}\u{2022}\u{A7}\u{B6}\u{A9}\u{AE}\u{2122}\u{B0}\u{B1}\u{D7}\u{F7}\u{20AC}\u{A3}\u{A5}\u{BC}\u{BD}\u{BE}\u{B9}\u{B2}\u{B3}\u{B5}\u{BA}\u{AA}\u{A1}\u{BF}\u{AB}\u{BB}\u{B4}\u{B7}\u{A0}\u{AD}\u{200B}\u{FB00}\u{FB01}\u{FB02}\u{FB03}\u{FB04}\u{2116}\u{2192}\u{2713}"
        let plain = (UInt8(0x20)...0x7E).map { String(UnicodeScalar($0)) } + signs.unicodeScalars.map { String($0) }
        for sign in plain {
            for text in [sign, "a\(sign)b", "1\(sign)2"] {
                #expect(!ReadableLetters.holdsUnreadableLetter(in: text, by: .fast), "\(text.debugDescription)")
                #expect(!ReadableLetters.holdsUnreadableLetter(in: text, by: .accurate), "\(text.debugDescription)")
            }
        }
        #expect(ReadableLetters.accented.count == 26)
        for letter in ReadableLetters.accented {
            for text in ["x\(letter)", "x\(letter.uppercased())"] where text != "xSS" {
                #expect(!ReadableLetters.holdsUnreadableLetter(in: text, by: .accurate), "\(text)")
                #expect(ReadableLetters.holdsUnreadableLetter(in: text, by: .fast), "\(text)")
            }
        }
    }

    // MARK: - The value

    @Test("A run whose words hold readable letters alone keeps nothing")
    func nothingKept() {
        #expect(WordsNotLookedFor(covered: Self.plain, placedBySearch: Self.plain + Self.accurateAlone,
                                  searches: [Self.plain, Self.accurateAlone], scanTerms: Self.plain + ["José", "Müller", "Muñoz"]) == WordsNotLookedFor())
    }

    @Test("A person's own Scan term and a search by pattern keep their accents: a word that may be read without them counts there, not in a typed search")
    func comparedWithAccents() {
        let words = ["García", "José", "Sánchez", "Hélène", "Müller"]
        #expect(WordsNotLookedFor(searches: [words], scanTerms: words) == WordsNotLookedFor(scanTerms: ["García", "Hélène", "Sánchez"]))
        #expect(WordsNotLookedFor(scanTerms: words).scanTerms.count == 3)
        let typed = WordsNotLookedFor(placedBySearch: words, searches: [words])
        #expect(typed == WordsNotLookedFor())
        // Each pattern counts once: by a letter written in it, or by the
        // words of its rows, which may no longer match without the accent.
        let quiet = [["J.*", "José"], ["José"], ["Garc[ié]a"], ["x+"]]
        #expect(WordsNotLookedFor(patterns: quiet) == WordsNotLookedFor())
        for pattern in ["Bûcher", "GARCÍA", "Garc[ií]a", "[À-ÿ]+"] { #expect(WordsNotLookedFor(patterns: [[pattern]]).searches == [pattern]) }
        for pattern in [#"\w*[^\x00-\x7F]\w*"#, "S[^a-z]nchez", #"S\u00E1nchez"#, "S[é-ú]nchez", "S.nchez"] {
            #expect(WordsNotLookedFor(patterns: [[pattern, "Sánchez", "Иван"]]).searches == ["Sánchez"], "\(pattern)")
        }
        #expect(WordsNotLookedFor(placedByPattern: words).covered == ["García", "Hélène", "Sánchez"])
        #expect(ReadableLetters.accentedAsPrinted.count == 16)
        for letter in ReadableLetters.accented {
            for text in ["x\(letter)", "x\(letter.uppercased())"] where text != "xSS" {
                #expect(ReadableLetters.holdsUnreadableLetter(in: text, by: .accurateWithAccents)
                        == !ReadableLetters.accentedAsPrinted.contains(letter), "\(text)")
            }
        }
    }

    @Test("One Latin letter alone does not count under a box; in a row it does, and one letter of another script always does")
    func oneLatinLetter() {
        let alone = ["\u{D8}", "\u{FC}", "\u{FE}", "\u{D8}12", "10\u{C5}", "\u{C9}.", "(\u{E0})"]
        #expect(WordsNotLookedFor(underBoxes: alone + ["Dupont", "12", "mm"]) == WordsNotLookedFor())
        #expect(WordsNotLookedFor(covered: alone).covered.count == alone.count)
        #expect(WordsNotLookedFor(covered: ["\u{C9}. Dupont"]).covered == ["\u{C9}. Dupont"], "a row is looked for as one text")
        for word in ["\u{141}u", "Z\u{E9}", "李", "И.", "\u{D8}12\u{E5}", "A\u{661}\u{662}\u{663}", "\u{661}"] {
            #expect(WordsNotLookedFor(underBoxes: [word]).covered == [word])
        }
    }

    @Test("A word a typed search placed is left to the Search Re-check when its reading returns it, and only then")
    func placedBySearch() {
        #expect(WordsNotLookedFor(placedBySearch: ["José", "Иван"]).covered == ["Иван"])
        // The same word under a hand-drawn box, or from a Scan.
        #expect(WordsNotLookedFor(covered: ["José"], placedBySearch: ["José"]).covered == ["José"])
        let kept = WordsNotLookedFor(searches: [["Jensen"], ["Jensen", "Иван", "Пётр"], ["José"], ["山田"]], scanTerms: ["José", "Иван", "Иван"])
        #expect(kept.searches == ["Иван", "山田"], "one for each search")
        #expect(kept.scanTerms == ["Иван"])
    }

    // MARK: - The rows

    /// A check's row, as far as the reason may touch it.
    struct Row { let status: VerificationStatus, pages: [Int]?, terms: [String]?, part: String?, partPages: [Int]? }

    static func words(_ status: VerificationStatus) -> String {
        switch status {
        case .fail(let m), .warn(let m), .info(let m), .attention(let m), .notApplicable(let m): m
        case .pass, .skipped: ""
        }
    }

    static func kind(_ status: VerificationStatus) -> String {
        switch status {
        case .fail: "fail"
        case .warn: "warn"
        case .info: "note"
        case .attention: "review"
        case .notApplicable: "nothing"
        case .pass: "pass"
        case .skipped: "skipped"
        }
    }

    /// `text` as it stands in front of another part: without a final stop.
    static func stem(_ text: String) -> String { text.hasSuffix(".") ? String(text.dropLast()) : text }

    /// Holds the row with the reason to the rule above against the same row
    /// without it. An issue keeps its status, its pages and its terms, and
    /// its sentence stays whole at the front.
    static func holdsTheRule(_ before: Row, _ after: Row, reason: String, _ name: String) {
        // Its first letter is a capital only where the sentence stands first.
        let reason = String(stem(reason).dropFirst()), said = words(before.status), says = words(after.status)
        switch before.status {
        case .pass, .info:
            #expect(after.status.isWarn && says.contains(reason), "\(name): \(after.status)")
        case .warn:
            #expect(after.status.isWarn && says.contains(stem(said)) && says.contains(reason), "\(name): \(after.status)")
            #expect(after.pages == before.pages, "\(name)")
        default:
            #expect(kind(after.status) == kind(before.status) && says.hasPrefix(said), "\(name): \(after.status)")
            #expect(after.pages == before.pages && after.terms == before.terms, "\(name)")
            #expect(after.part?.contains(reason) == true, "\(name): \(after.part ?? "nil")")
            if let earlier = before.part {
                #expect(after.part?.contains(stem(earlier)) == true, "\(name): \(after.part ?? "nil")")
            }
            #expect(after.partPages == (before.partPages ?? []), "\(name)")
        }
    }

    static let unread = WordsNotLookedFor(covered: ["Иван"], searches: [["Иван"]], scanTerms: ["Иван"])

    @Test("Text Recognition of Each Page: the reason beside every pair of page results")
    func textRecognitionRows() {
        let buckets: [VerificationEngine.PageOCRBucket] = [
            .sensitiveTermInRegion, .textInRegionSecureRaster, .sensitiveTermOutsideRegions, .sensitiveTermFragmentBesideRegion,
            .fillArtifactInRegion, .textOutsideRegionsOnly, .unmappable, .unchecked, .clean,
        ]
        func row(_ a: VerificationEngine.PageOCRBucket, _ b: VerificationEngine.PageOCRBucket, _ words: WordsNotLookedFor) -> (Row, Bool) {
            let r = VerificationEngine.foldLayer2PageOutcomes(
                [(1, a), (2, b)], pipelineMode: .secureRasterization, documentHasRegions: true,
                reviewTermsByPage: [1: ["Jane"], 2: ["Jane"]], notLookedFor: words)
            return (Row(status: r.0, pages: r.1, terms: r.2, part: r.6, partPages: r.7), r.3)
        }
        var pairs = 0
        for a in buckets {
            for b in buckets {
                let before = row(a, b, WordsNotLookedFor(covered: ["Jane"], searches: [["Иван"]], scanTerms: ["Иван"]))
                let plain = row(a, b, WordsNotLookedFor())
                #expect(before.0.status == plain.0.status, "the words of another check are not this one's")
                let after = row(a, b, Self.unread)
                Self.holdsTheRule(before.0, after.0, reason: WordsNotLookedForCopy.covered, "\(a), \(b)")
                #expect(after.1 == after.0.status.isWarn, "\(a), \(b): a warning here says the check could not verify")
                pairs += 1
            }
        }
        #expect(pairs == 81)
    }

    @Test("Search Re-check: the reason beside each result, and no search's line is marked unchecked")
    func searchRecheckRows() {
        let shortfall = [SearchRecheck.Shortfall(page: 0, displayText: "Иван")]
        let noBox = SearchRecheck.Unboxed(count: 1, pages: [1])
        var rows = 0
        for remaining in [0, 1] { for opens in [true, false] { for ran in [true, false] { for unreadPages in [[], [1]] {
            for (partly, none) in [([], nil), (shortfall, nil), ([], noBox)] as [([SearchRecheck.Shortfall], SearchRecheck.Unboxed?)] {
                let pages = [
                    RecheckObservation(pageIndex: 0, route: .textLayer, regexTimedOut: false,
                                       counts: [0: UnfinishedRunTests.count(remaining)], textLayerRead: true),
                    RecheckObservation(pageIndex: 1, route: opens ? .textLayer : .unopenable, regexTimedOut: false,
                                       counts: opens ? [0: UnfinishedRunTests.count(0)] : [:], textLayerRead: opens),
                ]
                func outcome(_ words: WordsNotLookedFor) -> SearchRecheck.Outcome {
                    SearchRecheck.fold(requests: [TestFixtures.textRequest("Иван")], observations: pages, pageCount: 2, shortfalls: partly,
                                       coverageRan: ran, coverageUnreadPages: unreadPages, unboxed: none, notLookedFor: words)
                }
                let before = outcome(WordsNotLookedFor(covered: ["Иван"], scanTerms: ["Иван"])), after = outcome(Self.unread)
                let name = "\(remaining) left, opens \(opens), compared \(ran), unread \(unreadPages), \(partly.count), \(none != nil)"
                func row(_ o: SearchRecheck.Outcome) -> Row {
                    Row(status: o.status, pages: o.pageReferences, terms: o.reviewTermTexts, part: o.partSentence, partPages: o.partPages)
                }
                Self.holdsTheRule(row(before), row(after), reason: WordsNotLookedForCopy.searches(1, of: 1), name)
                #expect(after.queryLines == before.queryLines && after.queryLines?.first?.unchecked == false, "\(name)")
                // The results screen shows this check's own sentence for a
                // match that remains, so the sentence holds the reason too.
                if remaining == 1, partly.isEmpty {
                    #expect(Self.words(after.status).contains(WordsNotLookedForCopy.searches(1, of: 1)), "\(name)")
                }
                rows += 1
            }
        } } } }
        #expect(rows == 48)
    }

    @Test("Detection Sweep: the reason beside each result")
    func detectionSweepRows() {
        func scan(_ categories: Set<PIICategory>, _ origin: SearchRecheckRequest.Origin) -> SearchRecheckRequest {
            SearchRecheckRequest(
                record: AppliedSearchRecord(query: AppliedSearchQuery(kind: .piiScan(categories: categories), options: SearchOptions()), foundCount: 0),
                appliedCount: 1, appliedPages: [0], origin: origin)
        }
        func item(_ category: PIICategory) -> RecheckObservation.RemainingItem {
            RecheckObservation.RemainingItem(pageIndex: 0, category: category, normalizedRect: CGRect(x: 0.1, y: 0.5, width: 0.2, height: 0.04),
                                             matchedText: "123-45-6789")
        }
        let requests = [scan([.ssn], .applied), scan(Set(PIICategory.allCases), .sweep)]
        var kinds: [String] = [], itemRows = 0
        for (yours, others) in [([], []), ([], [item(.email)]), ([item(.ssn)], [])] as [([RecheckObservation.RemainingItem], [RecheckObservation.RemainingItem])] {
            for opens in [true, false] {
                func counts(_ items: [RecheckObservation.RemainingItem]) -> RecheckObservation.Count {
                    RecheckObservation.Count(remaining: items.count, hitCap: false, perTerm: [:], timedOut: false, items: items)
                }
                let pages = [
                    RecheckObservation(pageIndex: 0, route: .textLayer, regexTimedOut: false, counts: [0: counts(yours), 1: counts(others)], textLayerRead: true),
                    RecheckObservation(pageIndex: 1, route: opens ? .textLayer : .unopenable, regexTimedOut: false,
                                       counts: opens ? [0: counts([]), 1: counts([])] : [:], textLayerRead: opens),
                ]
                func row(_ words: WordsNotLookedFor) -> Row {
                    let o = DetectionSweep.fold(requests: requests, observations: pages, pageCount: 2, notLookedFor: words)
                    return Row(status: o.status, pages: o.pageReferences, terms: o.reviewTermTexts, part: o.partSentence, partPages: o.partPages)
                }
                let before = row(WordsNotLookedFor(covered: ["Иван"], searches: [["Иван"]]))
                Self.holdsTheRule(before, row(Self.unread), reason: WordsNotLookedForCopy.scanTerms, "\(yours.count), \(others.count), opens \(opens)")
                kinds.append(Self.kind(before.status))
                // A custom term is on every file of the person who saved it,
                // so there the possible items keep their place in the row.
                let outcome = DetectionSweep.fold(requests: requests, observations: pages, pageCount: 2, notLookedFor: Self.unread)
                let named = !others.isEmpty && opens
                #expect(outcome.possibleItemPages == (named ? [0] : nil))
                if named {
                    #expect(Self.words(outcome.status).contains("1 possible item on page 1; \(WordsNotLookedForCopy.scanTerms)"), "\(outcome.status)")
                    #expect(outcome.pageReferences == nil, "no page was left unchecked")
                    itemRows += 1
                }
                #expect(DetectionSweep.fold(requests: requests, observations: pages, pageCount: 2).possibleItemPages == nil)
            }
        }
        #expect(kinds == ["pass", "warn", "note", "warn", "review", "review"])
        #expect(itemRows == 1)
    }

    // MARK: - The sentences

    @Test("The sentences on screen, word for word")
    func sentences() {
        #expect(WordsNotLookedForCopy.covered
                == "Could not look for some covered words: this check cannot read some of their letters. Look for them on the exported pages yourself.")
        #expect(WordsNotLookedForCopy.scanTerms == "could not look for some of your custom terms: this check cannot read some of their letters")
        // The Search Re-check's says how many of the searches it means.
        #expect(WordsNotLookedForCopy.searches(1, of: 1) == "could not check it: this check cannot read some of its letters")
        #expect(WordsNotLookedForCopy.searches(2, of: 2) == "could not check them: this check cannot read some of their letters")
        #expect(WordsNotLookedForCopy.searches(1, of: 3) == "could not check 1 of them: this check cannot read some of its letters")
        #expect(WordsNotLookedForCopy.searches(2, of: 3) == "could not check 2 of them: this check cannot read some of their letters")
    }

    @Test("The covered words' sentence begins with a capital alone, and goes on small after another reason")
    func coveredWordsAfterAnotherReason() {
        func row(_ first: VerificationEngine.PageOCRBucket) -> String {
            Self.words(VerificationEngine.foldLayer2PageOutcomes(
                [(1, first), (2, .clean)], pipelineMode: .secureRasterization, documentHasRegions: true, notLookedFor: Self.unread).0)
        }
        #expect(row(.clean) == WordsNotLookedForCopy.covered)
        #expect(row(.unchecked) == "OCR could not be run on 1 page; could not look for some covered words: "
                + "this check cannot read some of their letters. Look for them on the exported pages yourself.")
        #expect(CheckRowComposition.join(["Could not inspect metadata", "Could not inspect metadata"])
                == "Could not inspect metadata; Could not inspect metadata", "no other sentence changes")
    }
}
