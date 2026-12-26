import Foundation
import PDFKit
import RedactionEngine

/// The per-consumer copy the search and the live preview read, built from
/// the open document's bytes. A source that was unlocked with a password
/// re-emits its bytes still encrypted for the 40- and 128-bit revisions, so
/// the copy opens locked and would read no text; it is unlocked here with
/// the session's password. A copy that stays locked, or bytes PDFKit cannot
/// emit, come back as nil: the callers' existing nil path shows the
/// "could not prepare" toast — a locked copy is an error, never zero
/// matches.
nonisolated enum SearchCopy {
    static func make(
        of source: SendablePDFDocument,
        unlockingWith holder: DocumentPasswordHolder
    ) -> SendablePDFDocument? {
        let made = DocumentState.makeSearchCopy(of: source) { document in
            _ = holder.withPassword { document.unlock(withPassword: $0) }
        }
        guard let copy = made, !copy.document.isLocked else { return nil }
        return copy
    }
}
