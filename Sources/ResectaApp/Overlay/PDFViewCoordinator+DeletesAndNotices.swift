import UIKit
import PDFKit
import RedactionEngine

// What the coordinator's commits say, and its deletes: the commit
// announcements VoiceOver hears, the too-small draw's notice, and the
// long-press menu's and VoiceOver's deletes, each on the window's undo
// manager. The commits themselves stay in the class, where the canvas
// touch harness's subclass overrides them. Also the closed document's
// release after SwiftUI's update (`releaseAfterUpdate(from:)`).

extension PDFViewCoordinator {

    /// What a commit announces to VoiceOver.
    enum CommitAnnouncement {
        case resized
        case deleted
    }

    static func commitAnnouncement(_ kind: CommitAnnouncement) -> String {
        switch kind {
        case .resized: return "Box resized"
        case .deleted: return "Box deleted"
        }
    }

    /// Post the too-small draw's notice as a toast. False when no toast
    /// queue is attached, so the overlay speaks it instead.
    @discardableResult
    func noteRegionTooSmall(forPage: Bool = false) -> Bool {
        guard let toastManager else { return false }
        toastManager.post(forPage ? .boxTooSmallForPage : .boxTooSmall)
        return true
    }

    /// Delete a specific region by ID: the long-press menu's Delete and
    /// the VoiceOver custom action. It registers on the window's undo
    /// manager, the one the canvas gestures use, so the delete is its own
    /// undoable step; the rest of a multi-selection stays selected.
    func deleteRegion(_ id: UUID, page: Int) {
        redactionState?.removeRegion(id, page: page, undoManager: pdfView?.window?.undoManager)
        refreshOverlay(for: page)
        UIAccessibility.post(notification: .announcement, argument: Self.commitAnnouncement(.deleted))
    }

    /// The long-press menu's Delete N Regions: the one delete rule, on the
    /// window's undo manager, with its notice for several. The one door for
    /// the menu's selection delete.
    func deleteSelection() {
        guard let state = redactionState else { return }
        let outcome = RegionDeleteRule.deleteSelection(
            redactionState: state, undoManager: pdfView?.window?.undoManager, toastManager: toastManager)
        for page in outcome.pages { refreshOverlay(for: page) }
    }

    /// Takes a closed document out of the view on the next main-actor turn.
    ///
    /// PDFKit's inner document view asks for first responder when it is
    /// made, and removing it makes it resign. Inside `updateUIView` that
    /// resignation re-enters SwiftUI's graph in the middle of its own update,
    /// which can loop without end and freeze the app. The old canvases go at
    /// once; the view is held until the turn runs, so the document always
    /// leaves it. A document opened before then is left alone.
    func releaseAfterUpdate(from pdfView: PDFView) {
        activeOverlays.removeAll()
        Task { @MainActor in
            guard documentState?.sourceDocument == nil else { return }
            assign(nil, to: pdfView)
        }
    }
}
