import SwiftUI

extension SearchAndRedactSheet {
    // MARK: - Result Navigation

    /// The result-nav cluster renders at EITHER site only while a walk is
    /// live — the ONE published predicate (`SearchState.isWalkLive`,
    /// which the editor's page-bar hide reads through
    /// `RedactionState.walkLive`): search results on board. The compact
    /// handle's per-item Apply / Select rides it.
    var showsResultNavCluster: Bool {
        searchState.isWalkLive
    }

    /// The medium+ search-bar site of the ‹ k/N › cluster. Geometry
    /// only — the pair keeps its row, counter, labels, ids, and
    /// shortcuts; each chevron is the set Ø44 drawn circle inside the
    /// 46pt layout floor, pair spacing 2 → 6 (≈8pt visual gap between
    /// the drawn circles). A later change to the pair's BEHAVIOUR (a
    /// tap parks the sheet at the compact float — the walk seam
    /// `focusWalk(on:parking:)`, `+Walk.swift`) re-homed the
    /// composition into the shared `resultNavCluster` builder so this
    /// site and the compact handle never drift; the geometry here is
    /// untouched (`UIFixChromeUITests` measures it) and the counter
    /// always renders at this site.
    var resultNavigationControls: some View {
        resultNavCluster(site: .searchBar)
    }

    /// The ONE result-nav cluster — the ‹ › pair, with the k/N counter
    /// in the search bar only — mounted at BOTH sites (the medium+ search bar's trailing edge
    /// via `resultNavigationControls`, and the parked strip in
    /// `+CompactStrip.swift`). The sites are never co-mounted, so the
    /// ids / labels / ⌘G shortcuts stay unique in the live tree. A
    /// chevron tap steps the current result AND parks the sheet at the
    /// compact float through the one walk seam (`focusWalk`); ⌘G / ⇧⌘G
    /// ride these same Buttons, so the shortcut ≡ the chevron by
    /// construction (J/K keep the medium semantics —
    /// `SearchResultsSection`). The `site` decides the geometry only
    /// (`ResultNavSite`): the search bar keeps its pinned Ø44-in-46,
    /// spacing 6, ⌃ ⌄ and the caption counter beside the pair; the parked
    /// strip draws full-size ‹ › and no counter in the row: its count is
    /// the line under the row (`+CompactStrip.swift`).
    func resultNavCluster(site: ResultNavSite) -> some View {
        HStack(spacing: ResectaTokens.Spacing.xs) {
            if site == .parked { stripNoticeMark }
            HStack(spacing: site.pairSpacing) {
                resultNavButton(.previous, site: site)
                resultNavButton(.next, site: site)
            }
            if site == .searchBar {
                resultNavCounter(site: site)
            }
        }
    }

    /// A chevron's symbol at its site: ‹ › on the card, ⌃ ⌄ in the search
    /// bar.
    static func resultNavSymbol(site: ResultNavSite, next: Bool) -> String {
        switch site {
        case .parked: next ? "chevron.right" : "chevron.left"
        case .searchBar: next ? "chevron.down" : "chevron.up"
        }
    }

    /// The counter's drawn words at its site, from the 1-based position in
    /// all results (`index`), the position among the shown ones (nil when
    /// a filter hides the current one) and the two counts: "Result 3 of
    /// 12" on the card, "3/12" in the search bar.
    static func resultCounterText(
        site: ResultNavSite, index: Int, filteredPosition: Int?, filteredCount: Int, totalCount: Int
    ) -> String {
        let position: String
        let count: Int
        if filteredCount == totalCount {
            position = "\(index)"; count = totalCount
        } else if let filteredPosition {
            position = "\(filteredPosition)"; count = filteredCount
        } else {
            position = "–"; count = filteredCount
        }
        switch site {
        case .parked: return "Result \(position) of \(count)"
        case .searchBar: return "\(position)/\(count)"
        }
    }

    enum ResultNavDirection { case previous, next }

    /// One chevron of the pair — the step, then the seam; the ids,
    /// labels and shortcuts ride here for both sites and both
    /// compositions.
    @ViewBuilder
    func resultNavButton(_ direction: ResultNavDirection, site: ResultNavSite) -> some View {
        switch direction {
        case .previous:
            Button {
                stepWalk(.previous)
            } label: {
                Self.circularIconLabel(
                    Self.resultNavSymbol(site: site, next: false), diameter: site.diameter, glyphPointSize: site.glyphPointSize)
            }
            .buttonStyle(.circularIcon)
            .accessibilityLabel("Previous result")
            .accessibilityIdentifier("resultNavPrevious")
            .keyboardShortcut("g", modifiers: [.command, .shift])
        case .next:
            Button {
                stepWalk(.next)
            } label: {
                Self.circularIconLabel(
                    Self.resultNavSymbol(site: site, next: true), diameter: site.diameter, glyphPointSize: site.glyphPointSize)
            }
            .buttonStyle(.circularIcon)
            .accessibilityLabel("Next result")
            .accessibilityIdentifier("resultNavNext")
            .keyboardShortcut("g", modifiers: .command)
        }
    }

    /// Counter respects active filters. When no filter is
    /// active (filteredCount == totalCount) the simple 1-of-N form
    /// is shown. When a filter is active the counter shows the
    /// position within the visible filtered set; an en dash (–)
    /// signals that the current result is hidden by the filter.
    /// Rendered at both sites: the words follow the site
    /// (`resultCounterText`) and so does the font (caption at the search
    /// bar, subheadline on the card's line); the spoken labels are the
    /// same at both.
    @ViewBuilder
    func resultNavCounter(site: ResultNavSite) -> some View {
        if let idx = searchState.currentOccurrenceIndex {
            let text = Self.resultCounterText(
                site: site, index: idx + 1, filteredPosition: searchState.currentResultFilteredPosition,
                filteredCount: searchState.filteredCount, totalCount: searchState.totalCount)
            if searchState.filteredCount == searchState.totalCount {
                Text(text)
                    .font(site.counterFont)
                    .monospacedDigit()
                    .foregroundStyle(ResectaTokens.SemanticColor.supportText)
                    .accessibilityLabel("Result \(idx + 1) of \(searchState.totalCount)")
            } else if let filteredPos = searchState.currentResultFilteredPosition {
                Text(text)
                    .font(site.counterFont)
                    .monospacedDigit()
                    .foregroundStyle(ResectaTokens.SemanticColor.supportText)
                    .accessibilityLabel("Result \(filteredPos) of \(searchState.filteredCount), \(searchState.totalCount - searchState.filteredCount) filtered")
            } else {
                Text(text)
                    .font(site.counterFont)
                    .monospacedDigit()
                    .foregroundStyle(ResectaTokens.SemanticColor.supportText)
                    .accessibilityLabel("Current result hidden by filters, \(searchState.filteredCount) of \(searchState.totalCount) shown")
            }
        }
    }
}
