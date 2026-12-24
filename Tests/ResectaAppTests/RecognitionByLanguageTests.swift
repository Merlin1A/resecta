import Foundation
import PDFKit
import Testing
import UIKit
@testable import RedactionEngine
@testable import ResectaApp

// What the checks say of a word they cannot read. Text recognition is asked
// for English: the fast reading behind Text Recognition of Each Page returns
// the letters A to Z without their accents, the accurate reading behind the
// Search Re-check and the Detection Sweep returns the accented letters of six
// languages as well, and neither is shown to read other scripts. A name is
// printed twice on a typed page, one copy is covered, and the export is
// checked. A name the accurate reading alone returns is looked for with it,
// so its row reads as for a plain name. A check that looks for a word no
// reading returns says "Could not verify", beside what it reports and never
// in place of it. For words of plain letters nothing changes.

/// Which of the two readings returns a word's letters.
/// `theAccurateOneForWholeWords`: with letters the fast reading does not
/// return as plain ones, so a piece of the word is not known again.
nonisolated enum LettersReadBy: Sendable { case bothReadings, theAccurateOneAlone, theAccurateOneForWholeWords, neither }

nonisolated struct RecognitionScript: CustomTestStringConvertible, Sendable {
    let testDescription: String
    let letters: LettersReadBy
    let name: String
    let line: String

    static let english = all[0]

    static let all: [RecognitionScript] = [
        .init(testDescription: "English", letters: .bothReadings, name: "Maria Jensen", line: "This agreement was signed in Oakland on Monday morning."),
        .init(testDescription: "Japanese", letters: .neither, name: "山田太郎", line: "この契約書は月曜日に東京都内で締結されました。"),
        .init(testDescription: "Chinese", letters: .neither, name: "张小明", line: "本合同由双方于星期一在上海市签订。"),
        .init(testDescription: "Korean", letters: .neither, name: "홍길동", line: "이 계약서는 월요일에 서울에서 서명했습니다."),
        .init(testDescription: "Thai", letters: .neither, name: "สมชายใจดี", line: "สัญญานี้ลงนามที่กรุงเทพมหานครเมื่อวันจันทร์"),
        .init(testDescription: "Hindi", letters: .neither, name: "राजेश कुमार", line: "इस समझौते पर सोमवार को दिल्ली में हस्ताक्षर हुए।"),
        .init(testDescription: "Arabic", letters: .neither, name: "محمد الأحمد", line: "تم توقيع هذا العقد في القاهرة يوم الاثنين."),
        .init(testDescription: "Hebrew", letters: .neither, name: "דוד כהן", line: "הסכם זה נחתם בתל אביב ביום שני."),
        .init(testDescription: "Russian", letters: .neither, name: "Иван Петров", line: "Договор подписан в Москве в понедельник."),
        .init(testDescription: "Greek", letters: .neither, name: "Νίκος Παπαδόπουλος", line: "Η σύμβαση υπογράφηκε στην Αθήνα τη Δευτέρα."),
        .init(testDescription: "Chinese, two single characters", letters: .neither, name: "李 明", line: "本合同由双方于星期一在上海市签订。"),
        // Latin letters with marks: names of the six languages, two of them
        // on an English page, and two names of other languages.
        .init(testDescription: "German, Müller", letters: .theAccurateOneAlone, name: "Müller", line: "Der Vertrag wurde am Montag in Köln unterschrieben."),
        .init(testDescription: "German, Weiß", letters: .theAccurateOneForWholeWords, name: "Weiß", line: "Der Vertrag wurde am Montag in Köln unterschrieben."),
        .init(testDescription: "French, François", letters: .theAccurateOneForWholeWords, name: "François", line: "Le contrat a été signé à Paris le lundi matin."),
        .init(testDescription: "French, Hélène", letters: .theAccurateOneAlone, name: "Hélène", line: "Le contrat a été signé à Paris le lundi matin."),
        .init(testDescription: "Spanish, Núñez", letters: .theAccurateOneAlone, name: "Núñez", line: "El contrato se firmó en Málaga el lunes por la mañana."),
        .init(testDescription: "Portuguese, João", letters: .theAccurateOneAlone, name: "João", line: "O contrato foi assinado em São Paulo na segunda-feira."),
        .init(testDescription: "Italian, Niccolò", letters: .theAccurateOneAlone, name: "Niccolò", line: "Il contratto è stato firmato a Roma lunedì mattina."),
        .init(testDescription: "Polish, Łukasz", letters: .neither, name: "Łukasz", line: "Umowa została podpisana w Łodzi w poniedziałek."),
        .init(testDescription: "Czech, Dvořák", letters: .neither, name: "Dvořák", line: "Smlouva byla podepsána v Praze v pondělí ráno."),
        .init(testDescription: "English page, José", letters: .theAccurateOneAlone, name: "José", line: "This agreement was signed in Oakland on Monday morning."),
        .init(testDescription: "English page, Muñoz", letters: .theAccurateOneAlone, name: "Muñoz", line: "This agreement was signed in Oakland on Monday morning."),
    ]
}

nonisolated struct CoveredName: CustomTestStringConvertible, Sendable {
    nonisolated enum Way: String, Sendable {
        case oneByHand = "one copy boxed by hand"
        case bothByHand = "both copies boxed by hand"
        case oneRow = "one of the two Search rows ticked"
        case bothRows = "both Search rows ticked"
    }
    let script: RecognitionScript
    let way: Way
    var testDescription: String { "\(script.testDescription), \(way.rawValue)" }

    /// Search lists nothing on the Hindi page (its own text lacks some vowel
    /// signs), so no row can be ticked there; the two single characters are
    /// asked by hand alone.
    static let all: [CoveredName] = RecognitionScript.all.flatMap { script -> [CoveredName] in
        let byRow = !["Hindi", "Chinese, two single characters"].contains(script.testDescription)
        let ways: [Way] = switch script.letters {
        case .bothReadings: [.bothByHand, .oneByHand, .oneRow]
        case .theAccurateOneAlone, .theAccurateOneForWholeWords: [.oneByHand, .bothByHand, .oneRow, .bothRows]
        case .neither: byRow ? [.oneByHand, .oneRow] : [.oneByHand]
        }
        return ways.map { CoveredName(script: script, way: $0) }
    }
}

/// One check's row as the results screen has it.
nonisolated struct CheckLine: Equatable, Sendable {
    let title: String, word: String, says: String

    /// The eight rows of an English page, as they were before a check could
    /// say that it cannot read a word (measured on the released version).
    static func english(textRecognition: (String, String) = ("Passed", "No issues found."),
                        searchRecheck: (String, String) = ("Nothing to check", "No searches were applied — the search re-check did not run.")) -> [CheckLine] {
        func passed(_ title: String) -> CheckLine { CheckLine(title: title, word: "Passed", says: "No issues found.") }
        return [
            passed("Leftover Text & Markup"),
            CheckLine(title: "Text Recognition of Each Page", word: textRecognition.0, says: textRecognition.1),
            passed("Boxed Text in the File"), passed("Scripts & Attachments"), passed("Author & File Details"),
            CheckLine(title: "Search Re-check", word: searchRecheck.0, says: searchRecheck.1),
            CheckLine(title: "Detection Sweep", word: "Passed",
                      says: "Ran the detectors on the output — nothing further remains; names and addresses are not swept."),
            passed("Box Fill"),
        ]
    }
    static let stillReadable = ("Needs review", "Text matching your redactions is still readable on page 1 — read by OCR outside every redacted region")
    static let oneRemains = ("Needs review", "Re-ran 1 search — 1 match remains on page 1")
}

@Suite("A check says so when it cannot read a covered word", .serialized, .tags(.search))
@MainActor
struct RecognitionByLanguageTests {

    static let size = CGSize(width: 612, height: 792)
    static let font = UIFont.systemFont(ofSize: 16)
    static let cannot = "Could not verify"
    /// The tops of the two copies of the name, and of the lines between them.
    static let upper: CGFloat = 100, lower: CGFloat = 400, between: [CGFloat] = [200, 300]

    @Test("A name printed twice and covered once, or twice: what the checks say",
          .timeLimit(.minutes(5)), arguments: CoveredName.all)
    func coveredName(_ covered: CoveredName) async throws {
        let script = covered.script
        let coord = try await Self.opened(Self.typedPage(script.name, script.line))
        switch covered.way {
        case .oneByHand: Self.box(script.name, at: Self.upper, on: coord)
        case .bothByHand:
            Self.box(script.name, at: Self.upper, on: coord)
            Self.box(script.name, at: Self.lower, on: coord)
        case .oneRow: try await Self.tickRows(of: script.name, all: false, on: coord)
        case .bothRows: try await Self.tickRows(of: script.name, all: true, on: coord)
        }
        let all = [.bothByHand, .bothRows].contains(covered.way)
        let run = try await Self.checked(coord, name: script.name, lowerCovered: all)
        let text = try run.row("Text Recognition of Each Page"), search = try run.row("Search Re-check")

        switch (script.letters, covered.way) {
        case (.bothReadings, .bothByHand):
            #expect(run.lines == CheckLine.english() && run.headline == "Checks Passed", "\(run.lines) \(run.headline)")
        case (.bothReadings, .oneByHand):
            #expect(run.lines == CheckLine.english(textRecognition: CheckLine.stillReadable) && run.headline == "Needs Review",
                    "\(run.lines) \(run.headline)")
        case (.bothReadings, _):
            #expect(run.lines == CheckLine.english(textRecognition: CheckLine.stillReadable, searchRecheck: CheckLine.oneRemains)
                    && run.headline == "Needs Review", "\(run.lines) \(run.headline)")
        case (.theAccurateOneAlone, .oneByHand):
            // The fast reading returns no accents, so the check asks the
            // accurate one, which every run makes for the Detection Sweep.
            #expect(run.lines == CheckLine.english(textRecognition: CheckLine.stillReadable) && run.headline == "Needs Review",
                    "\(run.lines) \(run.headline)")
            #expect(run.reviewTexts["Text Recognition of Each Page"] == [script.name], "the row can name the word")
        case (.theAccurateOneForWholeWords, .oneByHand):
            #expect(text.word == "Needs review" && run.headline == "Needs Review", "\(run.lines) \(run.headline)")
            #expect(run.reviewTexts["Text Recognition of Each Page"] == [script.name])
            #expect(run.besideAnIssue["Text Recognition of Each Page"] == WordsNotLookedForCopy.covered)
        case (.theAccurateOneForWholeWords, .bothByHand):
            #expect(text.word == Self.cannot && run.headline != "Checks Passed", "\(run.lines) \(run.headline)")
        case (.theAccurateOneAlone, .oneRow), (.theAccurateOneForWholeWords, .oneRow):
            #expect(run.lines == CheckLine.english(textRecognition: CheckLine.stillReadable, searchRecheck: CheckLine.oneRemains)
                    && run.headline == "Needs Review", "\(run.lines) \(run.headline)")
        case (.theAccurateOneAlone, .bothByHand):
            #expect(run.lines == CheckLine.english() && run.headline == "Checks Passed", "\(run.lines) \(run.headline)")
        case (.theAccurateOneAlone, .bothRows), (.theAccurateOneForWholeWords, .bothRows):
            #expect(text.word == "Passed" && search.word == "Passed" && run.headline == "Checks Passed", "\(run.lines) \(run.headline)")
        case (.neither, .oneByHand), (.neither, .bothByHand):
            #expect(text.word == Self.cannot, "\(text)")
            #expect(search.word == "Nothing to check", "\(search)")
            #expect(run.headline != "Checks Passed")
        case (.neither, _):
            #expect(text.word == Self.cannot, "\(text)")
            // With no match left it could not verify; a match it does read
            // stays the issue, and what it could not do stands beside it.
            #expect(search.word == Self.cannot || (search.word == "Needs review" && run.besideAnIssue["Search Re-check"] != nil),
                    "\(search), beside it \(run.besideAnIssue)")
            #expect(run.headline != "Checks Passed")
        }
    }

    /// The words of its rows count, and so do the letters written in it: a
    /// pattern meets the recognised text with its accents, and any of them may
    /// be lost there: "Bûcher" may be read as "Bücher", "GARCÍA" as "GARCIA".
    @Test("A pattern over a name a reading does not return, one copy left printed",
          arguments: [("Иван Петров", #"\p{Lu}\p{Ll}{3} \p{Lu}\p{Ll}{5}\b"#), ("Bûcher", "Bûcher"), ("José", "José"), ("GARCÍA", #"\b\w*[^\x00-\x7F]\w*\b"#)])
    func patternOverANameInOtherLetters(name: String, pattern: String) async throws {
        let coord = try await Self.opened(Self.typedPage(name, "This agreement was signed in Oakland on Monday morning."))
        let listed = try await Self.tickRows(of: pattern, mode: .regex, all: false, on: coord)
        #expect(listed == [name, name])
        let run = try await Self.checked(coord, name: name, lowerCovered: false)
        let text = try run.row("Text Recognition of Each Page"), search = try run.row("Search Re-check")
        // The accented names are asked for without their accents, and found.
        #expect(text.word == (name == "Иван Петров" ? Self.cannot : "Needs review"), "\(text)")
        #expect(search.word == Self.cannot || run.besideAnIssue["Search Re-check"] != nil, "\(search)")
        #expect(run.headline != "Checks Passed")
    }

    @Test("A Scan with a term of the person's own that a check cannot read, every copy covered", arguments: ["Иван Петров", "José", "García"])
    func ownScanTerm(term: String) async throws {
        let coord = try await Self.opened(Self.typedPage(term, "This agreement was signed in Oakland on Monday morning."))
        #expect(coord.userTermsStore.addAlwaysFlag(UserTerm(pattern: term, isRegex: false)) == .saved)
        let listed = try await Self.tickRows(of: "", mode: .piiScan, all: true, on: coord)
        #expect(listed.filter { $0 == term }.count == 2, "\(listed)")
        let run = try await Self.checked(coord, name: term, lowerCovered: true)
        let text = try run.row("Text Recognition of Each Page"), sweep = try run.row("Detection Sweep")
        // Both checks ask for the accented names without their accents, and do
        // not see them; neither reading returns the third.
        let isRead = term != "Иван Петров"
        #expect(text.word == (isRead ? "Passed" : Self.cannot), "\(text)")
        #expect(sweep.word == (isRead ? "Passed" : Self.cannot), "\(sweep)")
        #expect((run.headline == "Checks Passed") == isRead, "\(run.headline)")
    }

    /// A pattern meets the exported page's recognised text with its accents, and
    /// one of them may be lost there, so the check says it could not look.
    @Test("A Scan with a pattern of the person's own, every copy covered: with an accented letter in it the Detection Sweep could not verify, without one it passes",
          arguments: ["Garc[ií]a", "Garc.a"])
    func ownScanPattern(pattern: String) async throws {
        let coord = try await Self.opened(Self.typedPage("García", "This agreement was signed in Oakland on Monday morning."))
        #expect(coord.userTermsStore.addAlwaysFlag(UserTerm(pattern: pattern, isRegex: true)) == .saved)
        let listed = try await Self.tickRows(of: "", mode: .piiScan, all: true, on: coord)
        #expect(listed.filter { $0 == "García" }.count == 2, "\(listed)")
        let run = try await Self.checked(coord, name: "García", lowerCovered: true)
        let sweep = try run.row("Detection Sweep"), hasAccent = pattern.contains("í")
        #expect(sweep.word == (hasAccent ? Self.cannot : "Passed"), "\(sweep)")
        #expect((run.headline == "Checks Passed") == !hasAccent, "\(run.headline)")
    }

    /// The run tells the check which pages have a text that says what stands
    /// on them. Untold, it would name every page of every file.
    @Test("A Scan with a term of the person's own that a check cannot read, in a typed file without one of its letters: every check passes")
    func ownScanTermOfNoPage() async throws {
        let coord = try await Self.opened(Self.typedPage("Maria Jensen", RecognitionScript.english.line))
        #expect(coord.userTermsStore.addAlwaysFlag(UserTerm(pattern: "Иван Петров", isRegex: false)) == .saved)
        Self.box("Maria Jensen", at: Self.upper, on: coord)
        Self.box("Maria Jensen", at: Self.lower, on: coord)
        let run = try await Self.checked(coord, name: "Maria Jensen", lowerCovered: true)
        #expect(run.lines == CheckLine.english() && run.headline == "Checks Passed", "\(run.lines) \(run.headline)")
    }

    @Test("A box drawn too short leaves part of an accented name printed")
    func boxTooShort() async throws {
        let coord = try await Self.opened(Self.typedPage("Núñez", RecognitionScript.english.line))
        Self.shortBox(over: "N", on: coord)
        Self.box("Núñez", at: Self.lower, on: coord)
        let run = try await Self.checked(coord, name: "Núñez", lowerCovered: true, upperCovered: false)
        #expect(try run.row("Text Recognition of Each Page").word == "Needs review", "\(run.lines)")
        #expect(run.reviewTexts["Text Recognition of Each Page"] == ["Núñez"])
        #expect(run.headline == "Needs Review")
    }

    /// "ß" has no accent to take off, so the "eiß" beside a box too short is
    /// not known again as a piece of "Weiß": the reason stays.
    @Test("A box drawn too short over a word with a letter that has no plain form")
    func boxTooShortOverSharpS() async throws {
        let coord = try await Self.opened(Self.typedPage("Weiß", RecognitionScript.english.line))
        Self.shortBox(over: "W", on: coord)
        Self.box("Weiß", at: Self.lower, on: coord)
        let run = try await Self.checked(coord, name: "Weiß", lowerCovered: true, upperCovered: false)
        #expect(try run.row("Text Recognition of Each Page").word != "Passed", "\(run.lines)")
        #expect(run.headline != "Checks Passed")
    }

    /// The answer as it is, for whoever changes the rule for pieces: an "e"
    /// beside the box looks the same as the last letter left printed.
    @Test("A short word beside a covered name that could be its last letter, every copy covered")
    func shortWordBesideAName() async throws {
        let coord = try await Self.opened(Self.typedPage("José e Maria", RecognitionScript.english.line))
        for top in [Self.upper, Self.lower] {
            let name = Self.place(of: "José", at: top).insetBy(dx: -1 / Self.size.width, dy: -4 / Self.size.height)
            coord.redactionState.addRegion(RedactionRegion(id: UUID(), normalizedRect: name, source: .manual), page: 0, undoManager: nil)
        }
        let run = try await Self.checked(coord, name: "José", lowerCovered: true)
        #expect(try run.row("Text Recognition of Each Page").word == "Needs review", "\(run.lines) \(run.reviewTexts)")
    }

    /// The lower box takes in the whole line, so "José" is a covered word
    /// too, and its upper copy stays printed beside the box over the name.
    @Test("An accented word covered in one place and left printed in another, beside a plain name covered in both")
    func accentedWordLeftPrinted() async throws {
        let line = "Maria Jensen José"
        let coord = try await Self.opened(Self.typedPage(line, RecognitionScript.english.line))
        let name = Self.place(of: "Maria Jensen", at: Self.upper).insetBy(dx: -2 / Self.size.width, dy: -4 / Self.size.height)
        coord.redactionState.addRegion(RedactionRegion(id: UUID(), normalizedRect: name, source: .manual), page: 0, undoManager: nil)
        Self.box(line, at: Self.lower, on: coord)
        let run = try await Self.checked(coord, name: "Maria Jensen", lowerCovered: true)
        #expect(try run.row("Text Recognition of Each Page").word == "Needs review", "\(run.lines)")
        #expect(run.reviewTexts["Text Recognition of Each Page"] == ["José"])
    }

    /// Its one letter is Latin, its digits are of a script no reading
    /// returns, so a copy left printed goes unseen.
    @Test("A number of one Latin letter and Arabic digits, covered once and left printed once")
    func digitsOfAnotherScript() async throws {
        let number = "A\u{661}\u{662}\u{663}\u{664}\u{665}\u{666}"
        let coord = try await Self.opened(Self.typedPage(number, RecognitionScript.english.line))
        Self.box(number, at: Self.upper, on: coord)
        let run = try await Self.checked(coord, name: number, lowerCovered: false)
        #expect(try run.row("Text Recognition of Each Page").word == Self.cannot, "\(run.lines)")
        #expect(run.headline != "Checks Passed")
    }

    @Test("Signs and joined letters of an English page change nothing")
    func englishSigns() async throws {
        let signs = "Gri\u{FB03}th 50 \u{B5}g 10 k\u{3A9} 1\u{BA} m\u{B2} Hawai\u{2BB}i 10 \u{C5}"
        let coord = try await Self.opened(Self.typedPage(signs, RecognitionScript.english.line))
        Self.box(signs, at: Self.upper, on: coord)
        Self.box(signs, at: Self.lower, on: coord)
        let run = try await Self.checked(coord, name: signs, lowerCovered: true)
        // The other check of the boxed words says of its own that three of
        // these are too short for it ("50", "10"), so its row is not held here.
        let theirs = ["Text Recognition of Each Page", "Search Re-check", "Detection Sweep"]
        #expect(run.lines.filter { theirs.contains($0.title) } == CheckLine.english().filter { theirs.contains($0.title) }, "\(run.lines)")
    }

    @Test("A covered name inside another printed word is not that name")
    func insideAnotherWord() async throws {
        let coord = try await Self.opened(Self.typedPage("José", "This agreement was signed by Joséphine Dupont on Monday."))
        Self.box("José", at: Self.upper, on: coord)
        Self.box("José", at: Self.lower, on: coord)
        let run = try await Self.checked(coord, name: "José", lowerCovered: true)
        #expect(run.lines == CheckLine.english() && run.headline == "Checks Passed", "\(run.lines) \(run.headline)")
    }

    /// By choice: recognition often drops an accent, so on a
    /// recognised page Search takes accents off both sides, and the accented
    /// terms are asked for the same way. A plain spelling of a covered name
    /// is reported; missing "José" read as "Jose" would be the other choice.
    @Test("The covered name printed without its accents is reported too",
          arguments: [("José", "This agreement was signed by Jose Dupont on Monday."), ("Peña", "El contrato vale la pena para todos.")])
    func plainSpelling(name: String, line: String) async throws {
        let coord = try await Self.opened(Self.typedPage(name, line))
        Self.box(name, at: Self.upper, on: coord)
        Self.box(name, at: Self.lower, on: coord)
        let run = try await Self.checked(coord, name: name, lowerCovered: true)
        #expect(try run.row("Text Recognition of Each Page").word == "Needs review", "\(run.lines)")
        #expect(run.reviewTexts["Text Recognition of Each Page"] == [name])
    }

    @Test("A box over one accented letter alone, on a page full of the plain letter")
    func oneAccentedLetter() async throws {
        let coord = try await Self.opened(Self.typedPage("à", "Give a copy to a friend and a note to a neighbour."))
        Self.box("à", at: Self.upper, on: coord)
        Self.box("à", at: Self.lower, on: coord)
        let run = try await Self.checked(coord, name: "à", lowerCovered: true)
        #expect(try run.row("Text Recognition of Each Page") == CheckLine.english()[1], "\(run.lines)")
    }

    @Test("Checked again, the same file still says what a check could not read")
    func checkedAgain() async throws {
        for (name, word) in [("Müller", "Needs review"), ("山田太郎", Self.cannot)] {
            let coord = try await Self.opened(Self.typedPage(name, RecognitionScript.english.line))
            Self.box(name, at: Self.upper, on: coord)
            let first = try await Self.checked(coord, name: name, lowerCovered: false)
            coord.runVerifyOnly()
            await (try #require(coord.documentState.activePipelineTask, "the second check started")).value
            let ended: VerificationReport? = if case .verified(let report) = coord.documentState.phase { report } else { nil }
            let again = try #require(ended, "the second check ended")
            let layer = try #require(again.layers.first { $0.layer == .ocrCheck })
            #expect(try first.row("Text Recognition of Each Page").word == word)
            #expect(VerificationRowModel(layer: layer, perPageModes: again.perPageModes).outcome.word == word, "\(layer.shortDescription)")
        }
    }

    // MARK: - One run

    private struct Checked {
        let lines: [CheckLine]
        let headline: String
        /// What a check could not do, kept beside the issue it reports.
        let besideAnIssue: [String: String]
        /// The words a check names in its row.
        let reviewTexts: [String: [String]]

        func row(_ title: String) throws -> CheckLine {
            try #require(lines.first { $0.title == title }, "\(title) is in the report: \(lines)")
        }
    }

    /// Redacts, and reads the report: the upper copy must be black in the
    /// file, and the lower one covered or still printed, as the case says.
    private static func checked(_ coord: PipelineCoordinator, name: String, lowerCovered: Bool, upperCovered: Bool = true) async throws -> Checked {
        try #require(!(coord.redactionState.regions[0] ?? []).isEmpty, "the page has a box to apply")
        coord.runFullPipeline(documentOverride: nil)
        await (try #require(coord.documentState.activePipelineTask, "the run started")).value
        let ended: VerificationReport? = if case .verified(let report) = coord.documentState.phase { report } else { nil }
        let report = try #require(ended, "the run ended in \(coord.documentState.phase)")
        let file = try #require(coord.redactionState.outputURL, "the run made a file")
        let upperInk = try darkShare(of: file, in: place(of: name, at: upper))
        let lowerInk = try darkShare(of: file, in: place(of: name, at: lower))
        try #require((upperInk > 0.98) == upperCovered, "the upper copy: \(upperInk)")
        try #require(lowerCovered ? lowerInk > 0.98 : lowerInk > 0.01 && lowerInk < 0.6, "the lower copy: \(lowerInk)")
        var lines: [CheckLine] = [], beside: [String: String] = [:], texts: [String: [String]] = [:]
        for layer in report.layers {
            let row = VerificationRowModel(layer: layer, perPageModes: report.perPageModes)
            lines.append(CheckLine(title: row.title, word: row.outcome.word, says: layer.shortDescription))
            beside[row.title] = layer.couldNotVerifyPart
            texts[row.title] = layer.reviewTermTexts
        }
        return Checked(lines: lines, headline: report.overallStatus.title, besideAnIssue: beside, reviewTexts: texts)
    }

    // MARK: - Pages

    private static func draw(_ name: String, _ line: String) {
        let look: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.black]
        for top in [upper, lower] { (name as NSString).draw(at: CGPoint(x: 72, y: top), withAttributes: look) }
        for top in between { (line as NSString).draw(at: CGPoint(x: 72, y: top), withAttributes: look) }
    }

    private static func typedPage(_ name: String, _ line: String) -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size)).pdfData { context in
            context.beginPage()
            draw(name, line)
        }
    }

    /// The name's place on the page, as a share of it from the lower left.
    private static func place(of name: String, at top: CGFloat) -> CGRect {
        let words = (name as NSString).size(withAttributes: [.font: font])
        return CGRect(x: 72 / size.width, y: 1 - (top + words.height) / size.height,
                      width: words.width / size.width, height: words.height / size.height)
    }

    private static func box(_ name: String, at top: CGFloat, on coord: PipelineCoordinator) {
        let rect = place(of: name, at: top).insetBy(dx: -6 / size.width, dy: -4 / size.height)
        coord.redactionState.addRegion(RedactionRegion(id: UUID(), normalizedRect: rect, source: .manual), page: 0, undoManager: nil)
    }

    /// A box over the first letter of the upper copy alone.
    private static func shortBox(over letter: String, on coord: PipelineCoordinator) {
        let first = place(of: letter, at: upper)
        let short = CGRect(x: first.minX - 0.01, y: first.minY - 0.005, width: first.width + 0.01, height: first.height + 0.01)
        coord.redactionState.addRegion(RedactionRegion(id: UUID(), normalizedRect: short, source: .manual), page: 0, undoManager: nil)
    }

    // MARK: - What the app does

    private static func opened(_ data: Data) async throws -> PipelineCoordinator {
        let loaded = try await PDFImportLoader().load(
            .bytes(data, declaredType: "pdf", door: .files), password: nil, limits: .standard)
        // The person's own Scan terms from a file of the test's own.
        let terms = FileManager.default.temporaryDirectory.appendingPathComponent("letters-terms-\(UUID().uuidString).json")
        let coord = PipelineCoordinator(
            documentState: DocumentState(), redactionState: RedactionState(),
            settingsState: SettingsState(defaults: makeScratchDefaults().0),
            userTermsStore: UserTermsStore(fileURL: terms, legacyDefaults: makeScratchDefaults().0))
        coord.documentState.sourceDocument = loaded.document.document
        coord.documentState.phase = .editing
        coord.documentState.textLayerStatus = loaded.facts.textLayerStatus
        coord.documentState.searchUnreadablePages = loaded.facts.searchUnreadablePages
        return coord
    }

    /// One search, run as the sheet's own button runs it, and its rows
    /// applied: all of them, or the upper one alone. What it listed.
    @discardableResult
    private static func tickRows(of words: String, mode: SearchModeType = .text, all: Bool,
                                 on coord: PipelineCoordinator) async throws -> [String] {
        let session = SearchState()
        session.searchModeType = mode
        session.queryText = words
        coord.redactionState.activeSearch = session
        let before = session.runToken
        SearchRun(searchState: session, redactionState: coord.redactionState, documentState: coord.documentState,
                  toastManager: ToastQueueManager(), settingsState: coord.settingsState,
                  userTermsStore: coord.userTermsStore, searcher: DocumentSearcher(), messageLayerID: nil).trigger()
        let deadline = ContinuousClock.now + .seconds(90)
        while session.runToken == before || session.isSearching || !session.hasCompletedRunSinceClear {
            try #require(ContinuousClock.now < deadline, "the run did not end in 90 seconds")
            try await Task.sleep(for: .milliseconds(20))
        }
        let listed = session.results.map(\.matchedText)
        try #require(!listed.isEmpty, "the search listed no row to tick")
        let top = session.results.indices.max { session.results[$0].normalizedRect.midY < session.results[$1].normalizedRect.midY }
        for i in session.results.indices { session.results[i].isSelected = all || i == top }
        _ = await coord.redactionState.applyFindings(.selectedSearchResults, undoManager: nil, documentState: coord.documentState)
        coord.redactionState.activeSearch = nil
        return listed
    }

    /// The share of dark pixels in `rect` (a share of the page from the lower
    /// left) on the exported file's first page.
    private static func darkShare(of file: URL, in rect: CGRect) throws -> Double {
        let document = try #require(PDFDocument(url: file), "the exported file opens")
        let page = try #require(document.page(at: 0), "it has its page")
        let wide = 1224, high = 1584
        let shown = try #require(page.thumbnail(of: CGSize(width: wide, height: high), for: .cropBox).cgImage, "the page is drawn")
        var pixels = [UInt8](repeating: 255, count: wide * high)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(shown, in: CGRect(x: 0, y: 0, width: wide, height: high))
            return true
        }
        try #require(drawn, "the page is read back")
        let columns = Int(rect.minX * CGFloat(wide))..<Int(rect.maxX * CGFloat(wide))
        let rowsDown = Int((1 - rect.maxY) * CGFloat(high))..<Int((1 - rect.minY) * CGFloat(high))
        var dark = 0
        for y in rowsDown { for x in columns where pixels[y * wide + x] < 128 { dark += 1 } }
        return Double(dark) / Double(max(columns.count * rowsDown.count, 1))
    }
}
