import SwiftUI

/// An in-app page opened from the results screen (What Boxes Can Show, from
/// the boxes line's link row), under the capture cover: while the screen is
/// recorded or mirrored the sheet shows the cover in place of the page, as
/// every other sheet over the document does. The results screen reads the
/// monitor once and passes it here as a value (`ShieldedSheetContent`).
struct ResultsPageSheet: View {
    let document: LegalDocument
    let captureMonitor: ScreenCaptureMonitor

    var body: some View {
        LegalDocumentView(document: document)
            .shieldedSheetContent(monitor: captureMonitor)
    }
}
