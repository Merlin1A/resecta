import Testing
import Foundation
import PDFKit
@testable import ResectaApp
@testable import RedactionEngine

// The search copy of a document that was unlocked with a password. The copy
// is read from the file's own bytes, which keep their encryption, so it
// opens locked and would read no text: it is unlocked with the session's
// password, and a copy that stays locked is an error (nil → the "could not
// prepare" toast), never zero matches. A document with only an owner
// password opens with no prompt, and so does its copy.

@Suite("Search copy of an unlocked document", .tags(.importFlow))
struct SearchCopyUnlockTests {

    static func bytes(_ name: String) throws -> Data {
        try Data(contentsOf: ImportLockedDocumentTests.directory.appendingPathComponent(name))
    }

    /// The document as an import leaves it: unlocked with the user's
    /// password, beside the bytes it was read from.
    private func unlocked(_ name: String) throws -> SearchCopySource {
        let bytes = try Self.bytes(name)
        let doc = try #require(PDFDocument(data: bytes))
        #expect(doc.unlock(withPassword: "user"))
        return SearchCopySource(document: SendablePDFDocument(doc), bytes: bytes)
    }

    @Test("A 128-bit document's copy stays locked without the password: the copy is an error, not an empty search",
          arguments: ["r3-rc4-128.pdf", "r4-aes-128.pdf"])
    func lockedCopyWithoutPasswordIsNil(name: String) throws {
        let source = try unlocked(name)
        var openedLocked = false
        #expect(SearchCopyMaker.copy(of: source) { _ in openedLocked = true } == nil)
        #expect(openedLocked, "the copy's bytes keep their encryption")
        #expect(SearchCopy.make(of: source, unlockingWith: DocumentPasswordHolder()) == nil)
    }

    @Test("With the session's password the copy opens and reads the text",
          arguments: ["r3-rc4-128.pdf", "r4-aes-128.pdf"])
    func copyOpensWithThePassword(name: String) throws {
        let holder = DocumentPasswordHolder()
        holder.set("user")
        let copy = try #require(SearchCopy.make(of: try unlocked(name), unlockingWith: holder))
        #expect(!copy.document.isLocked)
        #expect(copy.document.page(at: 0)?.string?.contains("ENCRYPTED SEED 7731") == true)
    }

    @Test("A 256-bit document's copy opens with the session's password, and not without it")
    func aes256CopyOpensWithThePassword() throws {
        let source = try unlocked("r6-aes-256.pdf")
        #expect(SearchCopy.make(of: source, unlockingWith: DocumentPasswordHolder()) == nil)
        let holder = DocumentPasswordHolder()
        holder.set("user")
        let copy = try #require(SearchCopy.make(of: source, unlockingWith: holder))
        #expect(!copy.document.isLocked)
        #expect(copy.document.page(at: 0)?.string?.contains("ENCRYPTED SEED 7731") == true)
    }

    @Test("A document with only an owner password: its copy opens with no password and reads the text",
          arguments: ["owner-only-r6.pdf", "owner-only-nocopy-r4.pdf"])
    func ownerOnlyCopyOpens(name: String) throws {
        let bytes = try Self.bytes(name)
        let doc = try #require(PDFDocument(data: bytes))
        #expect(!doc.isLocked, "an owner-only file opens with no prompt")
        let source = SearchCopySource(document: SendablePDFDocument(doc), bytes: bytes)
        let copy = try #require(SearchCopy.make(of: source, unlockingWith: DocumentPasswordHolder()))
        #expect(!copy.document.isLocked)
        #expect(copy.document.page(at: 0)?.string == doc.page(at: 0)?.string)
    }

    @Test("A plain document's copy is untouched by the holder")
    func plainCopy() throws {
        let holder = DocumentPasswordHolder()
        holder.set("unused")
        let bytes = makeTextPDFData(text: "Plain copy")
        let source = SearchCopySource(document: SendablePDFDocument(try #require(PDFDocument(data: bytes))), bytes: bytes)
        let copy = try #require(SearchCopy.make(of: source, unlockingWith: holder))
        #expect(copy.document.page(at: 0)?.string?.contains("Plain copy") == true)
    }

    @Test("A wrong password in the holder leaves the copy locked: nil")
    func wrongPasswordLeavesNil() throws {
        let holder = DocumentPasswordHolder()
        holder.set("wrong")
        #expect(SearchCopy.make(of: try unlocked("r4-aes-128.pdf"), unlockingWith: holder) == nil)
    }
}
