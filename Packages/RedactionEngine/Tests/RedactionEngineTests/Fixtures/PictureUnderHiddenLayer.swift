import CoreGraphics
import Foundation
import PDFKit
@testable import RedactionEngine

// A document as a Search source whose text does not sit on its own print: each
// page of a source rendered (its turn baked in) to one page-sized 8-bit gray
// picture, the given regions painted black on it, under the source's words in
// render mode 3. The hidden words are set in Courier, each stretched to its
// printed word's width (a fixed pitch over proportional print), and moved a
// little low and to one side, as a layer another app laid over a scan sits.
// A word a region touches is left out of the layer. Made by the test tree
// alone: no export path runs.

extension TestFixtures {
    enum PictureUnderHiddenLayerError: Error {
        case unreadableSource
        case unreadablePage(Int)
        case unrenderablePage(Int)
    }

    /// How far each hidden word sits from its print, in points: along its
    /// line, and down across it.
    static let hiddenLayerDrift = (along: CGFloat(1.5), down: CGFloat(1.5))

    /// `data` as pictures under a hidden text layer, `regions` (normalized,
    /// bottom-left origin, in the page's displayed frame, by page index)
    /// painted black, the pictures at `dpi`.
    static func pictureUnderHiddenLayer(
        _ data: Data, regions: [Int: [RedactionRegion]] = [:], dpi: CGFloat = 300
    ) throws -> Data {
        guard let source = PDFDocument(data: data) else { throw PictureUnderHiddenLayerError.unreadableSource }
        var pages: [(size: CGSize, content: String, picture: PiecewiseScan.Gray)] = []
        for index in 0..<source.pageCount {
            guard let page = source.page(at: index), let cgPage = page.pageRef else {
                throw PictureUnderHiddenLayerError.unreadablePage(index)
            }
            let crop = cgPage.getBoxRect(.cropBox)
            let turned = (page.rotation / 90) % 2 != 0
            let size = turned ? CGSize(width: crop.height, height: crop.width) : crop.size
            // Page space to the displayed frame, in points, the page's turn applied.
            let toDisplayed = cgPage.getDrawingTransform(
                .cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true)
            let boxes = (regions[index] ?? []).map {
                CGRect(x: $0.normalizedRect.minX * size.width, y: $0.normalizedRect.minY * size.height,
                       width: $0.normalizedRect.width * size.width, height: $0.normalizedRect.height * size.height)
            }

            // The picture: the page drawn in its displayed frame, then the boxes.
            let scale = dpi / 72
            var picture = PiecewiseScan.Gray(width: Int(size.width * scale), height: Int(size.height * scale))
            let w = picture.width, h = picture.height
            let drawn = picture.pixels.withUnsafeMutableBytes { buffer -> Bool in
                guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
                else { return false }
                ctx.setFillColor(gray: 1, alpha: 1)
                ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                ctx.scaleBy(x: scale, y: scale)
                ctx.saveGState()
                ctx.concatenate(toDisplayed)
                ctx.drawPDFPage(cgPage)
                ctx.restoreGState()
                ctx.setFillColor(gray: 0, alpha: 1)
                for box in boxes { ctx.fill(box) }
                return true
            }
            guard drawn else { throw PictureUnderHiddenLayerError.unrenderablePage(index) }

            // The hidden layer: each whitespace-delimited word of the page's
            // text, read along its line (the transform's x axis) and set
            // across it (its y axis), both unit vectors in the displayed frame.
            let fromDisplayed = toDisplayed.inverted()
            let covered = boxes.map { $0.applying(fromDisplayed) }
            let along = CGPoint(x: toDisplayed.a, y: toDisplayed.b)
            let across = CGPoint(x: toDisplayed.c, y: toDisplayed.d)
            let n = PiecewiseScan.n
            var layer = ""
            let text = (page.string ?? "") as NSString
            let space = CharacterSet.whitespacesAndNewlines
            var at = 0
            while at < text.length {
                let start = text.rangeOfCharacter(from: space.inverted, options: [], range: NSRange(location: at, length: text.length - at))
                guard start.location != NSNotFound else { break }
                let end = text.rangeOfCharacter(
                    from: space, options: [], range: NSRange(location: start.location, length: text.length - start.location))
                let stop = end.location == NSNotFound ? text.length : end.location
                let range = NSRange(location: start.location, length: stop - start.location)
                at = stop
                guard let selection = page.selection(for: range),
                      let bytes = text.substring(with: range).data(using: .windowsCP1252), !bytes.isEmpty else { continue }
                let word = selection.bounds(for: page)
                guard word.width > 0, word.height > 0, !covered.contains(where: { $0.intersects(word) }) else { continue }
                let fontSize = max(4, word.height / 1.15)
                let stretch = 100 * word.width / (0.6 * fontSize * CGFloat(bytes.count))
                let base = CGPoint(x: word.minX, y: word.minY + 0.2 * word.height).applying(toDisplayed)
                let origin = CGPoint(x: base.x + along.x * hiddenLayerDrift.along - across.x * hiddenLayerDrift.down,
                                     y: base.y + along.y * hiddenLayerDrift.along - across.y * hiddenLayerDrift.down)
                let hex = bytes.map { String(format: "%02X", $0) }.joined()
                layer += "BT /F1 \(n(fontSize)) Tf 3 Tr \(n(stretch)) Tz \(n(along.x)) \(n(along.y)) \(n(across.x)) \(n(across.y)) "
                    + "\(n(origin.x)) \(n(origin.y)) Tm <\(hex)> Tj ET\n"
            }
            let content = "q \(n(size.width)) 0 0 \(n(size.height)) 0 0 cm /Im0 Do Q\n" + layer
            pages.append((size, content, picture))
        }
        return hiddenLayerDocument(pages)
    }

    /// `pictureUnderHiddenLayer` written to a new file in the temporary
    /// directory; the caller removes it.
    static func pictureUnderHiddenLayerFile(
        _ data: Data, regions: [Int: [RedactionRegion]] = [:], dpi: CGFloat = 300
    ) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("picture_under_hidden_layer_\(UUID().uuidString).pdf")
        try pictureUnderHiddenLayer(data, regions: regions, dpi: dpi).write(to: url)
        return url
    }

    /// Catalog, page tree, the Courier font, then per page: the page, its
    /// content, its picture.
    private static func hiddenLayerDocument(_ pages: [(size: CGSize, content: String, picture: PiecewiseScan.Gray)]) -> Data {
        let n = PiecewiseScan.n
        var bodies: [Data] = [
            Data("<< /Type /Catalog /Pages 2 0 R >>".utf8),
            Data("<< /Type /Pages /Kids [\((0..<pages.count).map { "\(4 + 3 * $0) 0 R" }.joined(separator: " "))] /Count \(pages.count) >>".utf8),
            Data("<< /Type /Font /Subtype /Type1 /BaseFont /Courier /Encoding /WinAnsiEncoding >>".utf8),
        ]
        for (index, page) in pages.enumerated() {
            let pageNumber = 4 + 3 * index
            bodies.append(Data(("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(n(page.size.width)) \(n(page.size.height))] "
                + "/Contents \(pageNumber + 1) 0 R /Resources << /Font << /F1 3 0 R >> /XObject << /Im0 \(pageNumber + 2) 0 R >> >> >>").utf8))
            let content = Data(page.content.utf8)
            bodies.append(Data("<< /Length \(content.count) >>\nstream\n".utf8) + content + Data("\nendstream".utf8))
            let pixels = PiecewiseScan.flate(page.picture.pixels)
            bodies.append(Data(("<< /Type /XObject /Subtype /Image /Width \(page.picture.width) /Height \(page.picture.height) "
                + "/ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /FlateDecode /Length \(pixels.count) >>\nstream\n").utf8)
                + pixels + Data("\nendstream".utf8))
        }
        var out = Data("%PDF-1.7\n".utf8)
        var offsets: [Int] = []
        for (i, body) in bodies.enumerated() {
            offsets.append(out.count)
            out.append(Data("\(i + 1) 0 obj\n".utf8)); out.append(body); out.append(Data("\nendobj\n".utf8))
        }
        let xref = out.count
        out.append(Data("xref\n0 \(bodies.count + 1)\n0000000000 65535 f \n".utf8))
        for o in offsets { out.append(Data(String(format: "%010d 00000 n \n", o).utf8)) }
        out.append(Data("trailer\n<< /Size \(bodies.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n".utf8))
        return out
    }
}
