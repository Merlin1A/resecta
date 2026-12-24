import Testing
import Foundation
@testable import RedactionEngine
@testable import ResectaApp

// Scan's uncorrected-only additions count apart from the result cap, under a
// cap of their own: an addition never takes the place of a result the
// corrected reading gives, and past its own cap an addition is dropped while
// the notice shows and the run goes on.

@Suite("SearchState: Scan's additions count apart from the result cap", .tags(.search))
@MainActor
struct SearchStateAdditionsCapTests {

    private func result(_ n: Int, addition: Bool = false) -> SearchResult {
        var r = SearchResult(
            pageIndex: n / 50, normalizedRect: CGRect(x: 0.1, y: 0.02 * CGFloat(n % 50), width: 0.3, height: 0.015),
            matchedText: "(208) 555-\(1000 + n)", contextSnippet: "(208) 555-\(1000 + n)",
            source: .ocr(confidence: 0.9), term: "Phone", piiCategory: .phone)
        r.isUncorrectedReadingAddition = addition
        return r
    }

    @Test("Additions take no place under the cap: 999 corrected results and 5 additions leave room for the 1,000th corrected result, which reaches the cap")
    func additionsTakeNoPlace() {
        let state = SearchState()
        let run = state.beginRun()
        let cap = DocumentSearcher.maxResults
        for n in 0..<(cap - 1) { state.appendResult(result(n), run: run) }
        for n in 0..<5 { state.appendResult(result(cap + n, addition: true), run: run) }
        #expect(!state.resultsAtCap, "the additions are not counted")
        state.appendResult(result(cap - 1), run: run)
        state.flushPendingResults()
        #expect(state.resultsAtCap, "the 1,000th corrected result reaches the cap")
        #expect(state.results.count == cap + 5)
        #expect(state.results.filter { !$0.isUncorrectedReadingAddition }.count == cap)
    }

    private func line(of occurrence: UUID, _ n: Int, addition: Bool = false) -> SearchResult {
        var r = SearchResult(
            pageIndex: 3, normalizedRect: CGRect(x: 0.1, y: 0.02 * CGFloat(n % 50), width: 0.3, height: 0.015),
            matchedText: "(208) 555-0147", contextSnippet: "(208) 555-0147",
            source: .ocr(confidence: 0.9), term: "Phone", piiCategory: .phone, occurrenceID: occurrence)
        r.isUncorrectedReadingAddition = addition
        return r
    }

    @Test("Counted matches reach the limit exactly while additions arrive among them: every counted match is listed, the notice shows, an addition after the limit still takes its own place, and a new counted match past the limit is dropped")
    func countedMatchesReachTheLimitWithAdditions() {
        let state = SearchState()
        let run = state.beginRun()
        state.isSearching = true
        state.totalPages = 40
        state.currentSearchPage = 12
        let cap = DocumentSearcher.maxResults
        var additions = 0
        // 998 one-line counted matches, an addition after every hundredth.
        for n in 0..<(cap - 2) {
            state.appendResult(result(n), run: run)
            if n % 100 == 99 { state.appendResult(result(2000 + n, addition: true), run: run); additions += 1 }
        }
        // An addition over two lines, then the 999th counted match over two lines.
        let addedPair = UUID(), countedPair = UUID()
        state.appendResult(line(of: addedPair, 0, addition: true), run: run)
        state.appendResult(line(of: addedPair, 1, addition: true), run: run)
        additions += 1
        state.appendResult(line(of: countedPair, 2), run: run)
        state.appendResult(line(of: countedPair, 3), run: run)
        #expect(!state.resultsAtCap, "999 counted matches, so the limit is not reached")
        // The 1000th counted match reaches the limit: it is kept and the notice shows.
        state.appendResult(result(cap - 2), run: run)
        #expect(state.resultsAtCap, "the 1,000th counted match reaches the limit")
        // An addition after the limit takes its own place.
        state.appendResult(result(3000, addition: true), run: run)
        additions += 1
        // A new counted match past the limit is dropped.
        state.appendResult(result(cap - 1), run: run)
        state.flushPendingResults()
        let counted = state.results.filter { !$0.isUncorrectedReadingAddition }
        let added = state.results.filter(\.isUncorrectedReadingAddition)
        #expect(SearchState.occurrenceCount(counted) == cap, "every counted match is listed: \(SearchState.occurrenceCount(counted))")
        #expect(counted.count == cap + 1, "the match over two lines is listed whole")
        #expect(!counted.contains { $0.matchedText == "(208) 555-\(1000 + cap - 1)" }, "the new counted match past the limit is dropped")
        #expect(SearchState.occurrenceCount(added) == additions, "every addition is listed: \(SearchState.occurrenceCount(added)) of \(additions)")
        #expect(state.resultsAtCap)
    }

    @Test("Past their own cap, additions are dropped and the notice shows; a corrected result after them is still listed")
    func additionsHaveTheirOwnCap() {
        let state = SearchState()
        let run = state.beginRun()
        let cap = DocumentSearcher.maxResults
        for n in 0..<cap { state.appendResult(result(n, addition: true), run: run) }
        #expect(state.resultsAtCap, "the additions' own cap shows the notice")
        state.appendResult(result(cap, addition: true), run: run)
        state.appendResult(result(cap + 1), run: run)
        state.flushPendingResults()
        #expect(state.results.filter(\.isUncorrectedReadingAddition).count == cap, "an addition past its cap is dropped")
        #expect(state.results.contains { $0.matchedText == "(208) 555-\(1000 + cap + 1)" }, "the corrected result after them is listed")
    }

    @Test("Results listed beside the rest have a limit of their own, the uncorrected reading's among them: past it they are dropped, while an ordinary result and an addition listed in its place are kept")
    func limitsApart() {
        let state = SearchState(), run = state.beginRun(), cap = DocumentSearcher.maxResults
        for n in 0..<(cap - 1) { state.appendResult(result(n).addedBeside(true), run: run) }
        #expect(!state.resultsAtCap, "one place is left")
        state.appendResult(result(cap - 1, addition: true).addedBeside(true), run: run)
        #expect(state.resultsAtCap, "the notice shows once the limit is reached")
        state.appendResult(result(cap).addedBeside(true), run: run)
        state.appendResult(result(cap + 1, addition: true).addedBeside(true), run: run)
        state.appendResult(result(cap + 2, addition: true), run: run)
        state.appendResult(result(cap + 3), run: run)
        state.flushPendingResults()
        #expect(Dictionary(grouping: state.results, by: \.scanLimit).mapValues(\.count)
                == [.addedBeside: cap, .uncorrectedReading: 1, .listed: 1])
        #expect(!state.results.contains { $0.matchedText == "(208) 555-\(1000 + cap)" }, "past the limit: dropped")
        #expect(!state.results.contains { $0.matchedText == "(208) 555-\(1000 + cap + 1)" }, "past the limit: dropped")
        state.clearResults()
        #expect(state.heldApart.isEmpty, "a cleared list starts again")
    }

    @Test("A person's own terms found only without accents have a limit of their own: a name on every page takes no other result's place")
    func withoutAccentsApart() {
        let state = SearchState(), run = state.beginRun(), cap = DocumentSearcher.maxResults
        for n in 0..<cap {
            #expect(!state.resultsAtCap)
            state.appendResult(result(n).foundWithoutAccents(), run: run)
        }
        #expect(state.resultsAtCap, "the notice shows once the limit is reached")
        state.appendResult(result(cap).foundWithoutAccents(), run: run)
        state.appendResult(result(cap + 1).addedBeside(true), run: run)
        state.appendResult(result(cap + 2, addition: true), run: run)
        state.appendResult(result(cap + 3), run: run)
        state.flushPendingResults()
        #expect(Dictionary(grouping: state.results, by: \.scanLimit).mapValues(\.count)
                == [.withoutAccents: cap, .addedBeside: 1, .uncorrectedReading: 1, .listed: 1])
        #expect(!state.results.contains { $0.matchedText == "(208) 555-\(1000 + cap)" }, "past the limit: dropped")
    }
}
