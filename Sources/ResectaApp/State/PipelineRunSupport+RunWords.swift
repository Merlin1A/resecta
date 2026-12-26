import Foundation
import RedactionEngine

/// The words one run's checks look for beside those under hand-drawn boxes,
/// by who gave them. The checks' value (`WordsNotLookedFor`) keeps the ones a
/// check's reading does not return.
nonisolated struct RunWords: Sendable, Equatable {
    /// The words of the applied rows that a typed search placed: the Search
    /// Re-check looks for them too.
    var ofSearchRows: [String] = []
    /// The words of every other applied row: a Scan's, a detector's, one
    /// accepted beside a hand-drawn box, and those of a search by pattern,
    /// which keeps accents that the Search Re-check's reading may lose.
    var ofOtherRows: [String] = []
    /// For each typed search of the run, the texts it looks for.
    var searches: [[String]] = []
    /// For each search by pattern, the pattern and the words of its rows.
    var patterns: [[String]] = []
    /// The person's own terms the run's Scans look for, and those of them
    /// that are patterns, which keep accents.
    var scanTerms: [String] = []
    var scanPatterns: [String] = []
}

extension PipelineCoordinator {

    /// Reads them from the applied regions and the run's own requests, so a
    /// search is counted when it is asked again, whether or not a box cites
    /// it. A pattern says little about the words it matches, so the words of
    /// the rows it placed count with it; where an earlier box already held
    /// every match, no row holds them and the pattern stands alone.
    nonisolated static func runWords(
        fromAppliedRegions regions: [Int: [RedactionRegion]],
        metadata: [UUID: RegionMetadata],
        audit: [UUID: MatchAuditSnapshot],
        requests: [SearchRecheckRequest]
    ) -> RunWords {
        var words = RunWords()
        var placed: [AppliedSearchQuery: [String]] = [:]
        for region in regions.sorted(by: { $0.key < $1.key }).flatMap(\.value) {
            guard let text = metadata[region.id]?.matchedText, !text.isEmpty else { continue }
            guard let query = audit[region.id]?.searchRecord?.query, !query.isAScan else {
                words.ofOtherRows.append(text)
                continue
            }
            guard case .regex = query.kind else {
                words.ofSearchRows.append(text)
                continue
            }
            words.ofOtherRows.append(text)
            placed[query, default: []].append(text)
        }
        for request in requests {
            let query = request.record.query
            switch query.kind {
            case .text(let text): words.searches.append([text])
            case .multiTerm(let terms): words.searches.append(terms)
            case .regex(let pattern): words.patterns.append([pattern] + placed[query, default: []])
            case .piiScan:
                let own = request.record.scanConfiguration?.alwaysFlag ?? []
                words.scanTerms += own.filter { !$0.isRegex }.map(\.pattern)
                words.scanPatterns += own.filter(\.isRegex).map(\.pattern)
            }
        }
        return words
    }

    /// The words of the run starting now, read where its requests are.
    func collectRunWords(requests: [SearchRecheckRequest]) -> RunWords {
        Self.runWords(
            fromAppliedRegions: redactionState.regions, metadata: redactionState.regionMetadata,
            audit: redactionState.appliedMatchAudit, requests: requests)
    }
}

private nonisolated extension AppliedSearchQuery {
    var isAScan: Bool { if case .piiScan = kind { true } else { false } }
}
