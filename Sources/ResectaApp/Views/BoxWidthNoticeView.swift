import SwiftUI

// The first-run page: what a box's width can show, and the switch that runs
// boxes out along their lines, drawn on the agreement gate's layout. The page
// copies the gate's layout values line for line (a test holds both files to
// them) and differs on purpose in two things: its paragraphs are callout, so
// two paragraphs and two rows share one first screen, and a small symbol
// tile stands where the gate draws the app's mark. Every word comes in
// through `Copy`; the switch is the one stored value it is given; Continue
// calls the action it is given and nothing else.

struct BoxWidthNoticeView: View {

    /// The page's words, filled by the caller from the copy of record.
    struct Copy: Equatable {
        let title: String
        let firstParagraph: String
        let secondParagraph: String
        let switchName: String
        /// The tag drawn beside the switch's name.
        let switchTag: String
        /// What VoiceOver reads for the switch: its name and its tag.
        let switchSpokenName: String
        /// The switch's spoken hint; nil leaves the switch without one.
        let switchHint: String?
        let offNote: String
        let fullPageRow: String
        let continueTitle: String
    }

    /// The rows under the paragraphs, in their order.
    enum Row: Equatable {
        case boxSwitch
        case offNote
        case fullPage
    }

    /// The fallback's steps, in order: the whole page; the page without its
    /// tile; the page scrolling under Continue.
    enum Fit: Int, CaseIterable {
        case whole
        case withoutTile
        case scrolls
    }

    static let tileSide: CGFloat = 52
    static let tileGlyph: CGFloat = 26
    static let noteGap: CGFloat = 7
    static let rowMinHeight: CGFloat = 52
    static let rowCorner: CGFloat = 26
    /// The tile, its foot and the stack's gap under it.
    static let tileBlock = Int(tileSide + ResectaTokens.Spacing.xs + ResectaTokens.Spacing.md)

    /// The switch; the note that it is off, while and only while it is off;
    /// the row to the full page, when there is one.
    static func rows(switchOn: Bool, fullPageGiven: Bool) -> [Row] {
        [.boxSwitch] + (switchOn ? [] : [.offNote]) + (fullPageGiven ? [.fullPage] : [])
    }

    /// Whole points. Not yet measured (either height 0 or less) reads whole.
    /// The tile goes before the page scrolls.
    static func fit(columnWithoutTile: Int, firstScreen: Int) -> Fit {
        if columnWithoutTile <= 0 || firstScreen <= 0 { return .whole }
        if columnWithoutTile + tileBlock <= firstScreen { return .whole }
        return columnWithoutTile <= firstScreen ? .withoutTile : .scrolls
    }

    /// The tile shows at the ordinary text sizes, and only when the page fits with it.
    static func showsTile(at size: DynamicTypeSize, fit: Fit) -> Bool {
        !size.isAccessibilitySize && fit == .whole
    }

    let copy: Copy
    @Binding var boxesAcrossColumn: Bool
    /// The page the full-page row opens; nil draws no row.
    let fullPage: LegalDocument?
    let onContinue: () -> Void

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var presentedPage: LegalDocument?
    /// The scroll view's visible height, as the gate measures it.
    @State private var viewportHeight: CGFloat = 0
    /// The column's height without the tile; 0 until measured.
    @State private var columnWithoutTile: CGFloat = 0

    // The gate's column cap, which mirrors Home's.
    private var columnMaxWidth: CGFloat {
        horizontalSizeClass == .regular
            ? ResectaTokens.BrandedSurface.panelMaxWidthRegular
            : ResectaTokens.BrandedSurface.panelMaxWidthCompact
    }

    /// The tile starts hidden and shows once both heights are measured and
    /// the page fits with it, so it never shows for a frame and then leaves.
    private var tileShown: Bool {
        guard columnWithoutTile > 0, viewportHeight > 0 else { return false }
        let step = Self.fit(
            columnWithoutTile: Int(columnWithoutTile.rounded(.up)),
            firstScreen: Int(viewportHeight.rounded(.down)))
        return Self.showsTile(at: dynamicTypeSize, fit: step)
    }

    var body: some View {
        let showsTile = tileShown
        ScrollView {
            BoxWidthNoticeColumn(
                copy: copy, boxesAcrossColumn: $boxesAcrossColumn, fullPageGiven: fullPage != nil,
                showsTile: showsTile, columnMaxWidth: columnMaxWidth,
                openFullPage: { presentedPage = fullPage })
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    columnWithoutTile = max(0, height - (showsTile ? CGFloat(Self.tileBlock) : 0))
                }
                .frame(maxWidth: .infinity, minHeight: viewportHeight, alignment: .center)
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            // containerSize is already inset by the status bar and the Continue bar.
            geometry.containerSize.height
        } action: { _, height in
            viewportHeight = max(0, height)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        .safeAreaBar(edge: .bottom) {
            BoxWidthNoticeBar(title: copy.continueTitle, columnMaxWidth: columnMaxWidth, action: onContinue)
        }
        // The full page, read-only over this one; closing it returns here.
        .sheet(item: $presentedPage) { page in
            LegalDocumentView(document: page)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }
}

/// The page's column: the tile when it shows, the title, the two paragraphs
/// and the rows.
struct BoxWidthNoticeColumn: View {
    let copy: BoxWidthNoticeView.Copy
    @Binding var boxesAcrossColumn: Bool
    let fullPageGiven: Bool
    let showsTile: Bool
    let columnMaxWidth: CGFloat
    let openFullPage: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: ResectaTokens.Spacing.md) {
            if showsTile {
                Image(systemName: "text.redaction")
                    .font(.system(size: BoxWidthNoticeView.tileGlyph, weight: .medium))
                    .foregroundStyle(ResectaTokens.BrandTeal.tileGlyph)
                    .frame(width: BoxWidthNoticeView.tileSide, height: BoxWidthNoticeView.tileSide)
                    .background(
                        HomeChoiceCardContent.tileFill(style: .subtle, dark: colorScheme == .dark),
                        in: RoundedRectangle(cornerRadius: ResectaTokens.HomeEntry.tileRadius, style: .continuous))
                    .accessibilityHidden(true)
                    .padding(.bottom, ResectaTokens.Spacing.xs)
            }

            Text(copy.title)
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)

            paragraph(copy.firstParagraph)
            paragraph(copy.secondParagraph)

            VStack(alignment: .leading, spacing: 0) {
                ForEach(BoxWidthNoticeView.rows(switchOn: boxesAcrossColumn, fullPageGiven: fullPageGiven), id: \.self) { row in
                    switch row {
                    case .boxSwitch: boxSwitch
                    case .offNote: offNote
                    case .fullPage: fullPageRow
                    }
                }
            }
        }
        .frame(maxWidth: columnMaxWidth)
        .padding(.horizontal, ResectaTokens.Spacing.md)
        .padding(.vertical, ResectaTokens.HomeEntry.verticalPad)
    }

    private func paragraph(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.primary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var rowGround: some ShapeStyle { Color(.secondarySystemGroupedBackground) }

    private var boxSwitch: some View {
        Toggle(isOn: $boxesAcrossColumn) {
            BetaTaggedName(name: copy.switchName, tag: copy.switchTag)
        }
            .accessibilityLabel(copy.switchSpokenName)
            .accessibilityHint(copy.switchHint ?? String())
            .padding(.horizontal, ResectaTokens.Spacing.md)
            .frame(minHeight: BoxWidthNoticeView.rowMinHeight)
            .background(rowGround, in: RoundedRectangle(cornerRadius: BoxWidthNoticeView.rowCorner, style: .continuous))
            .accessibilityIdentifier("boxWidthNoticeSwitch")
    }

    private var offNote: some View {
        Text(copy.offNote)
            .font(.footnote)
            .foregroundStyle(ResectaTokens.SemanticColor.supportText)
            .padding(.horizontal, ResectaTokens.Spacing.md)
            .padding(.top, BoxWidthNoticeView.noteGap)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("boxWidthNoticeOffNote")
    }

    private var fullPageRow: some View {
        Button(action: openFullPage) {
            HStack(spacing: ResectaTokens.Spacing.md) {
                Text(copy.fullPageRow)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(.systemGray))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, ResectaTokens.Spacing.md)
            .frame(minHeight: BoxWidthNoticeView.rowMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(rowGround, in: RoundedRectangle(cornerRadius: BoxWidthNoticeView.rowCorner, style: .continuous))
        .padding(.top, ResectaTokens.Spacing.md)
        .accessibilityIdentifier("boxWidthNoticeFullPage")
    }
}

/// Continue, pinned under the column as the gate pins "I Agree".
struct BoxWidthNoticeBar: View {
    let title: String
    let columnMaxWidth: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(ResectaTokens.BrandTeal.fill)
        .frame(maxWidth: columnMaxWidth)
        .padding(.horizontal, ResectaTokens.Spacing.md)
        .padding(.vertical, ResectaTokens.Spacing.md)
        .accessibilityIdentifier("boxWidthNoticeContinue")
    }
}
