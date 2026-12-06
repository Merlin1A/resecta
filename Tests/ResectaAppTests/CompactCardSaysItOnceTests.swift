import Testing
import Foundation
import CoreGraphics
import SwiftUI
import RedactionEngine
@testable import ResectaApp

// The small card says it once. The result set's first "Marked" receipt is
// the reminder that nothing is redacted until Redact; once it has been
// drawn, a later Apply from the card holds the receipt back, says
// "Applied" and taps. Applies from the full sheet always post. The card's
// count is one centred line under the row, and a dimmed Apply says why on
// that same line; never both. Its arrows stay up and down, as the search
// bar's.

/// A test's clock.
private final class CardTestClock {
    var now = ContinuousClock.now
    func advance(_ seconds: Double) { now = now.advanced(by: .seconds(seconds)) }
}

/// What the closures record: the spoken lines and the taps.
private final class CardTestRecord {
    var lines: [String] = []
    var taps = 0
}

@Suite("The card says it once", .tags(.search))
@MainActor
struct CompactCardSaysItOnceTests {

    static let marked1 = "Marked 1 for redaction. Not redacted until you tap Redact."

    /// A queue on a test's clock, with VoiceOver and Switch Control off and
    /// the spoken lines recorded.
    private func queue(_ clock: CardTestClock, _ record: CardTestRecord) -> ToastQueueManager {
        let mgr = ToastQueueManager()
        mgr.now = { clock.now }
        mgr.voiceOverRunning = { false }
        mgr.switchControlRunning = { false }
        mgr.postAnnouncement = { record.lines.append($0) }
        return mgr
    }

    @discardableResult
    private func apply(
        card: Bool, _ applied: Int, _ covered: Int,
        _ search: SearchState, _ mgr: ToastQueueManager, _ record: CardTestRecord
    ) -> ApplyFeedback.Answer {
        ApplyFeedback.deliver(
            applied: applied, alreadyCovered: covered,
            origin: card ? .searchResult(id: UUID()) : .selectedSearchResults,
            search: search, toasts: mgr, haptic: { record.taps += 1 })
    }

    /// Move the clock in small steps, settling after each, until `done`
    /// holds or `seconds` have passed.
    private func settle(_ clock: CardTestClock, _ mgr: ToastQueueManager, for seconds: Double,
                        until done: () -> Bool = { false }) {
        var passed = 0.0
        while passed < seconds, !done() {
            clock.advance(0.25)
            passed += 0.25
            mgr.settleClocks()
        }
    }

    private var waitingMarked: (ToastQueueManager) -> Bool {
        { $0.waitingToasts.contains { $0.message.hasPrefix("Marked") } }
    }

    // MARK: - 1. The decision

    @Test("1. The decision: post, Applied, or nothing")
    func answerTable() {
        typealias Row = (card: Bool, shown: Bool, applied: Int, covered: Int, answer: ApplyFeedback.Answer)
        let rows: [Row] = [
            (true, false, 1, 0, .post(applied: 1, alreadyCovered: 0)),
            (true, true, 1, 0, .announceApplied),
            (true, false, 1, 1, .post(applied: 1, alreadyCovered: 1)),
            (true, true, 1, 1, .announceApplied),
            (true, false, 0, 1, .post(applied: 0, alreadyCovered: 1)),
            (true, true, 0, 1, .announceApplied),
            (false, true, 3, 0, .post(applied: 3, alreadyCovered: 0)),
            (false, false, 3, 0, .post(applied: 3, alreadyCovered: 0)),
            (true, false, 0, 0, .nothing),
            (true, true, 0, 0, .nothing),
            (false, false, 0, 0, .nothing),
            (false, true, 0, 0, .nothing),
        ]
        for row in rows {
            let got = ApplyFeedback.answer(
                fromCard: row.card, reminderShown: row.shown, applied: row.applied, alreadyCovered: row.covered)
            #expect(got == row.answer, "\(row)")
        }
        #expect(CommitFeedback.markedMessage(applied: 1, alreadyCovered: 1)
                == "Marked 1 (1 already covered). Not redacted until you tap Redact.",
                "the covered form is the shipped one")
    }

    // MARK: - 2. Delivery

    @Test("2a and 2b. The first card Apply shows the reminder; a later one says Applied and taps")
    func firstThenLater() throws {
        let clock = CardTestClock(), record = CardTestRecord()
        let mgr = queue(clock, record)
        let search = SearchState()
        #expect(apply(card: true, 1, 0, search, mgr, record) == .post(applied: 1, alreadyCovered: 0))
        let shown = try #require(mgr.activeToasts.first)
        #expect(shown.message == Self.marked1)
        #expect(search.reminderShownForResultSet, "drawn at once, so seen")
        #expect(record.lines == [Self.marked1])
        #expect(record.taps == 0, "the queue taps a receipt it draws at once")

        #expect(apply(card: true, 1, 0, search, mgr, record) == .announceApplied)
        #expect(mgr.waitingToasts.isEmpty)
        #expect(mgr.activeToasts.first?.event == shown.event, "no second receipt")
        #expect(record.taps == 1)
        clock.advance(3)
        mgr.settleClocks()
        #expect(mgr.activeToasts.first?.event == shown.event, "the receipt still lives at 3 s")
        #expect(record.lines.last == AppliedFilter.applied.rawValue)
        #expect(record.lines.count == 2, "one line for the later Apply")
    }

    @Test("2c. A sheet Apply always posts, and its drawn receipt counts for the card")
    func sheetApplies() {
        let clock = CardTestClock(), record = CardTestRecord()
        let mgr = queue(clock, record)
        let search = SearchState()
        search.reminderShownForResultSet = true
        #expect(apply(card: false, 3, 0, search, mgr, record) == .post(applied: 3, alreadyCovered: 0))
        #expect(mgr.activeToasts.first?.message == "Marked 3 for redaction. Not redacted until you tap Redact.")

        let mgr2 = queue(CardTestClock(), CardTestRecord())
        let fresh = SearchState()
        apply(card: false, 2, 0, fresh, mgr2, record)
        #expect(fresh.reminderShownForResultSet, "a sheet receipt drawn is the reminder seen")
        #expect(apply(card: true, 1, 0, fresh, mgr2, record) == .announceApplied)
    }

    @Test("2d. A card receipt that waits taps at the Apply and counts only once drawn")
    func waitingReceipt() {
        let clock = CardTestClock(), record = CardTestRecord()
        let mgr = queue(clock, record)
        let search = SearchState()
        mgr.post(.searchResultsTruncated)
        #expect(apply(card: true, 1, 0, search, mgr, record) == .post(applied: 1, alreadyCovered: 0))
        #expect(waitingMarked(mgr), "the receipt waits behind the notice")
        #expect(!search.reminderShownForResultSet)
        #expect(record.taps == 1)
        settle(clock, mgr, for: 9.5) { search.reminderShownForResultSet }
        #expect(mgr.activeToasts.first?.message == Self.marked1)
        #expect(search.reminderShownForResultSet)
        #expect(record.taps == 1, "the queue's own tap is not counted here")
    }

    @Test("2e. A waiting receipt dropped unseen leaves the flag down, and the next card Apply posts")
    func droppedReceipt() {
        let clock = CardTestClock(), record = CardTestRecord()
        let mgr = queue(clock, record)
        let search = SearchState()
        mgr.post(.searchResultsTruncated)
        apply(card: true, 1, 0, search, mgr, record)
        mgr.enqueue(ToastItem(message: "Heads up", severity: .info))
        #expect(!waitingMarked(mgr), "a newer message drops the waiting receipt")
        settle(clock, mgr, for: 12)
        #expect(!search.reminderShownForResultSet)
        #expect(apply(card: true, 1, 0, search, mgr, record) == .post(applied: 1, alreadyCovered: 0))
    }

    @Test("2f. A receipt drawn after its result set is cleared does not count for the next")
    func receiptFromAClearedSet() {
        let clock = CardTestClock(), record = CardTestRecord()
        let mgr = queue(clock, record)
        let search = SearchState()
        mgr.post(.searchResultsTruncated)
        apply(card: true, 1, 0, search, mgr, record)
        search.clearResults()
        var drawn = false
        settle(clock, mgr, for: 9.5) {
            drawn = mgr.activeToasts.contains { $0.message == Self.marked1 }
            return drawn
        }
        #expect(drawn, "the receipt is still drawn")
        #expect(!search.reminderShownForResultSet)
    }

    @Test("2g. An Apply that makes nothing says nothing")
    func nothingMade() {
        let clock = CardTestClock(), record = CardTestRecord()
        let mgr = queue(clock, record)
        let search = SearchState()
        #expect(apply(card: true, 0, 0, search, mgr, record) == .nothing)
        search.reminderShownForResultSet = true
        #expect(apply(card: true, 0, 0, search, mgr, record) == .nothing)
        #expect(mgr.activeToasts.isEmpty && mgr.waitingToasts.isEmpty)
        #expect(record.lines.isEmpty)
        #expect(record.taps == 0)
    }

    // MARK: - 3. The flag's life

    static func hit() -> SearchResult {
        SearchResult(pageIndex: 0, normalizedRect: CGRect(x: 0.10, y: 0.50, width: 0.20, height: 0.02),
                     matchedText: "Jonathan", contextSnippet: "…Jonathan Reyes…", source: .textLayer,
                     term: "Jonathan", isSelected: true)
    }

    @Test("3. Clearing the results resets the flag; so does an arriving pattern error")
    func flagResets() {
        let search = SearchState()
        search.reminderShownForResultSet = true
        search.reminderEvent = MessageEvent()
        search.clearResults()
        #expect(!search.reminderShownForResultSet)
        #expect(search.reminderEvent == nil)

        search.results = [Self.hit()]
        search.reminderShownForResultSet = true
        search.regexError = "Unmatched parenthesis"
        #expect(!search.reminderShownForResultSet)
    }

    @Test("3. Undo of the Apply keeps the flag")
    func undoKeepsTheFlag() async throws {
        let state = RedactionState()
        let search = SearchState()
        search.queryText = "Jonathan"
        let hit = Self.hit()
        search.results = [hit]
        state.activeSearch = search
        let undo = makeUndoManager()
        undo.beginUndoGrouping()
        let outcome = await state.applyFindings(.searchResult(id: hit.id), undoManager: undo)
        undo.endUndoGrouping()
        let counts = search.markedCounts(outcome)
        try #require(counts.applied == 1, "precondition: the Apply made the box")
        let record = CardTestRecord()
        let mgr = queue(CardTestClock(), record)
        ApplyFeedback.deliver(applied: counts.applied, alreadyCovered: counts.alreadyCovered,
                              origin: .searchResult(id: hit.id), search: search, toasts: mgr,
                              haptic: { record.taps += 1 })
        #expect(search.reminderShownForResultSet)
        undo.undo()
        let boxesLeft = state.regions.values.reduce(0) { $0 + $1.count }
        #expect(boxesLeft == 0, "precondition: Undo took the box back")
        #expect(search.reminderShownForResultSet, "Undo does not reset the flag")
    }

    @Test("3. The mode switch's Undo brings the flag back, also onto a fresh state")
    func modeSwitchRestoresTheFlag() {
        let search = SearchState()
        search.results = [Self.hit()]
        search.reminderShownForResultSet = true
        let snapshot = SearchAndRedactSheet.modeSwitchSnapshot(of: search, previousMode: search.searchModeType)
        search.clearResults()
        #expect(!search.reminderShownForResultSet)
        SearchAndRedactSheet.restoreModeSwitchSnapshot(snapshot, in: search)
        #expect(search.reminderShownForResultSet)
        let fresh = SearchState()
        SearchAndRedactSheet.restoreModeSwitchSnapshot(snapshot, in: fresh)
        #expect(fresh.reminderShownForResultSet)
    }

    // MARK: - 4. Source pins

    @Test("4. S1: the apply step calls deliver once after its counts, and only ApplyFeedback posts the receipt")
    func pinDeliver() throws {
        let trigger = try loadRepoFile("Sources/ResectaApp/Views/Search/SearchAndRedactSheet+Trigger.swift")
        let body = try slice(trigger, from: "func applySearchSelection(", to: "func applySelectedSearchResults(")
        #expect(body.components(separatedBy: "ApplyFeedback.deliver(").count - 1 == 1)
        let counts = try #require(body.range(of: "let counts"))
        let deliver = try #require(body.range(of: "ApplyFeedback.deliver("))
        #expect(counts.upperBound <= deliver.lowerBound, "deliver comes after the counts")
        let feedback = try loadRepoFile("Sources/ResectaApp/State/ApplyFeedback.swift")
        #expect(!feedback.contains("AccessibilityNotification"), "it speaks only through the queue")
        let root = repoRoot().appendingPathComponent("Sources/ResectaApp")
        let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var posting: [String] = []
        for case let url as URL in files where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            if text.contains("post(.marked") { posting.append(url.lastPathComponent) }
        }
        #expect(posting == ["ApplyFeedback.swift"], "\(posting)")
    }

    @Test("4. S2: the queue calls back after the first draw's tap and line")
    func pinFirstShown() throws {
        let queue = try loadRepoFile("Sources/ResectaApp/State/ToastQueueManager.swift")
        let show = try slice(queue, from: "private func show(", to: "private func setShown(")
        #expect(Self.inOrder(show, ["guard first", "impactOccurred()", "announce(", "onFirstShown?("]))
    }

    @Test("4. S3: Apply's value and hint are set once each, the hint through applyHint")
    func pinApplyHint() throws {
        let apply = try loadRepoFile("Sources/ResectaApp/Views/Search/SearchAndRedactSheet+CompactApply.swift")
        #expect(apply.components(separatedBy: ".accessibilityValue(walkAccessibilityValue)").count - 1 == 1)
        #expect(apply.components(separatedBy: ".accessibilityHint(").count - 1 == 1)
        #expect(apply.contains(".accessibilityHint(Self.applyHint("))
    }

    // MARK: - 5 to 8. The card's arrows, count and line

    @Test("5. The counter's words at each site")
    func counterText() throws {
        typealias Row = (site: ResultNavSite, index: Int, pos: Int?, shown: Int, total: Int, text: String)
        let rows: [Row] = [
            (.parked, 3, 3, 12, 12, "Result 3 of 12"),
            (.searchBar, 3, 3, 12, 12, "3/12"),
            (.parked, 5, 2, 10, 12, "Result 2 of 10"),
            (.searchBar, 5, 2, 10, 12, "2/10"),
            (.parked, 5, nil, 10, 12, "Result – of 10"),
            (.searchBar, 5, nil, 10, 12, "–/10"),
        ]
        for row in rows {
            #expect(SearchAndRedactSheet.resultCounterText(
                site: row.site, index: row.index, filteredPosition: row.pos,
                filteredCount: row.shown, totalCount: row.total) == row.text, "\(row)")
        }
        let nav = try loadRepoFile("Sources/ResectaApp/Views/Search/SearchAndRedactSheet+ResultNavigation.swift")
        let cluster = try slice(nav, from: "func resultNavCluster(", to: "enum ResultNavDirection")
        #expect(cluster.components(separatedBy: "resultNavCounter(").count - 1 == 1, "one counter, in the search bar")
        #expect(Self.inOrder(cluster, ["if site == .searchBar {", "resultNavCounter("]))
    }

    @Test("6. The arrows are up and down at both sites, previous then next; the shortcuts unchanged")
    func arrowSymbols() throws {
        let nav = try loadRepoFile("Sources/ResectaApp/Views/Search/SearchAndRedactSheet+ResultNavigation.swift")
        let pair = try slice(nav, from: "func resultNavButton(", to: "func resultNavCounter(")
        #expect(Self.inOrder(pair, ["stepWalk(.previous)", #""chevron.up", diameter: site.diameter"#,
                                    "stepWalk(.next)", #""chevron.down", diameter: site.diameter"#]))
        #expect(!nav.contains("chevron.left") && !nav.contains("chevron.right"), "the card draws no left or right arrow")
        #expect(nav.components(separatedBy: #".keyboardShortcut("g", modifiers: [.command, .shift])"#).count - 1 == 1)
        #expect(nav.components(separatedBy: #".keyboardShortcut("g", modifiers: .command)"#).count - 1 == 1)
    }

    static let sizes: [DynamicTypeSize] = [.large, .xxLarge, .xxxLarge, .accessibility1]

    static let reasons: [(SearchState.WalkLeft, String)] = [
        (.oneToApply, "Step to a match to apply it."),
        (.noneShown, "Filters hide every match."),
        (.allApplied, "Every shown match is applied."),
    ]

    @Test("7. The dimmed Apply's reason and its hint, for each thing the walk leaves")
    func reasonAndHint() {
        let does = "Marks the current match for redaction."
        for size in Self.sizes {
            let big = size >= .xxxLarge
            for (left, reason) in Self.reasons {
                #expect(SearchAndRedactSheet.dimmedReason(hasCurrent: true, left: left, size: size) == nil, "\(size) \(left)")
                #expect(SearchAndRedactSheet.dimmedReason(hasCurrent: false, left: left, size: size) == (big ? nil : reason),
                        "\(size) \(left)")
                #expect(SearchAndRedactSheet.applyHint(hasCurrent: true, left: left, size: size) == does, "\(size) \(left)")
                #expect(SearchAndRedactSheet.applyHint(hasCurrent: false, left: left, size: size) == (big ? reason : does),
                        "\(size) \(left)")
            }
        }
    }

    @Test("8. One line under the row: the count or the reason, never both")
    func oneLine() throws {
        for size in Self.sizes {
            let big = size >= .xxxLarge
            #expect(SearchAndRedactSheet.cardLine(hasCurrent: true, size: size) == (big ? nil : .count), "\(size)")
            #expect(SearchAndRedactSheet.cardLine(hasCurrent: false, size: size) == (big ? nil : .reason), "\(size)")
        }
        let strip = try loadRepoFile("Sources/ResectaApp/Views/Search/SearchAndRedactSheet+CompactStrip.swift")
        #expect(strip.components(separatedBy: "resultNavCounter(site: .parked)").count - 1 == 1)
        #expect(strip.components(separatedBy: "dimmedReason(").count - 1 == 1)
        let line = try slice(strip, from: "var cardLineUnderTheRow", to: "static let showFullSheetActionName")
        #expect(Self.inOrder(line, ["switch Self.cardLine(", "case .count:", "resultNavCounter(site: .parked)",
                                    ".lineLimit(1)", "case .reason:", "dimmedReason(", ".font(.footnote)",
                                    ".lineLimit(1)", "case nil:"]))
    }

    // MARK: - 9-11. What the walk leaves, with no current match

    static func line(_ text: String, occurrence: UUID? = nil) -> SearchResult {
        SearchResult(pageIndex: 0, normalizedRect: CGRect(x: 0.10, y: 0.50, width: 0.20, height: 0.02),
                     matchedText: text, contextSnippet: "…\(text)…", source: .textLayer,
                     term: text, isSelected: true, occurrenceID: occurrence)
    }

    static func reasonWithNoCurrent(_ search: SearchState) -> String? {
        SearchAndRedactSheet.dimmedReason(hasCurrent: false, left: search.walkLeft, size: .large)
    }

    @Test("9. Filters hide every match: the line says so, and asks for no step")
    func walkLeftNoneShown() {
        let search = SearchState()
        search.results = [Self.line("Reyes"), Self.line("Ortiz")]
        search.appliedFilter = .applied
        let shown = search.filteredResults
        #expect(shown.isEmpty, "nothing is applied yet, so the Applied filter hides both")
        #expect(search.walkLeft == .noneShown)
        #expect(Self.reasonWithNoCurrent(search) == "Filters hide every match.")
    }

    @Test("10. Every shown match applied, one hidden still to apply: the line reads the shown ones")
    func walkLeftAllShownApplied() {
        let search = SearchState()
        let reyes = Self.line("Reyes")
        let ortiz = Self.line("Ortiz")
        search.results = [reyes, ortiz]
        search.appliedResultIDs = [reyes.id]
        search.appliedFilter = .applied
        #expect(search.walkLeft == .allApplied, "Ortiz is hidden and not applied")
        #expect(Self.reasonWithNoCurrent(search) == "Every shown match is applied.")
        search.appliedFilter = .all
        #expect(search.walkLeft == .oneToApply, "shown, Ortiz is still to apply")
        #expect(Self.reasonWithNoCurrent(search) == "Step to a match to apply it.")
        search.appliedResultIDs = [reyes.id, ortiz.id]
        #expect(search.walkLeft == .allApplied)
    }

    @Test("11. A wrapped match is applied only when both its lines are, as the card's Apply reads it")
    func walkLeftWrapped() {
        let occurrence = UUID()
        let john = Self.line("John Smith", occurrence: occurrence)
        let smith = Self.line("John Smith", occurrence: occurrence)
        let search = SearchState()
        search.results = [john, smith]
        search.coveredResultIDs = [john.id]
        #expect(!search.isMatchAppliedOrCovered(john.id))
        #expect(search.walkLeft == .oneToApply, "an earlier box covers the first line only")
        #expect(Self.reasonWithNoCurrent(search) == "Step to a match to apply it.")
        search.appliedResultIDs = [smith.id]
        #expect(search.isMatchAppliedOrCovered(john.id))
        #expect(search.walkLeft == .allApplied)
    }

    @Test("12. The card's line and Apply's hint read the walk's own state, not a fixed one")
    func viewsPassTheWalkState() throws {
        let strip = try loadRepoFile("Sources/ResectaApp/Views/Search/SearchAndRedactSheet+CompactStrip.swift")
        let apply = try loadRepoFile("Sources/ResectaApp/Views/Search/SearchAndRedactSheet+CompactApply.swift")
        #expect(strip.contains("Self.dimmedReason(hasCurrent: hasCurrent, left: searchState.walkLeft,"))
        #expect(apply.contains("Self.applyHint(hasCurrent: searchState.currentResult != nil,\n"
                               + "                                          left: searchState.walkLeft, size: dynamicTypeSize))"))
        // Each file passes the state once, and only from the search state.
        #expect(strip.components(separatedBy: "left: searchState.walkLeft").count - 1 == 1)
        #expect(apply.components(separatedBy: "left: searchState.walkLeft").count - 1 == 1)
    }

    // MARK: - Helpers

    static func inOrder(_ text: Substring, _ parts: [String]) -> Bool {
        var from = text.startIndex
        for part in parts {
            guard let found = text.range(of: part, range: from..<text.endIndex) else { return false }
            from = found.upperBound
        }
        return true
    }

    private struct SliceMissing: Error {}

    private func slice(_ source: String, from start: String, to end: String) throws -> Substring {
        guard let s = source.range(of: start),
              let e = source.range(of: end, range: s.upperBound..<source.endIndex)
        else { throw SliceMissing() }
        return source[s.lowerBound..<e.lowerBound]
    }

    private func repoRoot(_ file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)")
            .deletingLastPathComponent()   // Tests/ResectaAppTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // <repo root>
    }

    private func loadRepoFile(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }
}
