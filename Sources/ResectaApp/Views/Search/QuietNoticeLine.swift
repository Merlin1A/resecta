import SwiftUI

/// A quiet line in the Search sheet: support-grey words after a small "i",
/// on no surface and with no action of its own. The place draws it alone;
/// the filtered line at the foot of the list draws it beside Show All.
struct QuietNoticeLine: View {
    let text: String
    var identifier = SearchNoticePlace.quietIdentifier

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: ResectaTokens.Spacing.xs) {
            Image(systemName: "info.circle")
                .font(.footnote)
                .foregroundStyle(ResectaTokens.SemanticColor.supportText)
                .accessibilityHidden(true)
            Text(text)
                .font(.footnote)
                .foregroundStyle(ResectaTokens.SemanticColor.supportText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }
}
