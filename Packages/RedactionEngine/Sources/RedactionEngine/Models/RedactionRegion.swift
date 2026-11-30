import Foundation
import RedactionCore

/// A single redaction region in normalized PDF page coordinates.
/// Defined in the engine Models/ directory — used by the overlay, the
/// character filter, the verification engine, and the state layer.
///
/// Coordinate conversion: Use normalizedToPDFPageCoordinates()
/// to convert normalizedRect to PDF-point-space before passing to the character
/// filter or verification spatial check.
///
/// Equatable conformance needed for VoiceOver geometry-change detection
/// in the overlay's configure() function.
///
/// Codable + the optional `rationale` field on the
/// detection-bearing cases (`detectedPII`, `searchMatch`). The
/// `Source` enum uses custom `init(from:)` / `encode(to:)` with
/// `decodeIfPresent(_:forKey:)` so a serialized region without the rationale
/// key decodes with `rationale == nil`. Synthesized Codable would throw
/// `DecodingError.keyNotFound` for the missing optional key — pinned by
/// `RedactionRegionRationaleTests.missingRationaleKeyDecodesAsNil`.
///
/// A region is a rectangle. A serialized region from an earlier version that
/// carries a `vertices` key still decodes: the struct's synthesized Codable
/// ignores the key, and the region is its bounding rectangle, which covers
/// at least the area the polygon covered.
public struct RedactionRegion: Sendable, Identifiable, Equatable, Codable {
    public let id: UUID
    public var normalizedRect: CGRect  // 0–1, bottom-left origin
    public let source: Source
    /// The hidden glyphs' own box when the region came from a match on a page
    /// whose text is an invisible layer over a page image
    /// (`SearchResult.textLayerRect`): a Searchable export strips the text
    /// layer under it as well as under `normalizedRect`; the fill paints
    /// `normalizedRect` alone. It stays put when the region is moved or
    /// resized, because the hidden glyphs do not move. nil for every other
    /// region; an encoded region without it decodes as nil.
    public let textLayerRect: CGRect?
    /// Placed from a match in the page's own text layer and not moved or
    /// resized since: its box is that text's box. False for every other
    /// region (drawn, duplicated, read from the page's picture, or edited);
    /// on a page that is not plain such a region sends a Searchable page
    /// image-only (`PageContentFacts.keepsTextLayer`). An encoded region
    /// without it decodes as false. It is never true where
    /// `placedFromPageText` is false: setting it true there leaves it false.
    public var textAnchored: Bool {
        didSet { if textAnchored && !placedFromPageText { textAnchored = false } }
    }
    /// Placed from a match in the page's own text layer: set once where the
    /// region is made and never changed. A move or a resize leaves it as it
    /// is (only `textAnchored` turns false); a duplicate is drawn by hand.
    /// False for a region drawn, duplicated or read from the page's picture.
    /// An encoded region without it takes it from `textAnchored`.
    public let placedFromPageText: Bool
    /// Moved or resized by a person since it was made: a move or a resize
    /// sets it, and the edit's Undo puts back the region as it was before,
    /// this mark with it. False where a region is made, a duplicate
    /// included. A region placed from the page's picture with it set is
    /// planned as a box drawn by hand (`RegionKind(of:)`). An encoded region
    /// without it decodes as false.
    public var editedByHand = false
    /// For one run only: the hidden glyphs' boxes of the words whose printed
    /// ink this region covers on a page whose text is a hidden layer over a
    /// picture of the page (`InkStripPlan`), wherever they sit. A Searchable
    /// export strips under them too. Never encoded; empty outside a run.
    public var inkStripRects: [CGRect] = []
    /// The characters its match selected, as a range of its page's string
    /// (UTF-16): set where a region is placed from a text-layer match, nil
    /// for every other region. Encoded; a region encoded without it reads as
    /// nil. Read only while the region is anchored to its text.
    package var pageCharacters: Range<Int>? = nil
    /// Where PDFKit put the box on the page at the end of the gesture that
    /// last drew, moved or resized it, read through UIKit's and PDFKit's own
    /// conversions, not the canvas's maps: page space, unrotated, the crop
    /// box's origin included. Any other change to the box clears it, so it
    /// never describes an older place. Nil for a box no gesture placed (a
    /// found box, a duplicate, an arrow step). The run's box-place check
    /// compares it with the stored share. Never encoded.
    public var drawnPageRect: CGRect?

    public init(
        id: UUID,
        normalizedRect: CGRect,
        source: Source,
        textLayerRect: CGRect? = nil,
        textAnchored: Bool = false
    ) {
        self.id = id
        self.normalizedRect = normalizedRect
        self.source = source
        self.textLayerRect = textLayerRect
        // Both marks from one expression: a region is made anchored exactly
        // when it is placed from the page's text, so "anchored and not
        // placed from text" cannot be made.
        self.placedFromPageText = textAnchored
        self.textAnchored = textAnchored
    }

    private enum CodingKeys: String, CodingKey {
        case id, normalizedRect, source, textLayerRect, textAnchored, placedFromPageText, editedByHand, pageCharacters
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        normalizedRect = try container.decode(CGRect.self, forKey: .normalizedRect)
        source = try container.decode(Source.self, forKey: .source)
        textLayerRect = try container.decodeIfPresent(CGRect.self, forKey: .textLayerRect)
        let anchored = try container.decodeIfPresent(Bool.self, forKey: .textAnchored) ?? false
        let placed = try container.decodeIfPresent(Bool.self, forKey: .placedFromPageText) ?? anchored
        placedFromPageText = placed
        textAnchored = anchored && placed
        editedByHand = try container.decodeIfPresent(Bool.self, forKey: .editedByHand) ?? false
        pageCharacters = try container.decodeIfPresent(Range<Int>.self, forKey: .pageCharacters)
    }

    /// The rects a Searchable export strips the text layer under: the box,
    /// then the hidden glyphs' box when there is one, then the run's ink
    /// strips (separate rects, not a union, so the space between them keeps
    /// its text).
    public var textRemovalRects: [CGRect] { [normalizedRect] + (textLayerRect.map { [$0] } ?? []) + inkStripRects }

    public enum Source: Sendable, Equatable, Codable {
        case manual
        case detectedPII(kind: PIIKind, rationale: MatchRationale? = nil)
        case detectedFace
        case searchMatch(term: String, rationale: MatchRationale? = nil)

        // CODABLE: explicit decodeIfPresent for additive optional.
        // Synthesized Codable on an enum with optional associated values does
        // NOT default-decode a missing key to `nil`; it throws
        // `DecodingError.keyNotFound(.rationale, ...)`. The custom shape below
        // is load-bearing — a future session must NOT "simplify" it back to
        // synthesized Codable. Pinned by
        // `RedactionRegionRationaleTests.missingRationaleKeyDecodesAsNil`.

        private enum CodingKeys: String, CodingKey {
            case type, kind, term, rationale
        }

        private enum CaseTag: String, Codable {
            case manual, detectedPII, detectedFace, searchMatch
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let tag = try container.decode(CaseTag.self, forKey: .type)
            switch tag {
            case .manual:
                self = .manual
            case .detectedPII:
                let kind = try container.decode(PIIKind.self, forKey: .kind)
                let rationale = try container.decodeIfPresent(MatchRationale.self, forKey: .rationale)
                self = .detectedPII(kind: kind, rationale: rationale)
            case .detectedFace:
                self = .detectedFace
            case .searchMatch:
                let term = try container.decode(String.self, forKey: .term)
                let rationale = try container.decodeIfPresent(MatchRationale.self, forKey: .rationale)
                self = .searchMatch(term: term, rationale: rationale)
            }
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .manual:
                try container.encode(CaseTag.manual, forKey: .type)
            case .detectedPII(let kind, let rationale):
                try container.encode(CaseTag.detectedPII, forKey: .type)
                try container.encode(kind, forKey: .kind)
                try container.encodeIfPresent(rationale, forKey: .rationale)
            case .detectedFace:
                try container.encode(CaseTag.detectedFace, forKey: .type)
            case .searchMatch(let term, let rationale):
                try container.encode(CaseTag.searchMatch, forKey: .type)
                try container.encode(term, forKey: .term)
                try container.encodeIfPresent(rationale, forKey: .rationale)
            }
        }
    }

    public enum PIIKind: Sendable, Equatable, Codable {
        case ssn, creditCard, name, address, email, phone, ein, itin, driversLicense
        case passport, medicalRecord, dateOfBirth
        case npi, dea, account
        // ABA routing number (financial priority domain).
        case routingNumber
        case licensePlate
        case other
    }
}

// MARK: - Normalized Coordinate Clamping

extension CGRect {
    /// Clamp a normalized rectangle to the [0,1] range. Prevents floating-point
    /// edge cases where user-drawn regions extend slightly past page bounds.
    /// Used by coordinate conversion functions across the pipeline
    /// (PixelOperations, CharacterFilter, PipelineCoordinator).
    public func clampedToNormalized() -> CGRect {
        let cx = max(0, min(minX, 1))
        let cy = max(0, min(minY, 1))
        let cw = max(0, min(width, 1 - cx))
        let ch = max(0, min(height, 1 - cy))
        return CGRect(x: cx, y: cy, width: cw, height: ch)
    }
}

extension RedactionRegion {
    /// Admission: whether a region drawn at `normalizedRect` reaches a run,
    /// and if not, why. The rectangle is cut to the page on all four sides
    /// and the core's one admission rule decides (`RegionAdmission`). The page
    /// builder, the run's record, the Layer-2 check and the editor all read
    /// this one test. Nil when the region is admitted.
    public static func admission(normalizedRect r: CGRect) -> RegionAdmission.Refusal? {
        RegionAdmission.refusal(minX: Double(r.minX), minY: Double(r.minY), maxX: Double(r.maxX), maxY: Double(r.maxY))
    }

    /// Whether a region drawn at `normalizedRect` reaches a run: admission
    /// gives no reason to refuse it.
    public static func isAdmitted(normalizedRect: CGRect) -> Bool {
        admission(normalizedRect: normalizedRect) == nil
    }

    /// The edit floor as a share of the page side: drawing, resizing and
    /// applying a found box hold every side of the box at least this long
    /// (`RegionAdmission.editFloor`). It is above admission's floor.
    public static let editFloor = CGFloat(RegionAdmission.editFloor)

    /// Whether `normalizedRect`'s part on the page is at least the edit floor
    /// on each side. A rectangle that meets it is admitted.
    public static func meetsEditFloor(normalizedRect r: CGRect) -> Bool {
        RegionAdmission.meetsEditFloor(minX: Double(r.minX), minY: Double(r.minY),
                                       maxX: Double(r.maxX), maxY: Double(r.maxY))
    }

    /// A found box grown to the edit floor: each side whose part on the page
    /// is under the floor becomes the floor long, centred on that part and
    /// slid onto the page. A side already at the floor keeps its edges.
    public static func grownToEditFloor(_ r: CGRect) -> CGRect {
        let s = r.standardized
        let x = RegionAdmission.grownToEditFloor(origin: Double(s.origin.x), length: Double(s.size.width))
        let y = RegionAdmission.grownToEditFloor(origin: Double(s.origin.y), length: Double(s.size.height))
        // A box the floor leaves alone comes back as the same rectangle.
        let keepsX = x.origin == Double(s.origin.x) && x.length == Double(s.size.width)
        let keepsY = y.origin == Double(s.origin.y) && y.length == Double(s.size.height)
        guard !(keepsX && keepsY) else { return r }
        return CGRect(x: x.origin, y: y.origin, width: x.length, height: y.length)
    }
}
