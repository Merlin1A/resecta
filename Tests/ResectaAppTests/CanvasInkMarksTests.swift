import Testing
import UIKit
@testable import ResectaApp
@testable import RedactionEngine

// The marks drawn while a finger moves, the tag of a box at rest and the
// page marked whole: the box being drawn, the lasso, the rejected band, the
// alignment guides, the tag's rule and place, and the whole page's layers. Sizes are on-screen points; a rectangle here
// is drawn at `fingerScale` overlay points per on-screen point.

@Suite("Canvas ink: the marks of drawing and choosing, and the tag")
@MainActor
struct CanvasInkMarksTests {
    typealias C = ResectaTokens.Canvas

    /// 1 (the page at 100 %), fit (0.64) and 2× zoom.
    nonisolated static let scales: [CGFloat] = [1, 1 / 0.64, 0.5]
    static let plain = CanvasDisplaySettings()
    static let contrast = CanvasDisplaySettings(increaseContrast: true)
    static let white90 = C.Tone(red: 1, green: 1, blue: 1, alpha: 0.9)

    private static func close(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1e-9 }
    private static func close(_ a: [CGFloat], _ b: [CGFloat]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { close($0, $1) }
    }

    @Test("The box being drawn is teal dashes over a white under-stroke, with no label")
    func bandIsTealDashesOverAWhiteUnderStroke() {
        let rect = CGRect(x: 40, y: 60, width: 120, height: 24)
        for f in Self.scales {
            let steps = RedactionOverlayView.bandSteps(rect, settings: Self.plain, fingerScale: f)
            #expect(steps.map(\.layer) == [.bandUnder, .bandFill, .band], "under-stroke, fill, stroke; no text step")
            #expect(steps.allSatisfy { $0.rects == [rect] && $0.words.isEmpty && !$0.roundCaps })
            #expect(steps[0].tone == Self.white90)
            #expect(Self.close(steps[0].width, 3.35 * f), "1.75 + 1.6 on screen")
            #expect(Self.close(steps[0].dash, [6 * f, 3.5 * f]))
            #expect(steps[1].tone == C.Tone(red: C.pageTeal.red, green: C.pageTeal.green, blue: C.pageTeal.blue, alpha: 0.1))
            #expect(steps[1].width == 0)
            #expect(steps[2].tone == C.pageTeal)
            #expect(Self.close(steps[2].width, 1.75 * f))
            #expect(steps[2].dash == steps[0].dash, "the same dash and phase")
        }
        let ink = RedactionOverlayView.bandSteps(rect, settings: Self.contrast)
        #expect(ink[2].tone == C.ink, "Increase Contrast: the dashes are ink")
        #expect(ink[0].tone == Self.white90)
    }

    @Test("The lasso is teal dots over a white under-stroke")
    func lassoIsTealDotsOverAWhiteUnderStroke() {
        let rect = CGRect(x: 10, y: 10, width: 200, height: 90)
        for f in Self.scales {
            let steps = RedactionOverlayView.lassoSteps(rect, settings: Self.plain, fingerScale: f)
            #expect(steps.map(\.layer) == [.lassoUnder, .lassoFill, .lasso])
            #expect(steps[0].roundCaps && steps[2].roundCaps, "round caps make the dots")
            #expect(steps[0].tone == Self.white90)
            #expect(Self.close(steps[0].width, 3.1 * f))
            #expect(steps[1].tone == C.Tone(red: C.pageTeal.red, green: C.pageTeal.green, blue: C.pageTeal.blue, alpha: 0.05))
            #expect(steps[2].tone == C.pageTeal)
            #expect(Self.close(steps[2].width, 1.5 * f))
            for step in [steps[0], steps[2]] {
                #expect(step.dash.count == 2 && step.dash[0] < 0.02 * f)
                #expect(Self.close(step.dash.reduce(0, +) / f, 3.61), "a dot every 3.6 on-screen points")
            }
        }
        #expect(RedactionOverlayView.lassoSteps(rect, settings: Self.contrast)[2].tone == C.ink)
    }

    @Test("A rejected band fades in page teal")
    func rejectedBandFadesInPageTeal() {
        for f in Self.scales {
            let style = RedactionOverlayView.rejectedBandStyle(fingerScale: f)
            #expect(style.border == C.pageTeal.uiColor)
            #expect(style.fill == C.Tone(red: C.pageTeal.red, green: C.pageTeal.green, blue: C.pageTeal.blue, alpha: 0.1).uiColor)
            #expect(Self.close(style.width, 1.75 * f))
        }
        #expect(C.rejectedBand.dash.isEmpty, "no dash")
    }

    // MARK: - The tag

    private static let page = CGRect(x: 0, y: 0, width: 612, height: 792)

    private static func box(_ tight: CGRect, selected: Bool = false, tag: String? = "Email") -> InkBox {
        InkBox(id: UUID(), tight: tight, fill: [tight], isSelected: selected, tag: tag)
    }

    private static func tags(_ boxes: [InkBox], selectionCount: Int? = nil, handlesActive: Bool = true,
                             moving: Set<UUID> = [], fingerScale f: CGFloat = 1) -> [InkStep] {
        RedactionOverlayView.inkSteps(
            boxes: boxes, selectionCount: selectionCount ?? boxes.filter(\.isSelected).count,
            handlesActive: handlesActive, moving: moving, settings: plain, fingerScale: f, page: page)
            .filter { $0.layer == .tag || $0.layer == .tagKeyline }
    }

    @Test("The tag shows only on a box at rest, tall and wide enough on screen")
    func tagShowsOnlyOnABoxAtRestTallAndWideEnough() throws {
        let width = RedactionOverlayView.tagWidth("Email")
        #expect(width > 10)
        for f in Self.scales {
            func tight(height: CGFloat, width w: CGFloat = 120) -> CGRect {
                CGRect(x: 100, y: 300, width: w * f, height: height * f)
            }
            #expect(Self.tags([Self.box(tight(height: 14.9))], fingerScale: f).isEmpty, "14.9 on screen: no tag")
            let shown = Self.tags([Self.box(tight(height: 15))], fingerScale: f)
            #expect(shown.map(\.layer) == [.tagKeyline, .tag], "15.0 on screen: a tag")
            let fill = try #require(shown.last)
            let r = try #require(fill.rects.first)
            #expect(fill.tone == C.ink, "the tag is always ink")
            #expect(fill.words == ["Email"])
            #expect(Self.close(r.minX, 100 - 0.7 * f), "flush with the resting line's outer edge")
            #expect(Self.close(r.maxY, 300 - 1.5 * f), "its foot 1.5 above the box")
            #expect(Self.close(r.height, 15 * f))
            #expect(Self.close(r.width, width * f), "words plus 5 each side")
            #expect(Self.close(fill.corner, 3.5 * f))
            let key = shown[0]
            #expect(key.rects == [r.insetBy(dx: -0.4 * f, dy: -0.4 * f)])
            #expect(Self.close(key.corner, 3.9 * f))
            #expect(Self.close(key.width, 0.8 * f))
            #expect(key.tone == Self.white90)
            #expect(Self.tags([Self.box(tight(height: 20, width: width - 0.5))], fingerScale: f).isEmpty,
                    "narrower on screen than its tag: none")
        }
        let tall = CGRect(x: 100, y: 300, width: 120, height: 20)
        #expect(Self.tags([Self.box(tall, tag: nil)]).isEmpty, "a box drawn by hand never")
        #expect(Self.tags([Self.box(tall, selected: true)]).isEmpty, "selected with handles: none")
        let two = [Self.box(tall, selected: true), Self.box(tall.offsetBy(dx: 0, dy: 60), selected: true)]
        #expect(Self.tags(two).isEmpty, "several selected: none")
        #expect(Self.tags([Self.box(tall, selected: true)], handlesActive: false).isEmpty, "Add to Selection: none")
        let moved = Self.box(tall)
        #expect(Self.tags([moved], moving: [moved.id]).isEmpty, "being moved: none")
        let atRest = Self.tags([Self.box(tall), Self.box(tall.offsetBy(dx: 0, dy: 60), selected: true)])
        #expect(atRest.last?.rects.count == 1, "beside a selected box, the box at rest keeps its tag")
    }

    @Test("A tag that would leave the page's top sits below its box, or nowhere")
    func tagAtThePageTopSitsBelow() throws {
        let nearTop = CGRect(x: 100, y: 10, width: 120, height: 20)
        let below = try #require(Self.tags([Self.box(nearTop)]).last?.rects.first)
        #expect(Self.close(below.minY, nearTop.maxY + 1.5), "its top 1.5 under the box's bottom edge")
        #expect(Self.close(below.minX, nearTop.minX - 0.7), "the same leading edge")
        let pageTall = CGRect(x: 100, y: 0, width: 120, height: 792)
        #expect(Self.tags([Self.box(pageTall)]).isEmpty, "fits neither above nor below: none")
        for step in Self.tags([Self.box(nearTop), Self.box(CGRect(x: 300, y: 400, width: 120, height: 20))]) {
            #expect(step.rects.allSatisfy { Self.page.insetBy(dx: -1, dy: -1).contains($0) }, "never past the page's edge")
        }
    }

    @Test("Tags come after every box's layers and before handles and dots")
    func tagsComeBetweenTheBoxesAndTheMarks() {
        let a = Self.box(CGRect(x: 100, y: 300, width: 120, height: 20))
        let b = Self.box(CGRect(x: 100, y: 400, width: 120, height: 20), selected: true)
        let layers = RedactionOverlayView.inkSteps(boxes: [a, b], selectionCount: 1, handlesActive: true,
                                                   settings: Self.plain, page: Self.page).map(\.layer)
        let tag = layers.firstIndex(of: .tagKeyline)
        #expect(tag != nil && tag == layers.lastIndex(of: .line).map { $0 + 1 }, "the tags follow the last line")
        #expect(layers.last == .handles)
    }

    // MARK: - The whole page

    static let wholeLayers: [InkStep.Layer] = [.wholeHatchKey, .wholeKeyline, .wholeVeil, .wholeHatch, .wholeFrame]

    private static func ink(_ alpha: CGFloat) -> C.Tone {
        C.Tone(red: C.ink.red, green: C.ink.green, blue: C.ink.blue, alpha: alpha)
    }

    private static func wholePage(selected: Bool = false) -> InkBox {
        InkBox(id: UUID(), tight: page, fill: [page], isSelected: selected, tag: nil, isWholePage: true)
    }

    /// A step's hatch as the layer draws it (`BoxLayerHost.hatchSegments`), as
    /// the constants c of x + y = c, each line cut to `rect` with its left
    /// end the lower: rising to the right. A step with no hatch has none.
    private static func hatchConstants(_ step: InkStep, in rect: CGRect) -> [CGFloat] {
        guard let hatch = step.hatch else { return [] }
        #expect(hatch.angle == 45, "lines at 45°")
        #expect(step.lines.isEmpty, "the hatch is the layer's to draw, not lines of the step")
        var cs: [CGFloat] = []
        for (p, q) in BoxLayerHost.hatchSegments(hatch, in: step.rects[0]) {
            let (a, b) = p.x < q.x ? (p, q) : (q, p)
            #expect(close(a.x + a.y, b.x + b.y), "a line at 45°")
            #expect(a.x < b.x && a.y > b.y, "rising to the right")
            for q in [a, b] {
                #expect(q.x >= rect.minX - 1e-9 && q.x <= rect.maxX + 1e-9
                        && q.y >= rect.minY - 1e-9 && q.y <= rect.maxY + 1e-9, "inside the page")
            }
            cs.append(a.x + a.y)
        }
        return cs
    }

    /// The whole page's five steps at rest, with their values.
    private static func expectWholePage(_ steps: [InkStep], fingerScale f: CGFloat, frameTone: C.Tone,
                                        frameWidth: CGFloat, _ what: String) {
        #expect(steps.map(\.layer) == wholeLayers, "\(what): second hatch, keyline, veil, hatch, frame")
        guard steps.count == 5 else { return }
        let root2 = CGFloat(2).squareRoot()
        let key = steps[0], keyline = steps[1], veil = steps[2], hatch = steps[3], frame = steps[4]
        let marks = ["wholeHatchKey", "wholeKeyline", "wholeVeil", "wholeHatch", "wholeFrame"]
        let ids = Set(steps.flatMap(\.keys).map { $0.split(separator: ":", maxSplits: 1).last.map(String.init) ?? "" })
        #expect(steps.map { $0.keys.map { String($0.prefix { $0 != ":" }) } } == marks.map { [$0] } && ids.count == 1,
                "\(what): one key each, the mark's name and the one box's id")
        #expect(key.tone == C.Tone(red: 1, green: 1, blue: 1, alpha: 0.3) && close(key.width, 0.8 * f), "\(what): second hatch")
        #expect(keyline.tone == white90 && close(keyline.width, 0.8 * f), "\(what): inner keyline")
        #expect(keyline.rects == [page.insetBy(dx: 3 * f, dy: 3 * f).insetBy(dx: 1.9 * f, dy: 1.9 * f)], "\(what): 1.9 inside the frame")
        #expect(veil.rects == [page] && veil.tone == ink(0.07), "\(what): the veil, ink 7 %")
        #expect(hatch.tone == ink(0.26) && close(hatch.width, f), "\(what): the hatch, ink 26 %, 1 pt")
        #expect(frame.rects == [page.insetBy(dx: 3 * f, dy: 3 * f)], "\(what): the frame's centre 3 inside the edge")
        #expect(frame.tone == frameTone && close(frame.width, frameWidth), "\(what): the frame's tone and width")
        let inkCs = hatchConstants(hatch, in: page)
        let keyCs = hatchConstants(key, in: page)
        let gap = 15 * f * root2
        #expect(inkCs.count > 2, "\(what): a hatch")
        for (a, b) in zip(inkCs, inkCs.dropFirst()) { #expect(close(b - a, gap), "\(what): 15 apart") }
        if let first = inkCs.first, let last = inkCs.last {
            #expect(first - gap <= page.minX + page.minY + 1e-9 && last + gap >= page.maxX + page.maxY - 1e-9,
                    "\(what): across the page")
            let k = first / gap
            #expect(close(k, k.rounded()), "\(what): anchored at the overlay's origin")
        }
        #expect(!keyCs.isEmpty, "\(what): a second hatch")
        for c in keyCs {
            let beside = inkCs.contains { close(c - $0, 1.4 * f * root2) }
            let byTheCorner = c - 1.4 * f * root2 <= page.minX + page.minY + 1e-9
            #expect(beside || byTheCorner, "\(what): each white line 1.4 beside an ink line")
        }
    }

    @Test("A marked page is drawn last: second hatch, keyline, veil, hatch, frame")
    func aMarkedPageIsDrawnLast() throws {
        for f in Self.scales {
            func box(_ y: CGFloat) -> InkBox {
                Self.box(CGRect(x: 100, y: y, width: 120 * f, height: 20 * f))
            }
            let before = [box(100), box(200), box(300)]
            let whole = Self.wholePage()
            let after = box(400)
            let steps = RedactionOverlayView.inkSteps(boxes: before + [whole, after], selectionCount: 0, handlesActive: true,
                                                      settings: Self.plain, fingerScale: f, page: Self.page)
            let layers = steps.map(\.layer)
            let found = layers.firstIndex { Self.wholeLayers.contains($0) }
            let first = try #require(found)
            let wholeAfter = layers[first...].allSatisfy { Self.wholeLayers.contains($0) }
            let wholeBefore = layers[..<first].contains { Self.wholeLayers.contains($0) }
            #expect(wholeAfter && !wholeBefore, "\(f): the whole page is last")
            // On screen the layers stack by group: the whole page's above
            // every other box's marks and every tag.
            #expect(steps[first...].allSatisfy { $0.group == .wholePage }, "\(f): the whole page's own group")
            let under = steps[..<first].compactMap(\.group)
            #expect(under.count == first && under.allSatisfy { $0 < .wholePage },
                    "\(f): every other box's marks and every tag stack under the whole page")
            #expect(layers[..<first].contains(.tag), "\(f): after the tags")
            let lines = steps.filter { $0.layer == .line }.flatMap(\.rects)
            #expect(Set(lines) == Set((before + [after]).map(\.tight)),
                    "\(f): every other box, the one stored after it too, under the page's veil")
            let boxLayers = steps.filter { $0.layer == .line || $0.layer == .veil }.flatMap(\.rects)
            #expect(!boxLayers.contains(Self.page), "\(f): the whole page draws no box layers")
            Self.expectWholePage(Array(steps[first...]), fingerScale: f, frameTone: Self.ink(0.92),
                                 frameWidth: 2 * f, "at rest \(f)")
            let contrast = RedactionOverlayView.inkSteps(boxes: [whole], selectionCount: 0, handlesActive: true,
                                                         settings: Self.contrast, fingerScale: f, page: Self.page)
            Self.expectWholePage(contrast, fingerScale: f, frameTone: C.ink, frameWidth: 2 * f,
                                 "Increase Contrast \(f)")
        }
    }

    @Test("A selected marked page keeps its veil and hatch; its frame is page teal, with handles")
    func aSelectedMarkedPageHasATealFrameAndHandles() {
        for f in Self.scales {
            for settings in [Self.plain, Self.contrast] {
                let steps = RedactionOverlayView.inkSteps(boxes: [Self.wholePage(selected: true)], selectionCount: 1,
                                                          handlesActive: true, settings: settings, fingerScale: f,
                                                          page: Self.page)
                let whole = steps.filter { Self.wholeLayers.contains($0.layer) }
                Self.expectWholePage(whole, fingerScale: f, frameTone: C.lineSelected.tone,
                                     frameWidth: C.lineSelected.width * f, "selected \(f)")
                let handles = steps.filter { $0.layer == .handles }
                #expect(handles.count == 1, "\(f): handles")
                let centres = RedactionOverlayView.handleCentres(for: Self.page, fingerScale: f).map(\.1)
                let drawnAt = handles.first?.rects.map { CGPoint(x: $0.midX, y: $0.midY) }
                #expect(drawnAt == centres, "\(f): from the function every box's handles come from")
                let layers = steps.map(\.layer)
                let handlesAt = layers.firstIndex(of: .handles) ?? -1
                let frameAt = layers.lastIndex(of: .wholeFrame) ?? Int.max
                #expect(handlesAt > frameAt, "\(f): the handles over the frame")
            }
        }
    }

    @Test("Only the page bar's whole-page box is drawn as the whole page")
    func onlyThePageBarsBoxIsTheWholePage() {
        let h = RedactionState.shareSlack / 2
        let cases: [(CGRect, RedactionRegion.Source, Bool, String)] = [
            (CGRect(x: 0, y: 0, width: 1, height: 1), .manual, true, "the unit rectangle"),
            (CGRect(x: h, y: -h, width: 1, height: 1 + h), .manual, true, "within the stored share's slack"),
            (CGRect(x: 0, y: 0, width: 1, height: 0.999), .manual, false, "0.999 high"),
            (CGRect(x: 0.01, y: 0.01, width: 0.98, height: 0.98), .manual, false, "96 % of the page"),
            (CGRect(x: 0, y: 0, width: 1, height: 1), .detectedFace, false, "not drawn by hand"),
        ]
        for (rect, source, whole, what) in cases {
            let region = RedactionRegion(id: UUID(), normalizedRect: rect, source: source)
            #expect(region.isWholePage == whole, "\(what)")
            let state = RedactionState()
            state.regions[0] = [region]
            #expect(PageNavigationBar.isWholePageMarked(page: 0, in: state) == region.isWholePage,
                    "\(what): the page bar agrees")
            let box = InkBox(id: region.id, tight: Self.page, fill: [Self.page], isSelected: false, tag: nil,
                             isWholePage: region.isWholePage)
            let steps = RedactionOverlayView.inkSteps(boxes: [box], selectionCount: 0, handlesActive: true,
                                                      settings: Self.plain, page: Self.page)
            let layers = steps.map(\.layer)
            let drawnWhole = layers.contains { Self.wholeLayers.contains($0) }
            #expect(drawnWhole == whole, "\(what): drawn as the whole page")
            #expect(layers.contains(.line) == !whole, "\(what): or as an ordinary box")
        }
    }

    @Test("A marked page whose fill is not confirmed is drawn by its line alone, as any box is")
    func aMarkedPageWithNoFillIsDrawnByItsLine() {
        for f in Self.scales {
            for settings in [Self.plain, Self.contrast] {
                for selected in [false, true] {
                    for moving in [false, true] {
                        let what = "\(f) selected \(selected) moving \(moving)"
                        let id = UUID()
                        let whole = InkBox(id: id, tight: Self.page, fill: [], isSelected: selected, tag: nil,
                                           isWholePage: true)
                        let plain = InkBox(id: id, tight: Self.page, fill: [], isSelected: selected, tag: nil)
                        func steps(_ box: InkBox) -> [InkStep] {
                            RedactionOverlayView.inkSteps(boxes: [box], selectionCount: selected ? 1 : 0,
                                                          handlesActive: true, moving: moving ? [id] : [],
                                                          settings: settings, fingerScale: f, page: Self.page)
                        }
                        let drawn = steps(whole)
                        #expect(!drawn.contains { Self.wholeLayers.contains($0.layer) }, "\(what): no veil, hatch or frame")
                        #expect(drawn.contains { $0.layer == .line && $0.rects == [Self.page] }, "\(what): its line")
                        #expect(!drawn.contains { $0.layer == .veil }, "\(what): no fill shown")
                        #expect(drawn == steps(plain), "\(what): the steps of any box with no fill")
                    }
                }
            }
            let confirmed = RedactionOverlayView.inkSteps(boxes: [Self.wholePage()], selectionCount: 0,
                                                          handlesActive: true, settings: Self.plain, fingerScale: f,
                                                          page: Self.page)
            #expect(confirmed.map(\.layer) == Self.wholeLayers, "\(f): with its fill confirmed it is the page")
        }
    }

    // MARK: - Guides

    @Test("A guide is page teal over a white under-stroke")
    func guideIsPageTealOverAWhiteUnderStroke() {
        let lines = [CGPoint(x: 0, y: 120), CGPoint(x: 612, y: 120)]
        for f in Self.scales {
            let steps = RedactionOverlayView.guideSteps(lines: lines, settings: Self.plain, fingerScale: f)
            #expect(steps.map(\.layer) == [.guideUnder, .guide])
            #expect(steps.allSatisfy { $0.lines == lines && $0.rects.isEmpty && $0.dash.isEmpty })
            #expect(steps[0].tone == Self.white90)
            #expect(Self.close(steps[0].width, 2.6 * f))
            #expect(steps[1].tone == C.pageTeal, "opaque page teal")
            #expect(Self.close(steps[1].width, 1 * f))
        }
        #expect(RedactionOverlayView.guideSteps(lines: lines, settings: Self.contrast)[1].tone == C.ink,
                "Increase Contrast: ink")
        #expect(RedactionOverlayView.guideSteps(lines: [], settings: Self.plain).isEmpty)
    }

    // MARK: - No size label

    @Test("The overlay's sources hold no size label")
    func overlaySourcesHoldNoSizeLabel() throws {
        let words = ["dimensionLabel", "DimensionLabel", "dimension label", "dimension-label", "resize label", "size label"]
        for file in ["RedactionOverlayView+Draw.swift", "RedactionOverlayView+CanvasPolish.swift",
                     "RedactionOverlayView.swift", "RedactionOverlayView+Touches.swift"] {
            let source = try loadRepoFile("Sources/ResectaApp/Overlay/" + file)
            for word in words { #expect(!source.contains(word), "\(file) names \"\(word)\"") }
        }
    }

    private func loadRepoFile(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let testFile = URL(fileURLWithPath: "\(file)")
        let repoRoot = testFile.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent(relativePath), encoding: .utf8)
    }
}
