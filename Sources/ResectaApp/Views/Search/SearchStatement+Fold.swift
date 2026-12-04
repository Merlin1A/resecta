import Foundation
import RedactionEngine

// The folded row: one sentence for two or more lines of pages a search did
// not read. Its two counts are the account's pages that stop Redact, split
// by kind: pages not read at all, and pages read only in part (the page a
// run stopped on among them). Small pictures alone are the quiet line and
// are not counted. Pure and beside the statement, so every place that folds
// the account's lines folds them by the one function.

extension SearchStatement {

    /// Whether a line's reason leaves its pages not read at all (else they
    /// were read only in part).
    static func isNotRead(_ reason: SearchAccount.LineReason) -> Bool {
        switch reason {
        case .couldNotBeOpened, .recognitionFailed, .recognitionFoundNoText, .tooLarge, .recognitionOff,
             .notReached, .noReport:
            true
        case .picturesNotRead, .patternTimedOut:
            false
        }
    }

    /// The pages one line counts in the folded row: its own pages, as not
    /// read or as read in part by its reason, and its stop page as read in part.
    static func foldPages(_ line: Line) -> (notRead: Set<Int>, partlyRead: Set<Int>) {
        let own = Set(line.pages)
        let stop: Set<Int> = line.stopPage.map { [$0] } ?? []
        return isNotRead(line.reason) ? (own, stop) : ([], own.union(stop))
    }

    /// The two counts over every line: a page counted as not read is not
    /// counted again as read in part.
    static func foldCounts(notRead: [Set<Int>], partlyRead: [Set<Int>]) -> (notRead: Int, partlyRead: Int) {
        let none = notRead.reduce(into: Set<Int>()) { $0.formUnion($1) }
        let part = partlyRead.reduce(into: Set<Int>()) { $0.formUnion($1) }.subtracting(none)
        return (none.count, part.count)
    }

    /// The folded row's words, by its two counts; nil when nothing is counted.
    static func foldedSentence(notRead: Int, partlyRead: Int) -> String? {
        let none = count(notRead), part = count(partlyRead)
        switch (notRead, partlyRead) {
        case (0, 0): return nil
        case (0, 1): return "1 page was searched only in part."
        case (0, _): return "\(part) pages were searched only in part."
        case (1, 0): return "1 page was not searched."
        case (_, 0): return "\(none) pages were not searched."
        case (1, _): return "1 page was not searched; \(part) only in part."
        default: return "\(none) pages were not searched; \(part) only in part."
        }
    }

    /// What the folded row's tap does, spoken after its sentence.
    static let foldedHint = "Show the pages"

    private static func count(_ number: Int) -> String {
        number.formatted(.number.locale(Locale(identifier: "en_US")))
    }
}
