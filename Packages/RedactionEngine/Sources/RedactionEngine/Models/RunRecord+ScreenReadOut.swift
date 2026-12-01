#if DEBUG
extension RunRecord {
    /// One box's paint as the rasterizer reports it, for a screen test's
    /// read-out: its rectangle of whole pixels in the page's image, rows
    /// counted from the image's bottom edge, and what became of its default
    /// band.
    public struct ScreenPaint: Equatable, Sendable {
        /// What became of a box's default band, read from the page's plan and
        /// the producer's report: `kept`, the box painted with it; `withdrawn`,
        /// painted with its line margin in its place; `noBand`, the plan gave
        /// the box no default band to paint (a box drawn by hand, one painted
        /// with its line margin from the start, or a page with no plan).
        public enum Band: String, Sendable {
            case kept, withdrawn, noBand
        }

        public let box: Int
        public let firstColumn: Int
        public let firstRowFromBottom: Int
        public let columns: Int
        public let rows: Int
        public let band: Band
    }

    /// DEBUG only: the paint the rasterizer reports for each box of
    /// `pageIndex`, in box order. Read from the record only; nothing is
    /// recomputed, so a screen test that reads it trusts the engine's own
    /// per-box report. A box is `kept` only when the confirmed plan took its
    /// default band and the producer did not withdraw it.
    public func screenPaint(onPage pageIndex: Int) -> [ScreenPaint] {
        let boxes = confirmed.pages.first { $0.pageIndex == pageIndex }?.plan?.boxes ?? []
        return produced.paintedRectangles
            .filter { $0.key.pageIndex == pageIndex }
            .sorted { $0.key.box < $1.key.box }
            .map { position, pixels in
                let band: ScreenPaint.Band = produced.defaultBandsWithdrawn.contains(position) ? .withdrawn
                    : position.box < boxes.count && boxes[position.box].defaultWidth == .taken ? .kept : .noBand
                return ScreenPaint(box: position.box, firstColumn: pixels.firstColumn,
                                   firstRowFromBottom: pixels.firstRowFromBottom, columns: pixels.columns,
                                   rows: pixels.rows, band: band)
            }
    }
}
#endif
