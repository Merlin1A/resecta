import CoreGraphics
import Foundation
import PDFKit
import RedactionCore

extension RunRecord {
    /// One page's read: its words, the text they partition and the page's
    /// facts, made once for a page and handed to every maker of its plan, so
    /// that the run's plan and any plan kept before it read the same words.
    public struct PageRead: Equatable, Sendable {
        package let words: PageWords
        package let text: String
        package let facts: PageTextFacts
        /// What the page draws besides its words, read by the default band.
        package let drawing: RedactionCore.PageDrawing

        package init(words: PageWords, text: String, facts: PageTextFacts, drawing: RedactionCore.PageDrawing = .notRead) {
            self.words = words
            self.text = text
            self.facts = facts
            self.drawing = drawing
        }

        /// The page's read: its words filled with the extractor's letter
        /// boxes, the string they partition, and its facts with the page's
        /// own answer to whether its print is a picture. Nil when the page
        /// has no drawing to read or its letters cannot be read; a plan made
        /// with no read is made with no words.
        @concurrent package static func read(_ page: PDFPage, hasHiddenOCG: Bool) async -> PageRead? {
            guard let cgPage = page.pageRef else { return nil }
            let text = page.string ?? ""
            guard let characters = try? await TextLayerExtractor()
                .extractCharacters(from: page, hasHiddenOCG: hasHiddenOCG) else { return nil }
            let invisible = DocumentSearcher.showsInvisibleText(cgPage)
            let facts = PageTextFacts(showsInvisibleText: invisible,
                                      carriesPageScaleImage: DocumentSearcher.printIsAPicture(page, cgPage: cgPage))
            return PageRead(words: PageWordReader.words(text: text, characters: characters), text: text, facts: facts,
                            drawing: drawing(of: page, cgPage: cgPage))
        }

        /// What the page draws besides its words, from its one picture map:
        /// each picture's rectangle in the page's frame as it is rasterised
        /// (zero-origin, turned by the page's rotation), in whole
        /// sixty-fourths rounded outward. Not read when the map did not follow
        /// the page's painting to its end, or a rectangle is not finite.
        package static func drawing(of page: PDFPage, cgPage: CGPDFPage) -> RedactionCore.PageDrawing {
            let map = PagePictureMap.cached(page, cgPage: cgPage)
            guard map.followed else { return .notRead }
            let crop = page.bounds(for: .cropBox)
            let rotation = ((page.rotation % 360) + 360) % 360
            let turned = rotation == 90 || rotation == 270
            let frame = PageFrame(rotation: rotation,
                                  displayedSize: turned ? CGSize(width: crop.height, height: crop.width) : crop.size)
            var objects: [PageRect64] = []
            for picture in map.pictures {
                let r = picture.rect
                let local = CGRect(x: CGFloat(r.minX) - crop.minX, y: CGFloat(r.minY) - crop.minY,
                                   width: CGFloat(r.maxX - r.minX), height: CGFloat(r.maxY - r.minY))
                let shown = frame.displayedRect(local)
                guard let rect = PageRect64(outward: PointRect(minX: Double(shown.minX), minY: Double(shown.minY),
                                                               maxX: Double(shown.maxX), maxY: Double(shown.maxY)))
                else { return .notRead }
                objects.append(rect)
            }
            return RedactionCore.PageDrawing(read: true, drawsLinesOrShading: map.drawsLinesOrShading, objects: objects)
        }

        /// Each listed page's read, from a document no view draws (a private
        /// copy of the open one); a page that cannot be read is left out.
        @concurrent public static func reads(of document: SendablePDFDocument, pages: [Int],
                                             hasHiddenOCG: Bool) async -> [Int: PageRead] {
            var out: [Int: PageRead] = [:]
            for index in pages {
                guard let page = document.document.page(at: index),
                      let read = await read(page, hasHiddenOCG: hasHiddenOCG) else { continue }
                out[index] = read
            }
            return out
        }
    }

    /// Whether the run's plan reads the page's words: false under "as
    /// placed", which places every box as it stands, so a run then reads none.
    public static var planReadsWords: Bool { planSource != .asPlaced }
}
