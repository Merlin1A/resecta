import Foundation
import RedactionEngine

extension RedactionState {
    // MARK: - Shared commit + the one undo implementation

    /// The single write-back transaction every apply origin commits
    /// through: one `regionVersion` bump, region + reverse-index
    /// insert, metadata + audit merge, verification/output
    /// invalidation, the run's deselection parts, and ONE undo
    /// registration. Undo removes the created regions with their metadata
    /// AND audit records in lockstep, takes off the words the apply put
    /// under earlier boxes (`WordsUnderBox`) and gives back the deselection
    /// parts it found; redo commits the same Apply again through here, its
    /// words under its own `apply` id, so it can be undone again, as often
    /// as it is redone.
    func commitApply(
        createdRegions: [Int: [RedactionRegion]],
        createdMetadata: [UUID: RegionMetadata],
        createdAudit: [UUID: MatchAuditSnapshot],
        words: [UUID: [WordsUnderBox]], apply: UUID,
        actionName: String,
        runDeselectionParts: [RunDeselectionPart],
        undoManager: UndoManager?
    ) {
        let partsBefore = pendingRunDeselectionParts
        pendingRunDeselectionParts = runDeselectionParts
        regionVersion += 1
        for (page, newRegions) in createdRegions {
            regions[page, default: []].append(contentsOf: newRegions)
            for region in newRegions { regionPageIndex[region.id] = page }
        }
        regionMetadata.merge(createdMetadata) { _, new in new }
        appliedMatchAudit.merge(createdAudit) { _, new in new }
        putWords(words)
        regionsModifiedSinceVerification = true
        clearOutput()

        let snapshot = createdRegions
        let metaSnapshot = createdMetadata
        let auditSnapshot = createdAudit
        registerUndo(undoManager, actionName) { target in
            // The Undo speaks its own line: a selected box it takes away
            // holds the selection line.
            target.holdSelectionLine(for: target.selectedRegionIDs.subtracting(snapshot.values.joined().map(\.id)))
            for (page, newRegions) in snapshot {
                let idsToRemove = Set(newRegions.map(\.id))
                target.regions[page]?.removeAll { idsToRemove.contains($0.id) }
                for id in idsToRemove { target.regionPageIndex.removeValue(forKey: id) }
                target.selectedRegionIDs.subtract(idsToRemove)
            }
            for id in metaSnapshot.keys {
                target.regionMetadata.removeValue(forKey: id)
            }
            for id in auditSnapshot.keys {
                target.appliedMatchAudit.removeValue(forKey: id)
            }
            target.takeWords(ofApply: apply)
            target.regionsModifiedSinceVerification = true
            target.clearOutput()
            target.pendingRunDeselectionParts = partsBefore
            // The undo leg is a region mutation like any other: bump
            // `regionVersion` so the overlay refresh gate and the search
            // sheet's applied-marker `.onChange` observe the removal.
            target.regionVersion += 1
            target.registerUndo(undoManager, actionName) { target2 in
                // Redo is the same commit again. It registers its own Undo, so
                // the next Undo takes back this Apply and not the step before
                // it. The sheet's applied markers come back with the audit
                // (`derivedSearchMarkers(for:)`), and a re-apply over the
                // regions no-ops as "already covered".
                target2.commitApply(
                    createdRegions: snapshot, createdMetadata: metaSnapshot, createdAudit: auditSnapshot,
                    words: words, apply: apply,
                    actionName: actionName, runDeselectionParts: runDeselectionParts, undoManager: undoManager)
            }
        }
    }
}
