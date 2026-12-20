import Foundation
import PDFKit

/// The open document and the bytes it was read from. Search, Scan, the page
/// reads, the live preview and the Search Re-check's coverage check each read
/// their own copy of it (`SearchCopyMaker`), never the instance the on-screen
/// view draws.
public struct SearchCopySource: Sendable {
    public let document: SendablePDFDocument
    public let bytes: Data
    /// The open document's page count, read when the source is made, on the
    /// thread that owns the document.
    public let pageCount: Int
    public init(document: SendablePDFDocument, bytes: Data) {
        self.document = document
        self.bytes = bytes
        self.pageCount = document.document.pageCount
    }
}

/// Makes the private copy a search reads.
public enum SearchCopyMaker {
    /// A copy of `source` that no other reader holds, read from the bytes
    /// the open document was read from, so it holds the same pages and the
    /// same text. It is never PDFKit's write of the open document: on
    /// iOS 26.4.1 that write lost or changed the text of some pages.
    /// The open document is not read here. `unlock` is called on a copy that
    /// opens locked (a password document's bytes keep their encryption). nil
    /// when the bytes do not open, the copy stays locked (a locked copy would
    /// read as a document with no text), or its page count is not the open
    /// document's.
    public static func copy(of source: SearchCopySource, unlock: (PDFDocument) -> Void = { _ in }) -> PDFDocument? {
        guard let copy = PDFDocument(data: source.bytes) else { return nil }
        if copy.isLocked { unlock(copy) }
        guard !copy.isLocked, copy.pageCount == source.pageCount else { return nil }
        return copy
    }
}
