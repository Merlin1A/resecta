import Foundation
import RedactionEngine

// What the notice place remembers for the session, and the facts it reads.
// Kept on the search state, not in a view: the results section is unmounted
// whenever the sheet is parked, so a view's own state would be lost there.

struct SearchNoticeState: Equatable {
    /// The lines shown while a run is in progress: those that held when it
    /// started.
    var held: [SearchNoticeLine] = []
    /// The notices already spoken (`SearchNoticeLine.key`).
    var announced: Set<String> = []
    /// The notices the person folded to their first sentence.
    var folded: Set<String> = []

    /// The state a run starts with: the lines that held when it started,
    /// or, when a run was cut short by this one, the lines it was holding.
    /// What was spoken and folded stays.
    func heldForNextRun(lines: [SearchNoticeLine], wasSearching: Bool) -> SearchNoticeState {
        SearchNoticeState(held: wasSearching ? held : lines, announced: announced, folded: folded)
    }

    /// Whether `line` is spoken now: once, when it first shows, never while
    /// held; again only when its sentence changes or the list was cleared.
    func shouldAnnounce(_ line: SearchNoticeLine, isHeld: Bool) -> Bool {
        !isHeld && !announced.contains(line.key)
    }
}

extension SearchState {
    /// The facts the place's lines are read from: the last closed account's
    /// statement, how its run ended and its page count, and the boxes drawn
    /// wider than their words.
    var noticeFacts: SearchNoticePlace.Facts {
        var facts = SearchNoticePlace.Facts(
            statement: lastAccount.map {
                SearchStatement.statement(mode: searchModeType, hasResults: !results.isEmpty, account: $0, hiddenCount: 0)
            },
            ending: lastAccount?.ending, pageCount: lastAccount?.pageCount ?? 0,
            interface: searchModeType.interface, widenedPages: widenedBoxPages)
        #if DEBUG
        if let seed = Self.noticeSeed, hasCompletedRunSinceClear || resultsAtCap {
            facts = Self.joined(facts, seed.facts)
        }
        #endif
        return facts
    }

    #if DEBUG
    /// The seeded lines join the run's: a reason in both takes both pages; a
    /// seeded end (the limit, or a stop) and a seeded quiet count win.
    nonisolated static func joined(_ run: SearchNoticePlace.Facts, _ seed: SearchNoticePlace.Facts)
        -> SearchNoticePlace.Facts {
        var facts = run
        let runLines = run.statement?.lines ?? [], seedLines = seed.statement?.lines ?? []
        var lines: [SearchStatement.Line] = []
        for reason in SearchAccount.LineReason.order {
            let mine = runLines.first { $0.reason == reason }, seeded = seedLines.first { $0.reason == reason }
            guard let line = seeded ?? mine else { continue }
            var joined = SearchStatement.Line(
                reason: reason, pages: Array(Set((mine?.pages ?? []) + (seeded?.pages ?? []))).sorted())
            joined.stopPage = seeded?.stopPage ?? line.stopPage
            joined.atResultLimit = seeded?.atResultLimit ?? line.atResultLimit
            lines.append(joined)
        }
        facts.statement = SearchStatement.Statement(
            headline: run.statement?.headline, lines: lines,
            quietCount: seed.statement?.quietCount ?? run.statement?.quietCount,
            hiddenCount: run.statement?.hiddenCount)
        if seed.ending != nil {
            facts.ending = seed.ending
            facts.pageCount = seed.pageCount
        }
        return facts
    }

    /// `--uitestNoticeSeed=<facts>` (DEBUG builds only), facts separated by
    /// `;`. Pages are 0-based and separated by `,`: `tooLarge:`, `timedOut:`,
    /// `unopened:`, `failed:`, `noText:`, `recognitionOff:`, `picturesOff:`,
    /// `picturesFailed:`, `noReport:`. `limit:<stop>/<total>` and
    /// `stopped:<stop>/<total>` are 1-based; `quiet:<count>`; `degraded`
    /// makes the degraded-detection line hold in Scan. The seeded lines join
    /// the run's once a run has ended. It changes no state.
    nonisolated static var noticeSeed: (facts: SearchNoticePlace.Facts, degraded: Bool)? {
        noticeSeed(from: ProcessInfo.processInfo.arguments)
    }

    nonisolated static func noticeSeed(from arguments: [String]) -> (facts: SearchNoticePlace.Facts, degraded: Bool)? {
        let prefix = "--uitestNoticeSeed="
        guard let argument = arguments.first(where: { $0.hasPrefix(prefix) }) else { return nil }
        var facts = SearchNoticePlace.Facts()
        var lines: [SearchStatement.Line] = []
        var quiet: Int?
        var degraded = false
        let reasons: [String: SearchAccount.LineReason] = [
            "tooLarge": .tooLarge, "timedOut": .patternTimedOut, "unopened": .couldNotBeOpened,
            "failed": .recognitionFailed, "noText": .recognitionFoundNoText, "recognitionOff": .recognitionOff,
            "picturesOff": .picturesNotRead(.recognitionOff), "picturesFailed": .picturesNotRead(.recognitionFailed),
            "noReport": .noReport,
        ]
        for part in argument.dropFirst(prefix.count).split(separator: ";") {
            let pieces = part.split(separator: ":", maxSplits: 1).map(String.init)
            let value = pieces.count > 1 ? pieces[1] : ""
            if let reason = reasons[pieces[0]] {
                let pages = Array(Set(value.split(separator: ",").compactMap { Int($0) })).sorted()
                if !pages.isEmpty { lines.append(SearchStatement.Line(reason: reason, pages: pages)) }
                continue
            }
            switch pieces[0] {
            case "limit", "stopped":
                let numbers = value.split(separator: "/").compactMap { Int($0) }
                guard numbers.count == 2, numbers[0] >= 1, numbers[1] >= numbers[0] else { continue }
                let stop = numbers[0] - 1, atLimit = pieces[0] == "limit"
                lines.append(SearchStatement.Line(
                    reason: .notReached, pages: Array(numbers[0]..<numbers[1]), stopPage: stop, atResultLimit: atLimit))
                facts.ending = atLimit ? .stoppedAtResultLimit(page: stop) : .stopped(page: stop)
                facts.pageCount = numbers[1]
            case "quiet": quiet = Int(value)
            case "degraded": degraded = true
            default: continue
            }
        }
        let ordered = SearchAccount.LineReason.order.compactMap { reason in lines.first { $0.reason == reason } }
        facts.statement = SearchStatement.Statement(headline: nil, lines: ordered, quietCount: quiet, hiddenCount: nil)
        return (facts, degraded)
    }
    #endif
}
