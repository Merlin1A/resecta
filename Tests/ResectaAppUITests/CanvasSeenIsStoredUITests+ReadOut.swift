import XCTest

// The screen test's read-out: the line each view's DEBUG read-out carries
// (FitFlooredPDFView+ReadOut.swift, under --canvasReadOut), parsed, with the
// page's points carried to the window and back, and the paint the run reports
// for each box on the file it wrote.
nonisolated extension CanvasSeenIsStoredUITests {

    enum View: String { case editor, preview }

    struct ReadOut {
        let page: Int
        let scale: CGFloat
        let fit: CGFloat
        /// The page's top-left corner as displayed, in window points.
        let origin: CGPoint
        /// The page's displayed size in points.
        let size: CGSize
        let contrast: Bool
        let transparency: Bool
        let picture: String
        /// What the run reported painting for each box of this page (`painted=`, on the
        /// file the run wrote): nil when the read-out carries no such field.
        let painted: [Paint]?

        /// One box's paint as the run reports it: whole pixels of the page's picture,
        /// rows counted from its bottom edge, and what became of its default band.
        struct Paint {
            /// `kept`: painted with its default band; `withdrawn`: with its line margin in the
            /// band's place; `noBand`: the run's plan gave the box no band (a box drawn by hand).
            enum Band: String { case kept, withdrawn, noBand }
            let box: Int
            let pixels: CGRect
            let band: Band
        }

        init?(_ text: String) {
            var fields: [String: String] = [:]
            for part in text.components(separatedBy: "; ") {
                guard let equals = part.firstIndex(of: "=") else { continue }
                fields[String(part[..<equals])] = String(part[part.index(after: equals)...])
            }
            func pair(_ key: String) -> (CGFloat, CGFloat)? {
                guard let parts = fields[key]?.split(separator: ","), parts.count == 2,
                      let a = Double(parts[0]), let b = Double(parts[1]) else { return nil }
                return (CGFloat(a), CGFloat(b))
            }
            guard let page = fields["page"].flatMap({ Int($0) }), let scale = fields["scale"].flatMap({ Double($0) }),
                  let fit = fields["fit"].flatMap({ Double($0) }), let origin = pair("origin"), let size = pair("size"),
                  let picture = fields["picture"] else { return nil }
            self.page = page
            self.scale = CGFloat(scale)
            self.fit = CGFloat(fit)
            self.origin = CGPoint(x: origin.0, y: origin.1)
            self.size = CGSize(width: size.0, height: size.1)
            contrast = fields["contrast"] == "1"
            transparency = fields["transparency"] == "1"
            self.picture = picture
            if let field = fields["painted"] {
                var boxes: [Paint] = []
                for entry in field.split(separator: "|") where entry != "none" {
                    let parts = entry.split(separator: ":")
                    guard parts.count == 2, let box = Int(parts[0]) else { return nil }
                    let values = parts[1].split(separator: ",")
                    guard values.count == 5, let c = Int(values[0]), let r = Int(values[1]),
                          let w = Int(values[2]), let h = Int(values[3]),
                          let band = Paint.Band(rawValue: String(values[4])) else { return nil }
                    boxes.append(Paint(box: box, pixels: CGRect(x: c, y: r, width: w, height: h), band: band))
                }
                painted = boxes
            } else {
                painted = nil
            }
        }

        /// The page's picture's size in pixels, from `picture=<width>x<height>`; nil for "none".
        var pictureSize: CGSize? {
            let parts = picture.split(separator: "x")
            guard parts.count == 2, let w = Double(parts[0]), let h = Double(parts[1]), w > 0, h > 0 else { return nil }
            return CGSize(width: w, height: h)
        }

        /// A rectangle of the picture's pixels (rows from its bottom) in points of the page
        /// as displayed, the picture filling the page; nil when the page holds no one picture.
        func pagePoints(_ pixels: CGRect) -> CGRect? {
            guard let picture = pictureSize else { return nil }
            let x = size.width / picture.width, y = size.height / picture.height
            return CGRect(x: pixels.minX * x, y: pixels.minY * y, width: pixels.width * x, height: pixels.height * y)
        }

        /// Each box's reported paint in points of the page as displayed; nil without the
        /// `painted=` field or when the page holds no one picture.
        var paintedPoints: [(paint: Paint, points: CGRect)]? {
            guard let painted, pictureSize != nil else { return nil }
            return painted.compactMap { box in pagePoints(box.pixels).map { (paint: box, points: $0) } }
        }

        /// A point of the page as displayed (from its bottom-left) in window points.
        func window(_ p: CGPoint) -> CGPoint {
            CGPoint(x: origin.x + p.x * scale, y: origin.y + (size.height - p.y) * scale)
        }

        func window(_ r: CGRect) -> CGRect {
            CGRect(x: origin.x + r.minX * scale, y: origin.y + (size.height - r.maxY) * scale,
                   width: r.width * scale, height: r.height * scale)
        }

        /// A window point in points of the page as displayed.
        func page(_ w: CGPoint) -> CGPoint {
            WitnessMeasure.toPage(w, origin: origin, scale: scale, height: size.height)
        }
    }

    func readOutElement(_ view: View) -> XCUIElement {
        let hasReadOut = NSPredicate(format: "value BEGINSWITH %@", "page=")
        switch view {
        case .editor:
            return app.descendants(matching: .any).matching(hasReadOut).firstMatch
        case .preview:
            let preview = app.descendants(matching: .any)["redactedPreview"]
            let inside = preview.descendants(matching: .any).matching(hasReadOut).firstMatch
            return inside.exists ? inside : preview
        }
    }

    func readOutNow(_ view: View) throws -> ReadOut {
        let element = readOutElement(view)
        guard element.waitForExistence(timeout: 10), let text = element.value as? String,
              let readOut = ReadOut(text) else {
            throw failure("the \(view)'s element carries no read-out (\(String(describing: element.value)))")
        }
        if readOut.contrast || readOut.transparency {
            throw failure("\(WitnessMeasure.Failure.displaySettingOn): contrast \(readOut.contrast), transparency \(readOut.transparency)")
        }
        return readOut
    }
}
