import SwiftUI
import RedactionEngine

// iPhone-only floating page navigation bar.
// Placed as .safeAreaInset(edge: .bottom) on the editor view.
// Chevron-only buttons — the word titles ellipsized on
// iPhone widths ("Previo…") — and the center counter drops the word
// "Page"; the full words survive as accessibility labels. Matches the
// sheet's result-nav chevron idiom. The whole-page control sits at the
// leading end, behind a hairline, in the same glyph grammar: one tap marks
// the page on screen as a region, the next tap unmarks it. The count is its
// own control: teal while a walk through every box may start (a tap starts
// it), grey while it may not. A one-page document gets
// the bar for its region count, without the page arrows or the control
// (the editor's … menu keeps Mark Whole Page for that case).

struct PageNavigationBar: View {
    @Environment(DocumentState.self) private var documentState
    @Environment(RedactionState.self) private var redactionState
    @Environment(\.undoManager) private var undoManager
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let pageCount = documentState.pageCount
        let marked = PageNavigationBar.isWholePageMarked(
            page: documentState.currentPageIndex, in: redactionState)
        HStack(spacing: ResectaTokens.Spacing.md) {
            // The whole-page control. Never disabled: on a page it can
            // show, the page on screen can always be marked or unmarked.
            // Marked, it sits on a plain teal disc with a white glyph — a
            // fill, never a second glass layer inside the glass bar.
            if PageNavigationBar.showsMarkControl(pageCount: pageCount) {
                Button {
                    PageNavigationBar.toggleWholePage(
                        redactionState: redactionState,
                        documentState: documentState,
                        undoManager: undoManager
                    )
                } label: {
                    Image(systemName: "rectangle.inset.filled")
                        .dynamicTypeSize(...PageNavigationBar.wholePageGlyphCeiling)
                        .foregroundStyle(marked ? AnyShapeStyle(Color.white) : AnyShapeStyle(.tint))
                        .frame(
                            width: ResectaTokens.TouchTarget.minimum,
                            height: ResectaTokens.TouchTarget.minimum
                        )
                        .background {
                            if marked {
                                Circle()
                                    .fill(ResectaTokens.BrandTeal.fill)
                                    .frame(
                                        width: PageNavigationBar.markedDiscDiameter,
                                        height: PageNavigationBar.markedDiscDiameter
                                    )
                            }
                        }
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(PageNavigationBar.wholePageActionLabel(marked: marked))
                .accessibilityAddTraits(marked ? .isSelected : [])
                .accessibilityIdentifier("pageNavMarkWholePage")
                .accessibilityShowsLargeContentViewer {
                    Label(PageNavigationBar.wholePageActionLabel(marked: marked), systemImage: "rectangle.inset.filled")
                }
                // The hairline between the control and the page arrows: an
                // overlay, centred in the stack's gap, so the bar is no wider
                // than without it. It takes no touch and is not spoken.
                .overlay(alignment: .trailing) {
                    Rectangle()
                        .fill(Color(.separator))
                        .frame(
                            width: PageNavigationBar.wholePageDividerWidth,
                            height: PageNavigationBar.wholePageDividerHeight(dynamicTypeSize: dynamicTypeSize)
                        )
                        .offset(x: (ResectaTokens.Spacing.md + PageNavigationBar.wholePageDividerWidth) / 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }

            if PageNavigationBar.showsChevrons(pageCount: pageCount) {
                Button {
                    PageNavigationBar.showPage(
                        max(0, documentState.currentPageIndex - 1),
                        documentState: documentState, redactionState: redactionState)
                } label: {
                    // This pair measured as the smallest
                    // interactive targets in the app (12.7×16.7 at Large
                    // type) — the bare glyph carried no hit-area floor.
                    Image(systemName: "chevron.left")
                        .frame(
                            width: ResectaTokens.TouchTarget.minimum,
                            height: ResectaTokens.TouchTarget.minimum
                        )
                        .contentShape(Rectangle())
                }
                // Label + identifier BEFORE `.disabled` — the header-section
                // modifier order, keeping the AX surface (and XCUI queries)
                // alive in the disabled state (first / last page).
                .accessibilityLabel("Previous page")
                .accessibilityIdentifier("pageNavPrevious")
                .disabled(documentState.currentPageIndex <= 0)
            }

            // Page position + region count for iPhone, in two halves side
            // by side, or stacked at the accessibility sizes, each on one
            // line (scaling down rather than breaking a word). The position
            // (and the dot) is ONE spoken element ("Page k of N, n
            // boxes"), the page menu on two or more pages. The count is
            // its own control: it starts the walk through every box.
            let count = redactionState.regions[documentState.currentPageIndex]?.count ?? 0
            let mayStart = BoxWalkSession.mayStart(redaction: redactionState, document: documentState)
            let stacks = PageNavigationBar.counterStacks(dynamicTypeSize: dynamicTypeSize)
            let pairLayout = stacks
                ? AnyLayout(VStackLayout(spacing: 0))
                : AnyLayout(HStackLayout(spacing: ResectaTokens.Spacing.xs))
            pairLayout {
                Group {
                    if PageNavigationBar.showsPageMenu(pageCount: pageCount) {
                        // On two or more pages the position opens the page
                        // menu. Its tappable frame is floored to the shared
                        // touch target round the drawing, without moving it.
                        PageMenu(pageCount: pageCount) {
                            positionDrawing(pageCount: pageCount, stacks: stacks)
                                .frame(minHeight: ResectaTokens.TouchTarget.minimum)
                                .contentShape(Rectangle())
                        }
                        .accessibilityHint(PageMenuWords.counterHint)
                    } else {
                        positionDrawing(pageCount: pageCount, stacks: stacks)
                            .accessibilityElement(children: .ignore)
                    }
                }
                .accessibilityLabel(PageNavigationBar.pageAccessibilityLabel(
                    page: documentState.currentPageIndex + 1,
                    pageCount: pageCount,
                    regionCount: count
                ))
                .accessibilityIdentifier("pageNavCounter")

                Button {
                    BoxWalkSession.start(redaction: redactionState, document: documentState)
                } label: {
                    countDrawing(count: count, mayStart: mayStart)
                        .frame(minWidth: ResectaTokens.TouchTarget.minimum,
                               minHeight: ResectaTokens.TouchTarget.minimum, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(CountButtonStyle())
                .disabled(!mayStart)
                .accessibilityLabel(PageNavigationBar.reviewBoxesLabel)
                .accessibilityValue(PageNavigationBar.regionCountLabel(count))
                .accessibilityHint(PageNavigationBar.reviewBoxesHint)
                .accessibilityIdentifier("pageNavReviewBoxes")
            }

            if PageNavigationBar.showsChevrons(pageCount: pageCount) {
                Button {
                    PageNavigationBar.showPage(
                        min(pageCount - 1, documentState.currentPageIndex + 1),
                        documentState: documentState, redactionState: redactionState)
                } label: {
                    Image(systemName: "chevron.right")
                        .frame(
                            width: ResectaTokens.TouchTarget.minimum,
                            height: ResectaTokens.TouchTarget.minimum
                        )
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Next page")
                .accessibilityIdentifier("pageNavNext")
                .disabled(documentState.currentPageIndex >= pageCount - 1)
            }
        }
        .padding(.horizontal, ResectaTokens.Spacing.md)
        .padding(.vertical, ResectaTokens.Spacing.sm)
        .glassEffect(.regular.interactive())
        // `.contain` scopes the bar identifier to the CONTAINER: a
        // bare identifier on a plain stack cascades onto every
        // descendant AX element (live-observed: both chevrons and the
        // counter all reported "pageNav"), which erases the per-button
        // identifiers the page-bar pin queries.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pageNav")
    }

    /// The position as drawn: "k of N", and the dot before the count when
    /// the two halves sit side by side.
    private func positionDrawing(pageCount: Int, stacks: Bool) -> some View {
        HStack(spacing: ResectaTokens.Spacing.xs) {
            Text("\(documentState.currentPageIndex + 1) of \(pageCount)")
                .font(.subheadline.monospacedDigit())

            if !stacks {
                // Decoration in the quaternary grey, hidden from
                // accessibility: the position's own label speaks the bar.
                Text("\u{B7}")
                    .foregroundStyle(.quaternary)
                    .padding(.horizontal, ResectaTokens.Spacing.xxs)
                    .accessibilityHidden(true)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
    }

    /// The count as drawn, in its colour for whether a walk may start.
    private func countDrawing(count: Int, mayStart: Bool) -> some View {
        Group {
            // The count's slot is as wide as the wider of "0 boxes"
            // and the live count (both laid out, one hidden), so the
            // bar keeps its width — and the whole-page control its
            // place under the finger — when a tap adds the first
            // region or removes the last.
            ZStack(alignment: .leading) {
                Text(PageNavigationBar.regionCountLabel(0))
                    .hidden()
                    .accessibilityHidden(true)
                Text(PageNavigationBar.regionCountLabel(count))
                    .foregroundStyle(PageNavigationBar.countStyle(mayStart: mayStart))
            }
            .font(.caption.monospacedDigit())
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
    }
}

/// The count's press: a dim while held, and nothing when disabled, so the
/// count keeps its own grey then.
private struct CountButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension PageNavigationBar {
    /// The count as a control, as VoiceOver reads it; its value is the
    /// count's words.
    static let reviewBoxesLabel = "Review Boxes"
    static let reviewBoxesHint = "Steps through every box, from this page."

    /// The count's colour: teal while a walk may start, the support grey
    /// while it may not.
    static func countStyle(mayStart: Bool) -> Color {
        mayStart ? ResectaTokens.BrandTeal.text : ResectaTokens.SemanticColor.supportText
    }

    /// The marked control's disc: the 44-pt circle inside the control's
    /// 46-pt touch floor.
    static let markedDiscDiameter: CGFloat = 44

    /// The largest text size the control's symbol grows to: at every larger
    /// size it is drawn as at this one, so it stays inside its disc.
    static let wholePageGlyphCeiling: DynamicTypeSize = .xxxLarge

    /// The disc left showing beyond the symbol's corners at the ceiling, at
    /// the least.
    static let wholePageGlyphMargin: CGFloat = 4

    /// The hairline after the control: 1 pt wide.
    static let wholePageDividerWidth: CGFloat = 1

    /// The hairline's height: 28 pt, or 44 pt at the accessibility sizes,
    /// where the counter stacks.
    static func wholePageDividerHeight(dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        counterStacks(dynamicTypeSize: dynamicTypeSize) ? 44 : 28
    }

    /// The control's words, which are also the undo steps' names: Mark on
    /// an unmarked page, Unmark on a marked one.
    static let markWholePageLabel = "Mark Whole Page"
    static let unmarkWholePageLabel = "Unmark Whole Page"

    static func wholePageActionLabel(marked: Bool) -> String {
        marked ? unmarkWholePageLabel : markWholePageLabel
    }

    /// The page arrows' page write: the page shown moves, and a parked
    /// search walk lets go of a current match on another page, so the
    /// strip's Apply never acts on a match out of view.
    static func showPage(_ page: Int, documentState: DocumentState, redactionState: RedactionState) {
        documentState.currentPageIndex = page
        redactionState.activeSearch?.yieldWalk(toPage: page)
    }

    /// At the accessibility sizes the counter stacks its position over its
    /// count: side by side, the pair wrapped a letter at a time.
    static func counterStacks(dynamicTypeSize: DynamicTypeSize) -> Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    /// The page arrows step between pages: none on a one-page document.
    static func showsChevrons(pageCount: Int) -> Bool { pageCount > 1 }

    /// The counter opens the page menu: not on a one-page document, where it
    /// stays the plain counter.
    static func showsPageMenu(pageCount: Int) -> Bool { pageCount > 1 }

    /// The bar's whole-page control: hidden on a one-page document, where
    /// the … menu's row keeps the action.
    static func showsMarkControl(pageCount: Int) -> Bool { pageCount > 1 }

    /// The region the whole-page action adds: the page's unit rectangle
    /// in normalized coordinates — invariant to the page's rotation and
    /// crop, clamped at run entry as every region is, skipped by the
    /// manual-term capture (it covers the page, so it names no term)
    /// and counted by the bar as one region.
    static func wholePageRegion() -> RedactionRegion {
        RedactionRegion(
            id: UUID(),
            normalizedRect: CGRect(x: 0, y: 0, width: 1, height: 1),
            source: .manual
        )
    }

    /// The page's whole-page region: the region the canvas draws as the
    /// page marked whole (`RedactionRegion.isWholePage`), so the bar and
    /// the canvas agree on one predicate.
    private static func wholePageRegion(on page: Int, in redactionState: RedactionState) -> RedactionRegion? {
        redactionState.regions[page]?.first { $0.isWholePage }
    }

    /// Whether `page` holds the whole-page region — the control's state.
    static func isWholePageMarked(page: Int, in redactionState: RedactionState) -> Bool {
        wholePageRegion(on: page, in: redactionState) != nil
    }

    /// The control's action on the page on screen — the bar's control and
    /// the … menu's row both call it. A marked page loses its whole-page
    /// region (one undo step named "Unmark Whole Page"); any other page is
    /// marked: one `.manual` unit-rect region through `addRegion`, the path
    /// a drawn region takes (the region version moves, the output is
    /// cleared, one undo step named "Mark Whole Page"). The page's other
    /// regions are never touched.
    static func toggleWholePage(
        redactionState: RedactionState,
        documentState: DocumentState,
        undoManager: UndoManager?
    ) {
        let page = documentState.currentPageIndex
        if let region = wholePageRegion(on: page, in: redactionState) {
            redactionState.removeRegion(
                region.id, page: page, undoManager: undoManager, actionName: unmarkWholePageLabel)
        } else {
            redactionState.addRegion(
                wholePageRegion(), page: page, undoManager: undoManager, actionName: markWholePageLabel)
        }
    }

    /// The counter's text for `count` regions on the page: "0 boxes",
    /// "1 box", else "N boxes".
    static func regionCountLabel(_ count: Int) -> String {
        "\(count) \(count == 1 ? "box" : "boxes")"
    }

    /// The counter's one spoken label: "Page k of N, n boxes" (the
    /// drawn counter dropped the word "Page"; the spoken form keeps it).
    static func pageAccessibilityLabel(page: Int, pageCount: Int, regionCount: Int) -> String {
        "Page \(page) of \(pageCount), \(regionCountLabel(regionCount))"
    }
}
