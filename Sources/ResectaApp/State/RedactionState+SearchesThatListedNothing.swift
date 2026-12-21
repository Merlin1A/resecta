import Foundation
import RedactionEngine

// The typed searches of this document that ended and listed no match. Search
// can list nothing for a word the page prints (its stored text spells the
// word another way, or the word stands in a picture), and the export still
// shows it. The Search Re-check reads the finished file for these too
// (`SearchRecheckRequest.forSearchThatListedNothing`). Read from the run log
// and the accounts, which stay in memory for the session; nothing is stored.

extension RedactionState {

    /// The queries to ask again, oldest first, one for each text.
    var searchesThatListedNothing: [AppliedSearchQuery] {
        Self.searchesThatListedNothing(log: searchRunLog, accounts: searchAccounts)
    }

    /// A run counts when it read the document to its end and listed nothing.
    /// Left out:
    /// - a text some run did list a match for, under whatever options: the
    ///   person was shown it, and what they left is their choice;
    /// - a text typed on the way to a longer one that also ran to its end:
    ///   Search runs while the person types, and they meant the last.
    /// The same text run twice is asked once, with the options it ran with last.
    static func searchesThatListedNothing(
        log: [SearchRunLogEntry], accounts: [UUID: SearchAccount]
    ) -> [AppliedSearchQuery] {
        let shown = Set(log.filter { accounts[$0.token]?.listedPages.isEmpty == false }.map(\.query.kind))
        var asked: [AppliedSearchQuery] = []
        for (index, entry) in log.enumerated() {
            guard let account = accounts[entry.token], account.ending == .completed, account.listedPages.isEmpty,
                  !shown.contains(entry.query.kind),
                  !wasTypedOnTheWay(index, log: log, accounts: accounts) else { continue }
            asked.removeAll { $0.kind == entry.query.kind }
            asked.append(entry.query)
        }
        return asked
    }

    /// Whether the runs right after `log[index]` each lengthen the text
    /// before them, and one of them ran to its end.
    private static func wasTypedOnTheWay(
        _ index: Int, log: [SearchRunLogEntry], accounts: [UUID: SearchAccount]
    ) -> Bool {
        var typed = log[index].query.kind
        for later in log[(index + 1)...] {
            guard lengthens(later.query.kind, typed) else { return false }
            if accounts[later.token]?.ending == .completed { return true }
            typed = later.query.kind
        }
        return false
    }

    private static func lengthens(_ later: AppliedSearchQuery.Kind, _ earlier: AppliedSearchQuery.Kind) -> Bool {
        switch (earlier, later) {
        case (.text(let a), .text(let b)), (.regex(let a), .regex(let b)):
            return b.count > a.count && b.hasPrefix(a)
        case (.multiTerm(let a), .multiTerm(let b)):
            return b.count > a.count && b.starts(with: a)
        default:
            return false
        }
    }
}
