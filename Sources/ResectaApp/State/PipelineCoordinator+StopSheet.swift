import Foundation

// The stop at Redact, when the editor presents it as a sheet: what changes
// before the sheet takes the bottom slot.

extension PipelineCoordinator {

    /// Records the stop the editor presents as a sheet; its answer enters
    /// `runFullPipeline`'s funnel again. A live walk through the boxes ends
    /// first, for the stop (`.stopShown`): the stop takes its slot.
    func holdForStopAnswer(_ refusal: DocumentState.RedactRefusal) {
        redactionState.boxWalk?.end(.stopShown)
        documentState.redactRefusalAwaitingAnswer = refusal
    }
}
