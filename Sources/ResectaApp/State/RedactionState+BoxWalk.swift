import Foundation

// The bottom slot's two occupants, the Search sheet and the walk through
// every box, leave it together when a document's session or a run begins.

extension RedactionState {

    /// Cancels and drops any in-flight search, so its sheet does not linger
    /// (the `activeSearch` didSet does not itself cancel the search task),
    /// then ends a live walk through the boxes with `reason` and clears it.
    /// The document-lifecycle reset passes `.reset`: the walk was through the
    /// prior document's boxes. The Apply seam in
    /// `PipelineCoordinator.runFullPipeline` passes `.runStarted`: the run
    /// owns the boxes. Idempotent.
    ///
    /// `boxWalk` is set by `BoxWalkSession.start` and cleared by its
    /// `end(_:)`; at most one walk is live, and never beside `activeSearch`.
    func dismissSearchAndWalk(walkEnds reason: BoxWalkSession.EndReason) {
        dismissActiveSearch()
        boxWalk?.end(reason)
        boxWalk = nil
    }
}
