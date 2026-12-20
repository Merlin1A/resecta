import Foundation
import PDFKit
@testable import ResectaApp

extension DocumentState {
    /// Opens `document` as an import does, with bytes it reads as: its file's
    /// bytes when it was opened from a file, else PDFKit's write of it. nil
    /// closes the open document. Tests that build a document in memory have
    /// no imported bytes to hand in.
    func openForTesting(_ document: PDFDocument?) {
        guard let document else {
            closeSource()
            return
        }
        let bytes = document.documentURL.flatMap { try? Data(contentsOf: $0) }
            ?? document.dataRepresentation()
            ?? Data()
        open(document, bytes: bytes)
    }
}
