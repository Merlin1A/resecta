import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// The string search takes a limited amount of text and past it searches for
// nothing. The words of results that a box already covered are added to the
// boxes' own: they must never be the reason that those are not searched for.

@Suite("Added words never push the boxes' own words out of the string search")
struct AddedWordsLimitTests {

    /// Digits: every case form is the same, so a character costs 13 bytes.
    private static let own = SensitiveTerm(text: String(repeating: "4096", count: 35_000))
    private static let added = SensitiveTerm(text: String(repeating: "7315", count: 5_000), isAddedWord: true)

    @Test("Over the limit only with the added words: they are left out, and the others are searched")
    func addedWordsAreLeftOutFirst() {
        let planted = SensitiveTerm(text: "CLASSIFIED")
        let page = Data("CLASSIFIED 731573157315".utf8)
        let all = SensitiveTermAutomaton(validTerms: [Self.added, Self.own, planted])
        #expect(all.leavesOutAddedWords && !all.isDegraded)
        #expect(all.matchedTermTexts(all.tokenFilteredMatches(in: page)) == ["CLASSIFIED"])
        let under = SensitiveTermAutomaton(validTerms: [planted, SensitiveTerm(text: "73157315", isAddedWord: true)])
        #expect(!under.leavesOutAddedWords)
        #expect(Set(under.matchedTermTexts(under.tokenFilteredMatches(in: page))) == ["CLASSIFIED", "73157315"])
    }

    @Test("Over the limit by the boxes' own words, nothing is searched, as before")
    func ownWordsAloneOverTheLimit() {
        let more = SensitiveTerm(text: String(repeating: "2048", count: 5_000))
        #expect(SensitiveTermAutomaton(validTerms: [Self.own, more]).isDegraded)
        #expect(SensitiveTermAutomaton(validTerms: [Self.own, more, Self.added]).isDegraded)
    }

    @Test("The check still names one of the boxes' own words, and says beside it, or alone, that its results may be incomplete")
    func theCheckSaysSo() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("added-words-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try #require(CourierPageScan(typed: ["Account CLASSIFIED"]).document()?.dataRepresentation()).write(to: url)
        let doc = try #require(PDFDocument(url: url))
        for (word, isThere) in [("CLASSIFIED", true), ("CONFIDED", false)] {
            let result = await VerificationEngine().runLayer(
                .binaryStringSearch, outputDocument: SendablePDFDocument(doc), sourcePageCount: 1, regions: [:],
                sensitiveTerms: [SensitiveTerm(text: word), Self.own, Self.added], pipelineMode: .secureRasterization,
                filterDigests: [nil], perPageModes: [.secureRasterization])
            // Beside a word that is still readable, the limit stands in the
            // row's second part (`LayerResult.couldNotVerifyPart`).
            let said = "\(result.status) \(result.couldNotVerifyPart ?? "")"
            #expect(said.contains(VerificationEngine.termLimitSentence), "\(said.prefix(300))")
            #expect(said.contains("still readable") == isThere, "\(said.prefix(300))")
            #expect((result.reviewTermTexts ?? []) == (isThere ? [word] : []))
            #expect(result.couldNotVerify != isThere, "alone it is the row's own verdict, beside an issue its second part")
        }
    }
}
