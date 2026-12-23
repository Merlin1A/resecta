import Testing
import Foundation
@testable import ResectaApp

// Mend as you go, where it is wired: the sheet's Apply Task, the walk's
// parking focus and the page chip, the selection observer, the selection
// writers' hold, the clears, and the canvas's three configure calls. These
// sit in view code a host test cannot run, so they are pinned by source,
// in `WalkSeamTests`' form.
@Suite("Mend seam", .tags(.search))
struct MendSeamTests {

    @Test("S1: the card's Apply selects inside the search-result origin, after the outcome and before the receipt")
    func applySelectsAfterTheOutcome() throws {
        let trigger = try loadRepoFile("Sources/ResectaApp/Views/Search/SearchAndRedactSheet+Trigger.swift")
        let body = try slice(trigger, from: "func applySearchSelection(", to: "func applySelectedSearchResults(")
        #expect(Self.inOrder(body, ["guard let outcome", "if case .searchResult(let id) = origin {\n                redactionState.selectAfterCardApply(",
                                    "ApplyFeedback.deliver("]),
                "the select is the first line inside the card's origin, after the outcome and before the receipt")
        #expect(body.components(separatedBy: "selectAfterCardApply(").count - 1 == 1, "one call, in the card's origin")
    }

    @Test("S2: the follow is in the parking branch only, after the page chip's park, and not in the step")
    func followOnlyWhereTheSheetParks() throws {
        let walk = try loadRepoFile("Sources/ResectaApp/Views/Search/SearchAndRedactSheet+Walk.swift")
        let focus = try slice(walk, from: "func focusWalk(onPage page: Int, normalizedRect: CGRect, parking: Bool)",
                              to: "func showPage(")
        let parking = try slice(String(focus), from: "if parking {", to: "} else if")
        #expect(parking.contains("followWalk("), "the parking branch follows")
        let after = try slice(String(focus), from: "} else if", to: "\n    }\n")
        #expect(!after.contains("followWalk("), "J and K do not follow")
        let chip = try slice(walk, from: "func showPage(", to: "func stepWalk(")
        #expect(Self.inOrder(chip, ["selectedDetent = .compactFloat", "followWalk("]), "case 15: the page chip follows after its park")
        let step = try slice(walk, from: "func stepWalk(", to: "\n    }\n")
        #expect(!step.contains("followWalk("), "the step follows through the seam, not itself")
    }

    @Test("S3: the observer reads and clears the hold before its guard, and posts the line selectionLine gives")
    func observerClearsBeforeTheGuard() throws {
        let observers = try loadRepoFile("Sources/ResectaApp/Views/EditorAnnouncementObservers.swift")
        let closure = try slice(observers, from: "VoiceOver announcement on selection count change",
                                to: "After Undo or Redo")
        #expect(Self.inOrder(closure, ["walkSelection = nil", "let line = Self.selectionLine(", "UIAccessibility.isVoiceOverRunning"]),
                "the hold is cleared before the guard, on every fire")
        #expect(closure.contains("toastManager.announce(line)"))
        #expect(!closure.contains("selectionAnnouncement("), "the closure speaks only through selectionLine")
    }

    @Test("S4: the hold comes just before every walk write of the selection, and before the Apply undo's loop")
    func holdPrecedesEveryWrite() throws {
        for path in ["Sources/ResectaApp/State/RedactionState+Mend.swift", "Sources/ResectaApp/State/BoxWalkSession.swift"] {
            let lines = try loadRepoFile(path).components(separatedBy: "\n")
            let writes = lines.indices.filter { Self.writesSelection(lines[$0]) }
            #expect(!writes.isEmpty, "\(path) writes the selection")
            for index in writes {
                let before = lines[..<index].last { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
                #expect(before.contains("holdSelectionLine(for:"), "\(path):\(index + 1) is directly preceded by the hold")
            }
        }
        let commit = try loadRepoFile("Sources/ResectaApp/State/RedactionState+SharedCommit.swift")
        let undo = try slice(commit, from: "registerUndo(undoManager, actionName) { target in",
                             to: "target.registerUndo(undoManager, actionName) { target2 in")
        #expect(Self.inOrder(undo, ["holdSelectionLine(for:", "for (page, newRegions) in snapshot"]), "the hold precedes the undo's loop")
        let undoWrites = undo.components(separatedBy: "\n").filter(Self.writesSelection)
        #expect(undoWrites.count == 1 && undoWrites[0].contains("target.selectedRegionIDs.subtract(idsToRemove)"),
                "the loop holds the closure's only write")
        let redo = try slice(commit, from: "target.registerUndo(undoManager, actionName) { target2 in", to: "\n    }\n}")
        #expect(redo.components(separatedBy: "\n").filter(Self.writesSelection).isEmpty, "the redo writes no selection")
        #expect(redo.contains("target2.commitApply("), "the redo is the same commit again")
        let commitWrites = try slice(commit, from: "func commitApply(", to: "registerUndo(undoManager, actionName) { target in")
        #expect(commitWrites.components(separatedBy: "\n").filter(Self.writesSelection).isEmpty,
                "nor does the commit it repeats")
    }

    @Test("S5: the document's reset and the sheet's dismissal clear the hold")
    func theClearsAreWired() throws {
        let state = try loadRepoFile("Sources/ResectaApp/State/RedactionState.swift")
        let reset = try slice(state, from: "private func resetDocumentSession() {", to: "\n    }\n")
        #expect(reset.contains("walkSelection = nil"))
        let didSet = try slice(state, from: "var activeSearch: SearchState? {", to: "\n    }\n")
        let nilBranch = try slice(String(didSet), from: "if activeSearch == nil {", to: "}")
        #expect(nilBranch.contains("walkSelection = nil"))
    }

    @Test("S6: each of the coordinator's configure calls passes the focused pieces and their boxes")
    func configureCallsPassTheFocus() throws {
        let coordinator = try loadRepoFile("Sources/ResectaApp/Overlay/PDFViewCoordinator.swift")
        let calls = coordinator.components(separatedBy: "overlay.configure(").dropFirst()
        #expect(calls.count == 3)
        for call in calls {
            let arguments = call.components(separatedBy: "\n")
                .prefix { $0.trimmingCharacters(in: .whitespaces) != ")" }.joined(separator: "\n")
            #expect(arguments.contains("focusedPieceBoxes:") && arguments.contains("focusedPieceIDs:"))
        }
    }

    // MARK: - Helpers (WalkSeamTests' loadRepoFile idiom)

    /// Whether every needle is found in `source`, each after the one before.
    private static func inOrder(_ source: Substring, _ needles: [String]) -> Bool {
        var from = source.startIndex
        for needle in needles {
            guard let found = source.range(of: needle, range: from..<source.endIndex) else { return false }
            from = found.upperBound
        }
        return true
    }

    /// A line that writes `selectedRegionIDs` (assigns it, or changes it in place).
    private static func writesSelection(_ line: String) -> Bool {
        line.range(of: #"selectedRegionIDs\s*(=[^=]|\.(subtract|insert|remove|formUnion|formIntersection)\()"#,
                   options: .regularExpression) != nil
    }

    private struct SliceMissing: Error {}

    private func slice(_ source: String, from start: String, to end: String) throws -> Substring {
        guard let s = source.range(of: start),
              let e = source.range(of: end, range: s.upperBound..<source.endIndex)
        else { throw SliceMissing() }
        return source[s.lowerBound..<e.lowerBound]
    }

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
