import SwiftUI

// The update page: shown once, before the first-run page, to a person who had
// an earlier version (`FirstLaunchFlow.updatePage(in:)` decides who). Drawn
// on the first-run page's container: its column, type styles, ground and a
// Continue pinned under the page, so at the largest text sizes the words
// scroll under Continue. A title, its paragraphs and one button; every word
// comes in through `Copy`, and Continue calls the action it is given and
// nothing else.

struct UpdatePageView: View {

    /// The page's words, filled by the caller from `UpdatePageCopy`.
    struct Copy: Equatable {
        let title: String
        let paragraphs: [String]
        let continueTitle: String
    }

    let copy: Copy
    let onContinue: () -> Void

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// The scroll view's visible height, so a short page centres on it.
    @State private var viewportHeight: CGFloat = 0

    // The first-run page's column cap, which mirrors Home's.
    private var columnMaxWidth: CGFloat {
        horizontalSizeClass == .regular
            ? ResectaTokens.BrandedSurface.panelMaxWidthRegular
            : ResectaTokens.BrandedSurface.panelMaxWidthCompact
    }

    var body: some View {
        ScrollView {
            VStack(spacing: ResectaTokens.Spacing.md) {
                Text(copy.title)
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("updatePageTitle")

                ForEach(copy.paragraphs.indices, id: \.self) { index in
                    Text(copy.paragraphs[index])
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("updatePageParagraph\(index)")
                }
            }
            .frame(maxWidth: columnMaxWidth)
            .padding(.horizontal, ResectaTokens.Spacing.md)
            .padding(.vertical, ResectaTokens.HomeEntry.verticalPad)
            .frame(maxWidth: .infinity, minHeight: viewportHeight, alignment: .center)
        }
        // The page's root, on the scroll view itself so no child takes it.
        .accessibilityIdentifier("updatePage")
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            // containerSize is already inset by the status bar and the Continue bar.
            geometry.containerSize.height
        } action: { _, height in
            viewportHeight = max(0, height)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        .safeAreaBar(edge: .bottom) {
            Button(action: onContinue) {
                Text(copy.continueTitle)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(ResectaTokens.BrandTeal.fill)
            .frame(maxWidth: columnMaxWidth)
            .padding(.horizontal, ResectaTokens.Spacing.md)
            .padding(.vertical, ResectaTokens.Spacing.md)
            .accessibilityIdentifier("updatePageContinue")
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        // Scrolled, the column passes under a strip of the page's ground behind the status bar.
        .safeAreaInset(edge: .top, spacing: 0) {
            Color.clear.frame(height: 0).background(Color(.systemGroupedBackground))
        }
    }
}
