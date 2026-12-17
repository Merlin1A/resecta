import Testing
import SwiftUI
@testable import ResectaApp

// Pin the `Anim.resolved(_:reduceMotion:)` adoption
// posture at the toast surface: every `withAnimation(` in the toast queue
// passes through the resolver, so a regression to a raw
// `withAnimation(toastIn)` call site turns this red. The swap between
// `easeInOut(0.2)` and the spring is documented at the `Anim.resolved`
// declaration itself in `ResectaTokens.swift`.

@Suite("Toast Reduce-Motion adoption")
struct ToastReduceMotionTests {

    @Test("Every animation in the queue goes through the resolver")
    func everyQueueAnimationIsResolved() throws {
        let file = URL(fileURLWithPath: "\(#filePath)")
            .deletingLastPathComponent()   // Tests/ResectaAppTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // <repo root>
            .appendingPathComponent("Sources/ResectaApp/State/ToastQueueManager.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        var animations = 0
        for line in source.components(separatedBy: "\n") {
            let code = line.trimmingCharacters(in: .whitespaces)
            if code.hasPrefix("//") { continue }
            var rest = Substring(code)
            while let open = rest.range(of: "withAnimation(") {
                animations += 1
                let argument = rest[open.upperBound...]
                #expect(argument.hasPrefix("ResectaTokens.Anim.resolved("),
                        "an animation that skips the resolver: \(code)")
                rest = argument
            }
        }
        // Showing, leaving and clearing all animate.
        #expect(animations >= 3, "the queue's animations were not read")
    }
}
