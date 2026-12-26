import Foundation
import RedactionEngine

/// The words one run's checks look for beside those under hand-drawn boxes,
/// by who gave them. The checks' value (`WordsNotLookedFor`) keeps the ones a
/// check's reading does not return. A row's words here are its own, and those
/// that lie under its box or a drawn one without a box of their own
/// (`WordsUnderBox`): the checks look for both.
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
    /// its rows count with it, by the pattern alone: asked with two sets of
    /// options, it counts the words of both.
    nonisolated static func runWords(
        fromAppliedRegions regions: [Int: [RedactionRegion]],
        metadata: [UUID: RegionMetadata],
        audit: [UUID: MatchAuditSnapshot],
        underBoxes: [UUID: [WordsUnderBox]] = [:],
        requests: [SearchRecheckRequest]
    ) -> RunWords {
        var words = RunWords()
        var matched: [String: [String]] = [:]
        func add(_ text: String, listedBy kind: AppliedSearchQuery.Kind?) {
            guard !text.isEmpty else { return }
            switch kind {
            case .text, .multiTerm: words.ofSearchRows.append(text)
            case .regex(let pattern):
                words.ofOtherRows.append(text)
                matched[pattern, default: []].append(text)
            case .piiScan, nil: words.ofOtherRows.append(text)
            }
        }
        for region in regions.sorted(by: { $0.key < $1.key }).flatMap(\.value) {
            add(metadata[region.id]?.matchedText ?? "", listedBy: audit[region.id]?.searchRecord?.query.kind)
            for under in underBoxes[region.id] ?? [] { add(under.text, listedBy: under.query) }
        }
        for request in requests {
            switch request.record.query.kind {
            case .text(let text): words.searches.append([text])
            case .multiTerm(let terms): words.searches.append(terms)
            case .regex(let pattern): words.patterns.append([pattern] + matched[pattern, default: []])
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
            audit: redactionState.appliedMatchAudit, underBoxes: redactionState.wordsUnderBoxes, requests: requests)
    }
}
