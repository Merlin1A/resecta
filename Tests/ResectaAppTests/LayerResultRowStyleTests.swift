import Testing
import Foundation
@testable import ResectaApp
@testable import RedactionEngine

// `LayerResultRow`'s custom-glyph predicate.

@Suite("LayerResultRow glyph", .tags(.display))
@MainActor
struct LayerResultRowStyleTests {

    private func layer(status: VerificationStatus) -> LayerResult {
        LayerResult(name: "L", symbolName: "shield", status: status,
                    shortDescription: "", detailDescription: "",
                    pageReferences: nil, durationSeconds: 0)
    }

    // MARK: - Custom glyph predicate

    // The glyph column draws a custom asset or the stored SF fallback; the
    // predicate is the router's own lookup.
    @Test("isCustom is true exactly for an identity with a custom asset — never for a name alone")
    func isCustomIsTrueExactlyForTheAssetLayers() {
        // No identity (the Page Count gate row's shape): the stored SF
        // symbol, whatever the name says.
        let ocr = LayerResult(
            name: "OCR Check", symbolName: "x", status: .pass, shortDescription: "",
            detailDescription: "", pageReferences: nil, durationSeconds: 0)
        #expect(!VerificationSymbol.isCustom(ocr))
        let stamped = LayerResult(
            name: "Legacy Name", symbolName: "x", status: .pass, shortDescription: "",
            detailDescription: "", pageReferences: nil, durationSeconds: 0, layer: .ocrCheck)
        #expect(VerificationSymbol.isCustom(stamped))
        let recheck = LayerResult(
            name: VerificationLayer.searchRecheck.name,
            symbolName: VerificationLayer.searchRecheck.symbolName,
            status: .pass, shortDescription: "", detailDescription: "",
            pageReferences: nil, durationSeconds: 0, layer: .searchRecheck)
        #expect(!VerificationSymbol.isCustom(recheck))
        #expect(!VerificationSymbol.isCustom(layer(status: .pass)))
    }
}
