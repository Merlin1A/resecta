import Foundation
import PDFKit
import PDFKitGuard

/// The open document and the bytes it was read from. Search, Scan, the page
/// reads, the live preview and the Search Re-check's coverage check each read
/// their own copy of it (`SearchCopyMaker`), never the instance the on-screen
/// view draws.
public struct SearchCopySource: Sendable {
    public let document: SendablePDFDocument
    public let bytes: Data
    public init(document: SendablePDFDocument, bytes: Data) {
        self.document = document
        self.bytes = bytes
    }
}

/// Makes the private copy a search reads.
public enum SearchCopyMaker {
    /// A copy of `source` that no other reader holds: PDFKit's write of the
    /// open document, read back. `unlock` is called on a copy that opens
    /// locked (a password document whose bytes re-emit encrypted). nil when
    /// the write fails (an unreadable `/Info` key: `RSGuardedDataRepresentation`)
    /// or the copy stays locked; a locked copy would read as a document with
    /// no text.
    public static func copy(of source: SearchCopySource, unlock: (PDFDocument) -> Void = { _ in }) -> PDFDocument? {
        guard let data = RSGuardedDataRepresentation(source.document.document),
              let copy = PDFDocument(data: data) else { return nil }
        if copy.isLocked { unlock(copy) }
        guard !copy.isLocked else { return nil }
        return copy
    }
}
