import Testing
import Foundation
@testable import ResectaApp

// The editor's announcement observers: a delete says what happened, the
// hover popover stays down while the search sheet or the capture cover is up, and the nearby-
// match nudge offers to mark the match.
@Suite("Editor announcement observers", .tags(.overlay))
@MainActor
struct EditorAnnouncementObserversTests {

    @Test("A delete announces the delete, not a cleared selection")
    func deleteAnnouncesItself() {
        #expect(EditorAnnouncementObservers.selectionAnnouncement(newCount: 0, regionsRemoved: 1)
                == PDFViewCoordinator.commitAnnouncement(.deleted))
        #expect(EditorAnnouncementObservers.selectionAnnouncement(newCount: 0, regionsRemoved: 0)
                == "Selection cleared")
        #expect(EditorAnnouncementObservers.selectionAnnouncement(newCount: 3, regionsRemoved: 0)
                == "3 regions selected")
    }

    @Test("Deleting two boxes speaks once")
    func deletingTwoSpeaksOnce() {
        // "Deleted 2 regions." is the message's own words, spoken by the
        // queue; the selection line says nothing beside it.
        #expect(EditorAnnouncementObservers.selectionAnnouncement(newCount: 0, regionsRemoved: 2) == nil)
        #expect(EditorAnnouncementObservers.selectionAnnouncement(newCount: 0, regionsRemoved: 5) == nil)
    }

    @Test("No hover popover while the search sheet is up")
    func noHoverPopoverOverTheSheet() {
        #expect(EditorAnnouncementObservers.showsHoverPopover(hasMetadata: true, searchSheetUp: false, shielded: false))
        #expect(!EditorAnnouncementObservers.showsHoverPopover(hasMetadata: true, searchSheetUp: true, shielded: false))
    }

    @Test("The region popover is not shown under the cover")
    func noHoverPopoverUnderTheCover() {
        var rows = 0
        for hasMetadata in [false, true] {
            for searchSheetUp in [false, true] {
                for shielded in [false, true] {
                    rows += 1
                    #expect(EditorAnnouncementObservers.showsHoverPopover(
                        hasMetadata: hasMetadata, searchSheetUp: searchSheetUp, shielded: shielded)
                        == (hasMetadata && !searchSheetUp && !shielded),
                        "metadata \(hasMetadata), search \(searchSheetUp), cover \(shielded)")
                }
            }
        }
        #expect(rows == 8)
    }

    @Test("Undo and Redo name the step with its page, or with its page count")
    func undoRedoAnnouncement() {
        #expect(EditorAnnouncementObservers.undoRedoAnnouncement(
            .init(pages: [2], name: "Add Region", serial: 1), pageCount: 5) == "Add Region, page 3 of 5")
        #expect(EditorAnnouncementObservers.undoRedoAnnouncement(
            .init(pages: [0, 2], name: "Delete Regions", serial: 2), pageCount: 5) == "Delete Regions, on 2 pages")
    }

    @Test("The nearby-match nudge reads its copy")
    func nudgeCopy() {
        #expect(EditorAnnouncementObservers.nudgeToastMessage == "1 match nearby. Mark it too?")
        #expect(EditorAnnouncementObservers.nudgeToastActionLabel == "Mark")
    }
}
