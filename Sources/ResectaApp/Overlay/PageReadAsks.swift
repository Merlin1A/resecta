import Foundation

/// The page reads the editor asks for its kept plans (`PDFViewCoordinator`
/// `askPageRead`), by the open document's token and the page. The coordinator
/// holds them, and each mount of the editor makes its own coordinator, so
/// the rule is once per page per editor mount: one ask at a time for a page,
/// and a page whose read comes back without one is not asked for again while
/// that editor holds the document. Until its read is held, its canvas keeps
/// the plan made as placed (`DrawnPlan.beforeRead`). An ask of another
/// document never holds a page back, and the pages noted for a document are
/// dropped once another document's token is seen.
struct PageReadAsks {
    /// A page of an open document: the document's token and the page index.
    struct Page: Hashable {
        let document: UUID
        let index: Int
    }

    private var asked: Set<Page> = []
    /// The pages whose read came back without one, all of the last document
    /// seen.
    private(set) var cameBackWithout: Set<Page> = []

    /// Whether `page`'s read is asked for now, noting the ask: not while an
    /// ask for it is out, nor once its read came back without one.
    mutating func begin(_ page: Page) -> Bool {
        forgetOtherThan(page.document)
        guard !cameBackWithout.contains(page) else { return false }
        return asked.insert(page).inserted
    }

    /// Ends the ask for `page`, with `now` the token of the document open
    /// when it ends and `held` whether a read is held for the page then.
    /// Returns whether the page redraws: when its document is still open and
    /// the read is held. A read that came back without one, of the document
    /// still open, is noted so it is not asked for again.
    mutating func end(_ page: Page, now: UUID, held: Bool) -> Bool {
        asked.remove(page)
        forgetOtherThan(now)
        guard page.document == now else { return false }
        if !held { cameBackWithout.insert(page) }
        return held
    }

    /// Drops the pages noted for any document but `document`.
    private mutating func forgetOtherThan(_ document: UUID) {
        cameBackWithout = cameBackWithout.filter { $0.document == document }
    }
}
