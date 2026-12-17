import Testing
import Foundation
import SwiftUI
@testable import ResectaApp

// Partial revival of
// `Anim.resolvedTransition(standard:reduceMotion:)`, removed by the
// dead-code wave (ref `0f9fc672`) as never-read even though the
// resolver was already the intended wiring. This suite pins:
//
//  1. Reachability of `resolvedTransition` against both Reduce-Motion
//     flags, mirroring `ToastReduceMotionTests`'s posture for
//     `Anim.resolved` (the actual `AnyTransition` swap is opaque —
//     `AnyTransition` is not Equatable — so these assert reachability,
//     not value equality).
//  2. A source-scanning pin (mirrors `HonestySurfacesTests.loadRepoFile`)
//     asserting every `.move(edge` occurrence under
//     `Sources/ResectaApp/Views` sits inside a `resolvedTransition(`
//     call — a regression to a raw, unresolved `.move(edge` transition
//     trips this rather than silently reverting the Reduce-Motion fix.

@Suite("Transition resolver adoption")
struct TransitionResolverTests {

    // `AnyTransition` is not `Equatable`; its description names the
    // transition it wraps, so two transitions built the same way describe
    // the same and a move and an opacity fade describe differently.
    private func describe(_ transition: AnyTransition) -> String {
        String(describing: transition)
    }

    @Test("resolvedTransition with Reduce Motion off returns the standard transition")
    func resolvedTransitionReduceMotionOff() {
        let resolved = ResectaTokens.Anim.resolvedTransition(
            standard: .move(edge: .top),
            reduceMotion: false
        )
        #expect(describe(resolved) == describe(.move(edge: .top)))
        #expect(describe(resolved) != describe(.opacity))
    }

    @Test("resolvedTransition with Reduce Motion on returns the opacity fade")
    func resolvedTransitionReduceMotionOn() {
        let resolved = ResectaTokens.Anim.resolvedTransition(
            standard: .move(edge: .top),
            reduceMotion: true
        )
        #expect(describe(resolved) == describe(.opacity))
        #expect(describe(resolved) != describe(.move(edge: .top)))
    }

    @Test("resolvedTransition keeps an asymmetric standard transition unless Reduce Motion is on")
    func resolvedTransitionAsymmetricReachable() {
        let standard = AnyTransition.asymmetric(
            insertion: .move(edge: .trailing).combined(with: .opacity),
            removal: .opacity
        )
        let kept = ResectaTokens.Anim.resolvedTransition(standard: standard, reduceMotion: false)
        let faded = ResectaTokens.Anim.resolvedTransition(standard: standard, reduceMotion: true)
        #expect(describe(kept) == describe(standard))
        #expect(describe(faded) == describe(.opacity))
    }

    // MARK: - Source-scanning pin

    @Test("Every .move(edge site under Sources/ResectaApp/Views sits inside a resolvedTransition( call")
    func allMoveEdgeSitesRideTheResolver() throws {
        let viewsRoot = repoRoot().appendingPathComponent("Sources/ResectaApp/Views")
        let swiftFiles = try Self.swiftFiles(under: viewsRoot)
        #expect(!swiftFiles.isEmpty, "expected a non-empty .swift file list under Sources/ResectaApp/Views")

        var totalMoveEdgeSites = 0
        for fileURL in swiftFiles {
            let source = try String(contentsOf: fileURL, encoding: .utf8)
            let (count, violations) = Self.moveEdgeViolations(in: source)
            totalMoveEdgeSites += count
            #expect(violations.isEmpty,
                    "\(fileURL.lastPathComponent): \(violations.joined(separator: "; "))")
        }
        // The ref's own count — a drift here means either a site was
        // added/removed elsewhere, or (more likely) a comment mentioning
        // `.move(edge` inflated the count; keep this in sync deliberately.
        // Eight since the scan summary banner went with its file,
        // DocumentEditorView+DetectionBanner.swift: its top-edge slide in
        // detectionBannerOverlay was the ninth site. Six since the running
        // screen became one ring and one line: the editor's trailing-edge
        // slide-in of VerificationProgressView (DocumentEditorView.swift)
        // and each finished check's bottom-edge row slide-in
        // (VerificationProgressView.swift) went with it.
        // Four since brief messages got one host: ContentView's two toast
        // overlays and Search's own bottom overlay became the one slide-in
        // in Messages/MessageHost.swift.
        // Three since the paused notice moved into the editor's band: its
        // top-edge slide in DocumentEditorView+ResumeBanner.swift became the
        // band's one slide in DocumentEditorView+TopBanner.swift.
        // Two since the results row's card look went: its opened block's
        // top-edge slide in LayerResultRow.swift was drawn only by a preview.
        #expect(totalMoveEdgeSites == 2,
                "expected 2 `.move(edge` sites under Sources/ResectaApp/Views, found \(totalMoveEdgeSites)")
    }

    /// For every occurrence of a REAL `.move(edge: .something)` call in
    /// `source`, the NEAREST preceding marker — whichever of
    /// `resolvedTransition(` or a bare `.transition(` appears closer to
    /// it — must be `resolvedTransition(`. This is intentionally
    /// distance-agnostic (no paren-balancing): the contract is "this
    /// `.move(edge` is wrapped by the resolver, not a bare
    /// `.transition(` call", which the closer-marker comparison captures
    /// without a full parser.
    ///
    /// The needle is `.move(edge: .` (colon, SPACE, dot) rather than the
    /// bare `.move(edge:` prefix so prose mentions in doc comments — this
    /// very file, `ResectaTokens.swift`, `LayerResultRow.swift`, and
    /// `VerificationResultsView.swift` all narrate `` `.move(edge:)` ``
    /// (no trailing space + case value) — never count as sites or skew
    /// the site total.
    static func moveEdgeViolations(in source: String) -> (count: Int, violations: [String]) {
        let needle = ".move(edge: ."
        var violations: [String] = []
        var count = 0
        var searchStart = source.startIndex
        while let needleRange = source.range(of: needle, range: searchStart..<source.endIndex) {
            count += 1
            let prefix = source[source.startIndex..<needleRange.lowerBound]
            let lastResolved = prefix.range(of: "resolvedTransition(", options: .backwards)
            let lastBareTransition = prefix.range(of: ".transition(", options: .backwards)
            switch (lastResolved, lastBareTransition) {
            case (nil, _):
                let offset = source.distance(from: source.startIndex, to: needleRange.lowerBound)
                violations.append("no resolvedTransition( precedes .move(edge at offset \(offset)")
            case (.some(let resolvedRange), .some(let bareRange))
                where bareRange.lowerBound > resolvedRange.lowerBound:
                let offset = source.distance(from: source.startIndex, to: needleRange.lowerBound)
                violations.append("a bare .transition( sits closer than resolvedTransition( before .move(edge at offset \(offset)")
            default:
                break
            }
            searchStart = needleRange.upperBound
        }
        return (count, violations)
    }

    private static func swiftFiles(under directory: URL) throws -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: nil
        ) else { return [] }
        var result: [URL] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            result.append(url)
        }
        return result
    }

    private func repoRoot(from file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)")
            .deletingLastPathComponent()   // Tests/ResectaAppTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // <repo root>
    }
}
