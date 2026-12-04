import Testing
import Foundation
@testable import ResectaApp

// At the Apply seam, the editor's ONE
// `.sheet(item:)` slot reads `redactionState.activeSearch` and sits above
// the phase switch, so a Search/Scan session that survives Redact rides the
// compact float over the progress card, the results screen and its pushes,
// and Keep Editing comes back with Scan / Search disabled. The shared
// teardown (`dismissActiveSearch()`, called by `dismissSearchAndWalk(walkEnds:)`,
// which also ends a walk through the boxes) runs in `runFullPipeline` right
// after its start guard, which the purge re-run also goes through, and
// `clearAll()` and `clearForNewDocument()` use the same helper. Pinned here without a
// SwiftUI host: the helper's behaviour and the seams that call it.
@Suite("RedactionState dismissActiveSearch")
@MainActor
struct RedactionStateDismissActiveSearchTests {

    @Test("dismissActiveSearch drops the live session and is idempotent")
    func dismissDropsTheSession() {
        let state = RedactionState()
        let search = SearchState()
        state.activeSearch = search
        #expect(state.activeSearch != nil)

        state.dismissActiveSearch()
        #expect(state.activeSearch == nil)

        state.dismissActiveSearch()
        #expect(state.activeSearch == nil, "a second call is a no-op")
    }

    @Test("Source pin: runFullPipeline tears the session down right after its start guard, before any phase transition")
    func runFullPipelineTearsDownFirst() throws {
        let source = try loadRepoFile("Sources/ResectaApp/State/PipelineCoordinator.swift")
        guard let fn = source.range(of: "func runFullPipeline(documentOverride: PipelineMode?) {"),
              let startGuard = source.range(
                of: "if let refusal = documentState.redactRefusal(with: redactionState, planShown: planShown(under: runSettings)) {",
                range: fn.upperBound..<source.endIndex),
              let teardown = source.range(
                of: "redactionState.dismissSearchAndWalk(walkEnds: .runStarted)",
                range: startGuard.upperBound..<source.endIndex),
              let firstTransition = source.range(
                of: ".transition(to:",
                range: startGuard.upperBound..<source.endIndex)
        else {
            Issue.record("Could not locate the runFullPipeline seam")
            return
        }
        #expect(teardown.lowerBound < firstTransition.lowerBound,
                "the teardown precedes the first phase transition of the run")
        let prologue = source[startGuard.upperBound..<firstTransition.lowerBound]
        #expect(!prologue.contains("activeSearch ="),
                "no other activeSearch write rides the run's prologue")
    }

    @Test("Source pin: the purge re-run leaves the teardown to the run, and both lifecycle resets use the shared teardown")
    func sharedTeardownIsAdopted() throws {
        let editor = try loadRepoFile("Sources/ResectaApp/Views/DocumentEditorView+ScenePhase.swift")
        guard let purge = editor.range(of: "static func prepareForPurgeRerun("),
              let end = editor.range(of: "\n    }\n", range: purge.upperBound..<editor.endIndex)
        else {
            Issue.record("Could not locate prepareForPurgeRerun")
            return
        }
        #expect(!editor[purge.upperBound..<end.lowerBound].contains("dismissActiveSearch()"),
                "the preamble leaves the session to the run's start guard; runFullPipeline tears it down")

        let state = try loadRepoFile("Sources/ResectaApp/State/RedactionState.swift")
        #expect(state.contains("    func dismissActiveSearch() {"), "the one teardown")
        #expect(state.contains("\n        dismissSearchAndWalk(walkEnds: .reset)\n"),
                "the teardown both lifecycle resets reach, with the walk's end beside it")
        let both = try loadRepoFile("Sources/ResectaApp/State/RedactionState+BoxWalk.swift")
        guard let call = both.range(of: "func dismissSearchAndWalk(walkEnds reason: BoxWalkSession.EndReason) {"),
              let callEnd = both.range(of: "\n    }\n", range: call.upperBound..<both.endIndex)
        else {
            Issue.record("Could not locate dismissSearchAndWalk")
            return
        }
        #expect(both[call.upperBound..<callEnd.lowerBound].contains("\n        dismissActiveSearch()\n"),
                "the search goes through the shared teardown first")
        // The call form (indented, on its own line) — the declaration and
        // the doc comments that name the helper are not calls.
        let resets = state.components(separatedBy: "\n        resetDocumentSession()\n").count - 1
        #expect(resets == 2, "clearForNewDocument + clearAll each call the one teardown (read \(resets))")
    }

    @Test("Source pin: the results-screen Home routes through handleHomeTap")
    func verifiedHomeRoutesThroughHandleHomeTap() throws {
        let editor = try loadRepoFile("Sources/ResectaApp/Views/DocumentEditorToolbar.swift")
        guard let id = editor.range(of: ".accessibilityIdentifier(\"verificationDoneButton\")") else {
            Issue.record("Could not locate verificationDoneButton")
            return
        }
        let start = editor.index(id.lowerBound, offsetBy: -600, limitedBy: editor.startIndex) ?? editor.startIndex
        let button = editor[start..<id.lowerBound]
        #expect(button.contains("handleHomeTap()"))
        #expect(!button.contains("showDoneConfirmation = true"),
                "the direct dialog raise is gone — it could not present over a live sheet")
    }

    /// Mirrors `HonestySurfacesTests.loadRepoFile`.
    private func loadRepoFile(
        _ relativePath: String, from file: StaticString = #filePath
    ) throws -> String {
        let repoRoot = URL(fileURLWithPath: "\(file)")
            .deletingLastPathComponent()   // Tests/ResectaAppTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // <repo root>
        return try String(
            contentsOf: repoRoot.appendingPathComponent(relativePath),
            encoding: .utf8)
    }
}
