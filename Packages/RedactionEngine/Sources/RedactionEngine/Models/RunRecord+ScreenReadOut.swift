#if DEBUG
extension RunRecord.Produced {
    /// One box's paint as the rasterizer reports it, for a screen test's
    /// read-out: its rectangle of whole pixels in the page's image, rows
    /// counted from the image's bottom edge, and whether its default band
    /// was withdrawn for its line margin.
    public struct ScreenPaint: Equatable, Sendable {
        public let box: Int
        public let firstColumn: Int
        public let firstRowFromBottom: Int
        public let columns: Int
        public let rows: Int
        public let bandWithdrawn: Bool
    }

    /// DEBUG only: the paint the rasterizer reports for each box of
    /// `pageIndex`, in box order. Read from the record only; nothing is
    /// recomputed, so a screen test that reads it trusts the engine's own
    /// per-box report.
    public func screenPaint(onPage pageIndex: Int) -> [ScreenPaint] {
        paintedRectangles
            .filter { $0.key.pageIndex == pageIndex }
            .sorted { $0.key.box < $1.key.box }
            .map { position, pixels in
                ScreenPaint(box: position.box, firstColumn: pixels.firstColumn,
                            firstRowFromBottom: pixels.firstRowFromBottom, columns: pixels.columns,
                            rows: pixels.rows, bandWithdrawn: defaultBandsWithdrawn.contains(position))
            }
    }
}
#endif
