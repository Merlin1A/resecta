import Foundation
import RedactionEngine

// The applied-search record the apply seam stamps on every search-origin
// match-audit entry — a typed search or a Scan — moved out of the class
// body: the session fields it reads (the query of the run in hand, `results`,
// the kickoff configuration and the run's account) stay where they are.

extension SearchState {

    /// The record the apply seam stamps on every search-origin
    /// `MatchAuditSnapshot` (`prepareApply(searchRecord:)`): the query
    /// as the user ran it (`runQuery()`: kind, query text(s) and the full
    /// `options`, kept from the run and never read from the fields at the
    /// tap), plus this run's result count and its account. A Scan records the
    /// categories it ran (the effective set — an empty selection is every
    /// category) and the configuration the kickoff compiled, so the
    /// Detection Sweep re-runs the scan as the user ran it. Nil for an
    /// empty query / term set and for a Scan session that never ran. Read
    /// on MainActor at apply time, before the detached prepare step.
    func appliedSearchRecord() -> AppliedSearchRecord? {
        guard let query = runQuery() else { return nil }
        var scanConfiguration: ScanRunConfiguration?
        if case .piiScan = query.kind {
            guard let configuration = lastRunScanConfiguration else { return nil }
            scanConfiguration = configuration
        }
        // An Apply takes this record: boxes from the run in hand are then on
        // the document, so a run that replaces it keeps its account.
        if accountInHand != nil { accountInHandApplied = true }
        return AppliedSearchRecord(
            query: query,
            foundCount: results.count,
            foundHitCap: resultsAtCap,
            scanConfiguration: scanConfiguration,
            // An open account has no ending yet: the record carries only its
            // token, and the account is read from the store once the run ends.
            accountToken: accountInHandToken ?? lastAccountToken,
            account: accountInHand == nil ? lastAccount : nil,
            listedPages: Set(results.map(\.pageIndex)))
    }
}
