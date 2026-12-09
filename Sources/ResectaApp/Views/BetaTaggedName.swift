import SwiftUI

// A switch's name with a small tag beside it, for a switch whose feature is
// still being worked on. The tag sits on the name's line while both fit and
// goes under the name when they do not, so the name is never cut to make
// room. The tag is drawn, not spoken: the switch it labels carries the
// spoken name, so VoiceOver meets one element.

struct BetaTaggedName: View {
    let name: String
    let tag: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: ResectaTokens.Spacing.sm) {
                Text(name)
                    .fixedSize(horizontal: true, vertical: false)
                BetaTag(word: tag)
            }
            VStack(alignment: .leading, spacing: ResectaTokens.Spacing.xs) {
                Text(name)
                BetaTag(word: tag)
            }
        }
    }
}

/// The tag: caption text in the support grey inside a thin rounded outline,
/// with no fill. It keeps its own size and is hidden from VoiceOver.
struct BetaTag: View {
    let word: String

    static let corner: CGFloat = 4
    static let stroke: CGFloat = 1

    var body: some View {
        Text(word)
            .font(.caption)
            .foregroundStyle(ResectaTokens.SemanticColor.supportText)
            .padding(.horizontal, ResectaTokens.Spacing.xs + ResectaTokens.Spacing.xxs)
            .padding(.vertical, ResectaTokens.Spacing.xxs / 2)
            .overlay(
                RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
                    .strokeBorder(ResectaTokens.SemanticColor.supportText, lineWidth: Self.stroke))
            .fixedSize()
            .accessibilityHidden(true)
    }
}
