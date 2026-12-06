import SwiftUI

// The compact detent's WHOLE composition — split from
// `SearchAndRedactSheet.swift` under the M-6 hub cap (the `+CompactApply`
// pattern). Internal, not private: the hub's `body` mounts the strip at
// the compact float. The cluster builder and its gate stay on the hub —
// the medium+ search bar mounts the same builder, and the ids ride it.
//
// The strip is one row of full-size controls under the grabber
// (`CompactFloatDetent`, hug 101): the per-item Apply capsule and the
// ‹ › pair; the count is the "Result k of N" line under the row. The page
// bar steps aside beneath it while the walk is live; the canvas ring and
// that line are the orientation. With no walk the row carries the
// interface title alone. What the current match IS — kind · page · text
// — is VoiceOver's to read, as the Apply / Select button's value
// (`+CompactApply.swift`); nothing is drawn for it. Every id the
// detent-layout pins read is kept (`compactFloatStrip`,
// `applyCurrentResultButton`, `resultNavPrevious`, `resultNavNext`).
//
// The composition is the "Stacked" one of the two finalists the on-sim
// variant study put to the pick (2026-09-24): a match line over the row
// — Apply leading, the cluster trailing — so every existing id and tap
// habit carries over. The line was retired 2026-09-28: the page shows
// the mark, so the line said it twice — the row alone remains, at the
// smallest attached hug.

/// Where the ‹ › cluster is mounted. The medium+ search bar keeps its
/// pinned geometry (Ø44 circles in 46-pt frames, pair spacing 6, a
/// caption counter always shown — `UIFixChromeUITests` measures it); the
/// parked strip draws full-size controls (the circle fills the 46-pt
/// frame, a 20-pt glyph, pair spacing 8, a subheadline
/// counter that hides from XXXL up).
enum ResultNavSite {
    case searchBar
    case parked

    var diameter: CGFloat {
        self == .parked ? CircularIconButtonStyle.parkedDiameter : CircularIconButtonStyle.diameter
    }
    var glyphPointSize: CGFloat {
        self == .parked ? CircularIconButtonStyle.parkedGlyphPointSize : CircularIconButtonStyle.glyphPointSize
    }
    var pairSpacing: CGFloat {
        self == .parked ? 8 : 6
    }
    var counterFont: Font {
        self == .parked ? .subheadline : .caption
    }
}

extension SearchAndRedactSheet {

    /// The row — Apply leading, the ‹ › pair trailing — hugging the top
    /// under the grabber; the title centred in the row only while no walk
    /// is live (it would collide with the full-size cluster from xLarge).
    /// At accessibility sizes the row is a plain HStack. While the walk is
    /// live, one centred line sits under the row (`cardLineUnderTheRow`).
    /// Identifier kept for the detent-layout pins; `children: .contain`
    /// keeps the inner ids.
    var compactFloatStrip: some View {
        VStack(spacing: 0) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    HStack(spacing: ResectaTokens.Spacing.sm) {
                        if showsResultNavCluster {
                            applyCurrentResultButton()
                                .padding(.leading, CompactCard.sideInset)
                            Spacer(minLength: 0)
                            resultNavCluster(site: .parked)
                                .padding(.trailing, CompactCard.sideInset)
                        } else {
                            Spacer(minLength: 0)
                            compactStripTitle
                            Spacer(minLength: 0)
                        }
                    }
                } else {
                    ZStack {
                        if showsResultNavCluster {
                            applyCurrentResultButton()
                                .padding(.leading, CompactCard.sideInset)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            resultNavCluster(site: .parked)
                                .padding(.trailing, CompactCard.sideInset)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        } else {
                            compactStripTitle
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .frame(minHeight: max(ResectaTokens.TouchTarget.minimum, CompactFloatDetent.rowHeight))
            // On the Group, so EVERY element the parked strip serves
            // (the title, the Apply capsule, the chevrons) offers the
            // action: the sighted raise is the grabber drag, which has
            // no non-visual twin.
            .accessibilityAction(named: Self.showFullSheetActionName) {
                selectedDetent = .medium
            }
            // Inside the identified element, so its frame does not move.
            .padding(.top, CompactCard.rowTopPadding)
            if showsResultNavCluster {
                cardLineUnderTheRow
                    .padding(.top, CompactCard.countLineGap)
                    .padding(.horizontal, CompactCard.sideInset)
                    .frame(maxWidth: .infinity)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("compactFloatStrip")
    }

    /// Which line the card draws under its row: the count with a current
    /// result, the dimmed Apply's reason without one, and neither from
    /// xxxLarge (the counter's own cut-off), where Apply's hint carries the
    /// reason. Never both.
    nonisolated enum CardLine: Equatable { case count, reason }

    nonisolated static func cardLine(hasCurrent: Bool, size: DynamicTypeSize) -> CardLine? {
        guard size < .xxxLarge else { return nil }
        return hasCurrent ? .count : .reason
    }

    /// The one line under the card's row.
    @ViewBuilder
    var cardLineUnderTheRow: some View {
        let hasCurrent = searchState.currentResult != nil
        switch Self.cardLine(hasCurrent: hasCurrent, size: dynamicTypeSize) {
        case .count:
            resultNavCounter(site: .parked)
                .lineLimit(1)
        case .reason:
            if let reason = Self.dimmedReason(hasCurrent: hasCurrent, left: searchState.walkLeft,
                                              size: dynamicTypeSize) {
                Text(reason)
                    .font(.footnote)
                    .foregroundStyle(ResectaTokens.SemanticColor.supportText)
                    .lineLimit(1)
            }
        case nil:
            EmptyView()
        }
    }

    /// The parked strip's custom action that raises the sheet to the
    /// medium detent.
    nonisolated static let showFullSheetActionName = "Show full sheet"

    /// The compact handle's title — the centred headline: the interface
    /// name, or the live count while a Scan runs.
    var compactStripTitle: some View {
        Text(Self.compactStripTitleText(
            interface: searchState.searchModeType.interface,
            isSearching: searchState.isSearching, found: searchState.totalCount))
            .font(.headline)
            .lineLimit(1)
            // The notice mark stands before the title without moving it.
            .overlay(alignment: .leading) {
                stripNoticeMark.alignmentGuide(.leading) { $0[.trailing] }
            }
    }

    /// "Scanning… N found" while a Scan runs; the interface name otherwise.
    static func compactStripTitleText(interface: SearchInterface, isSearching: Bool, found: Int) -> String {
        isSearching && interface == .scan ? "Scanning… \(found) found" : interface.displayName
    }
}
