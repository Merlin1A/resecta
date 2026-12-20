import Foundation
import PDFKit
import RedactionEngine

/// The per-consumer copy the search and the live preview read, made from
/// the bytes the open document was read from (`SearchCopyMaker`). A
/// password document's bytes keep their encryption, so its copy opens
/// locked and would read no text; it is unlocked here with the session's
/// password. A copy that stays locked, or bytes that do not open as the
/// open document's pages, come back as nil: the callers' existing nil path
/// shows the "could not prepare" toast — a locked copy is an error, never
/// zero matches.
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
