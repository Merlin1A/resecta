import CoreGraphics
import PDFKit

extension OutputRecheck {

    /// How far past a box its own paint can reach, in points: the block edge
    /// the fill is carried to and the picture's compression around it. Print
    /// nearer than this to a box is not told from the box.
    static let paintReach: CGFloat = 8

    /// A pixel darker than this, of 255, is print. Paper is lighter; print
    /// down to about a fifth of black is darker.
    static let printLevel: UInt8 = 200

    /// Whether `page` shows anything dark outside `boxes` (normalized, as the
    /// run's regions are). One pixel is enough, so a scan of a blank sheet can
    /// answer yes: that fails toward saying the page was not read. So does a
    /// page that cannot be drawn.
    static func showsPrint(on page: PDFPage?, outside boxes: [CGRect]) -> Bool {
        guard let page else { return true }
        let bounds = page.bounds(for: .cropBox)
        let turned = page.rotation == 90 || page.rotation == 270
        let points = turned ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        let scale: CGFloat = 300.0 / 72.0
        let width = Int((points.width * scale).rounded()), height = Int((points.height * scale).rounded())
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return true }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.saveGState()
        context.scaleBy(x: CGFloat(width) / points.width, y: CGFloat(height) / points.height)
        page.draw(with: .cropBox, to: context)
        context.restoreGState()
        // The boxes are taken out by painting them the paper's white.
        let reach = paintReach * scale
        for box in boxes {
            context.fill(CGRect(x: box.minX * CGFloat(width), y: box.minY * CGFloat(height),
                                width: box.width * CGFloat(width), height: box.height * CGFloat(height))
                .insetBy(dx: -reach, dy: -reach))
        }
        guard let data = context.data else { return true }
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height)
        return (0..<(width * height)).contains { pixels[$0] < printLevel }
    }
}
