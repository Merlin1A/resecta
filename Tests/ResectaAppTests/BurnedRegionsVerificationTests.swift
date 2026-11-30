import Testing
import Foundation
import CoreGraphics
@testable import ResectaApp
@testable import RedactionEngine

// Verification checks the regions the run burned, as burned into each
// page (clamped to the page), never the editor's live regions as they
// stand when verification starts. A box under the size floor never reaches
// a run's checks: Redact refuses it up front, and past that refusal the
// run stops at its own entry, before any file is written. A
// live region that differs from the burned set, here one added on a page
// the run did not burn, must not reach the checks: a report that credits
// a box the file does not have reads as covered when it is not.
// `beforeVerificationLoadsSeam` changes the live regions as verification
// starts; `verificationRegionsSeam` observes what the checks receive.

@Suite("Verification reads the burned regions", .tags(.coordination))
@MainActor
struct BurnedRegionsVerificationTests {

    private func region(_ rect: CGRect) -> RedactionRegion {
        RedactionRegion(id: UUID(), normalizedRect: rect, source: .manual)
    }

    @Test("A live region added as verification starts never reaches the checks",
          .timeLimit(.minutes(2)))
    func verificationReceivesTheBurnedSet() async throws {
        let coord = makeLoadedCoordinator(document: makeMultiPagePDFDocument(pages: 2))
        let burned = region(CGRect(x: 0.1, y: 0.8, width: 0.8, height: 0.05))
        coord.redactionState.addRegion(burned, page: 0, undoManager: nil)
        let unburned = region(CGRect(x: 0.2, y: 0.2, width: 0.3, height: 0.1))

        coord.beforeVerificationLoadsSeam = { [weak coord] in
            // A live change the run did not burn, made without the edit
            // path's output reset (the gap a mid-run undo or redo opened).
            coord?.redactionState.regions[1] = [unburned]
        }
        var received: [Int: [RedactionRegion]]?
        coord.verificationRegionsSeam = { received = $0 }

        coord.runFullPipeline(documentOverride: .secureRasterization)
        let task = try #require(coord.documentState.activePipelineTask, "the run started")
        await task.value

        let regions = try #require(received, "verification ran its checks (else it failed earlier: simulator resources)")
        #expect(regions[1] == nil, "a region on a page the run did not burn reached the checks")
        #expect(regions[0]?.map(\.id) == [burned.id], "page 1's checks receive the burned box only")
    }

    @Test("Past the Redact refusal, a box under the size floor stops the run at its entry: no checks, no file",
          .timeLimit(.minutes(2)))
    func aBoxUnderTheFloorStopsTheRun() async throws {
        let coord = makeLoadedCoordinator(document: makeMultiPagePDFDocument(pages: 2))
        let burned = region(CGRect(x: 0.1, y: 0.8, width: 0.8, height: 0.05))
        let underTheFloor = region(CGRect(x: 0.5, y: 0.5, width: 0.0005, height: 0.0005))
        coord.redactionState.addRegion(burned, page: 0, undoManager: nil)
        coord.redactionState.addRegion(underTheFloor, page: 0, undoManager: nil)
        var received: [Int: [RedactionRegion]]?
        coord.verificationRegionsSeam = { received = $0 }

        // The run the funnel starts, without the funnel's refusal, which
        // refuses this box up front: as only a fault could reach it.
        coord.startFullPipeline(documentOverride: .secureRasterization)
        let task = try #require(coord.documentState.activePipelineTask, "the run started")
        await task.value

        guard case .failed(let error, _) = coord.documentState.phase,
              case .redactionError(.boxesNotPainted(pageIndex: 0)) = error else {
            Issue.record("expected the run's entry stop on page 1, got \(coord.documentState.phase)")
            return
        }
        #expect(received == nil, "the checks ran on a run that stopped at its entry")
        #expect(coord.redactionState.outputURL == nil, "nothing was exported")
    }
}
