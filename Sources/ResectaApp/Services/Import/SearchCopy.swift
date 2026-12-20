import Foundation
import PDFKit
import RedactionEngine

/// The per-consumer copy the search and the live preview read, made from
/// the open document (`SearchCopyMaker`). A source that was unlocked with a
/// password re-emits its bytes still encrypted for the 40- and 128-bit
/// revisions, so the copy opens locked and would read no text; it is
/// unlocked here with the session's password. A copy that stays locked, or
/// bytes PDFKit cannot emit, come back as nil: the callers' existing nil
/// path shows the "could not prepare" toast — a locked copy is an error,
/// never zero matches.
nonisolated enum SearchCopy {
    /// The copy a caller reads, from its source and the session's password.
    typealias Maker = @Sendable (SearchCopySource, DocumentPasswordHolder) -> SendablePDFDocument?

    static func make(
        of source: SearchCopySource,
        unlockingWith holder: DocumentPasswordHolder
    ) -> SendablePDFDocument? {
        SearchCopyMaker.copy(of: source) { document in
            _ = holder.withPassword { document.unlock(withPassword: $0) }
        }.map(SendablePDFDocument.init)
    }
}
