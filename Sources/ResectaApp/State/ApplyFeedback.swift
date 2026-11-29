import UIKit

// What an Apply says once its boxes are made. The result set's first
// "Marked" receipt reminds the person that nothing is redacted until they
// tap Redact; once that reminder has been drawn, a later Apply from the
// small card says only "Applied" and taps, and the receipt is held back.
// Applies from the full sheet always post their receipt. An Apply that
// makes nothing, with nothing already covered, says nothing.

enum ApplyFeedback {

    /// The decision for one Apply.
    enum Answer: Equatable {
        /// Post the "Marked" receipt with these counts.
        case post(applied: Int, alreadyCovered: Int)
        /// Hold the receipt back and say "Applied".
        case announceApplied
        /// Nothing was made and nothing was already covered.
        case nothing
    }

    /// `.nothing` when there is no receipt to give; `.announceApplied` for
    /// an Apply from the card once the result set's reminder has been
    /// drawn; `.post` otherwise.
    static func answer(fromCard: Bool, reminderShown: Bool, applied: Int, alreadyCovered: Int) -> Answer {
        guard CommitFeedback.markedMessage(applied: applied, alreadyCovered: alreadyCovered) != nil else {
            return .nothing
        }
        if fromCard, reminderShown { return .announceApplied }
        return .post(applied: applied, alreadyCovered: alreadyCovered)
    }

    /// Decide and deliver. A posted receipt carries its event in
    /// `search.reminderEvent` before the post, because a receipt drawn at
    /// once calls back inside `post`. Every card Apply that makes a box
    /// taps once: the queue taps a receipt it draws at once, and this
    /// taps for a card receipt left waiting and for "Applied".
    @discardableResult
    static func deliver(
        applied: Int,
        alreadyCovered: Int,
        origin: RedactionState.ApplyOrigin,
        search: SearchState,
        toasts: ToastQueueManager,
        haptic: @MainActor () -> Void = { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    ) -> Answer {
        let fromCard: Bool
        if case .searchResult = origin { fromCard = true } else { fromCard = false }
        let answer = answer(
            fromCard: fromCard, reminderShown: search.reminderShownForResultSet,
            applied: applied, alreadyCovered: alreadyCovered)
        switch answer {
        case .nothing:
            break
        case .announceApplied:
            toasts.announce(AppliedFilter.applied.rawValue)
            haptic()
        case let .post(applied, alreadyCovered):
            let event = MessageEvent()
            search.reminderEvent = event
            let drawn: @MainActor (MessageEvent) -> Void = { [weak search] shown in
                search?.reminderDrawn(shown)
            }
            toasts.post(.marked(applied: applied, alreadyCovered: alreadyCovered), event: event, onFirstShown: drawn)
            if fromCard, !search.reminderShownForResultSet { haptic() }
        }
        return answer
    }
}
