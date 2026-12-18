import Foundation

/// Identity of one verification check.
///
/// Every check the engine can run is one case here, in canonical order. A
/// layer carries its own display name, SF Symbol fallback, execution phase
/// and mode applicability, so the per-mode order and count come from
/// `VerificationEngine.layers(for:)` and never from an index table: a
/// further check is one new case plus one body in `runLayer`, and no
/// consumer does index arithmetic.
///
/// The order is the declaration order. Both modes run all eight: the five
/// base checks, the two post-sequential checks and Box Fill. The two
/// post-sequential checks — the search re-check, then the detection sweep —
/// run last in both modes; Box Fill is declared last, so it is numbered
/// last, and runs with the catalog readers.
public enum VerificationLayer: String, CaseIterable, Sendable, Hashable {
    case textExtraction
    case ocrCheck
    case binaryStringSearch
    case structureCheck
    case metadataCheck
    case searchRecheck
    case detectionSweep
    case boxFill

    /// When a layer runs inside a verification pass. The coordinator groups
    /// `layers(for:)` by phase: the parallel base batch first (independent
    /// reads, one document instance each), then the catalog readers in
    /// sequence (the structure and metadata checks, then Box Fill), then the
    /// sandwich checks in sequence (inter-layer baselines), then the
    /// post-sequential checks last.
    public enum ExecutionPhase: Sendable, Hashable, CaseIterable {
        case parallelBase
        case catalogSequential
        case sandwichSequential
        case postSequential
    }

    /// Human-readable layer name (the results-row title after "Layer N:").
    public var name: String {
        switch self {
        case .textExtraction: "Text Extraction"
        case .ocrCheck: "OCR Check"
        case .binaryStringSearch: "Binary String Search"
        case .structureCheck: "Structure Check"
        case .metadataCheck: "Metadata Check"
        case .searchRecheck: "Search Re-check"
        case .detectionSweep: "Detection Sweep"
        case .boxFill: "Box Fill"
        }
    }

    /// SF Symbol name stored on the layer's result. The app routes mapped
    /// identities to its custom assets and falls back to this symbol.
    public var symbolName: String {
        switch self {
        case .textExtraction: "doc.text.magnifyingglass"
        case .ocrCheck: "text.viewfinder"
        case .binaryStringSearch: "01.square.fill"
        case .structureCheck: "rectangle.3.group"
        case .metadataCheck: "info.circle"
        case .searchRecheck: "text.page.badge.magnifyingglass"
        case .detectionSweep: "rectangle.and.text.magnifyingglass"
        case .boxFill: "rectangle.inset.filled"
        }
    }

    /// Execution phase (see `ExecutionPhase`).
    public var phase: ExecutionPhase {
        switch self {
        case .textExtraction, .ocrCheck, .binaryStringSearch:
            .parallelBase
        case .structureCheck, .metadataCheck, .boxFill:
            .catalogSequential
        case .searchRecheck, .detectionSweep:
            .postSequential
        }
    }

    /// Whether the layer runs on output produced in `mode`.
    public func appliesTo(_ mode: PipelineMode) -> Bool {
        switch mode {
        case .searchableRedaction:
            return true
        case .secureRasterization:
            switch self {
            case .textExtraction, .ocrCheck, .binaryStringSearch,
                 .structureCheck, .metadataCheck, .searchRecheck, .detectionSweep,
                 .boxFill:
                return true
            }
        }
    }
}
