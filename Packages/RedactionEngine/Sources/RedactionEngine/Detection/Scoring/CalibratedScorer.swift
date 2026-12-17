import Foundation

// Posterior composition of raw detection scores with the learned context term.
//
// The doctype softmax temperature file
// (`Resources/Classifier/doctype-temperature.json`, written by the data
// pipeline) stays bundled and listed in the signed asset manifest, so a
// damaged copy still reports through the startup diagnostics; no code reads
// its value.

struct CalibratedScorer: Sendable {

    init() {}

    /// Posterior = σ(logit(raw) + contextLogit). `contextLogit` is the learned
    /// context log-odds; it defaults to 0, so a family the scorer does not
    /// cover keeps its raw detector score.
    func posterior(raw: Double, contextLogit: Double = 0) -> Double {
        Logit.sigmoid(Logit.logit(raw) + contextLogit)
    }
}
