import Testing
import Foundation
import CoreGraphics
import SwiftUI
import UIKit
@testable import ResectaApp

// The mark's ink and edge under Increase Contrast and in each appearance:
// the ink goes to pure black or white, and the edge strengthens.

@Suite("The home mark")
struct HomeMarkTests {

    @Test("Under Increase Contrast the ink is pure black or white", arguments: [
        UIUserInterfaceStyle.light, UIUserInterfaceStyle.dark
    ])
    func highContrastInk(style: UIUserInterfaceStyle) {
        let trait = UITraitCollection(userInterfaceStyle: style).modifyingTraits {
            $0.accessibilityContrast = .high
        }
        expectColor(ResectaTokens.BrandMark.ink, trait: trait, hex: style == .dark ? 0xFFFFFF : 0x000000,
                    "ink at Increase Contrast (\(style == .dark ? "dark" : "light"))")
    }

    @Test("The edge: a black hairline in light, a white rim in dark, stronger at Increase Contrast", arguments: [
        UIUserInterfaceStyle.light, UIUserInterfaceStyle.dark
    ])
    func edgeStops(style: UIUserInterfaceStyle) {
        let dark = style == .dark
        let standard: [CGFloat] = dark ? [0.32, 0.14, 0.20] : [0.07, 0.07, 0.07]
        let high: [CGFloat] = dark ? [0.55, 0.40, 0.45] : [0.20, 0.20, 0.20]
        let base = UITraitCollection(userInterfaceStyle: style)
        let contrast = base.modifyingTraits { $0.accessibilityContrast = .high }
        #expect(ResectaTokens.BrandMark.edge.count == 3)
        for (trait, alphas) in [(base, standard), (contrast, high)] {
            for (stop, alpha) in zip(ResectaTokens.BrandMark.edge, alphas) {
                expectColor(stop, trait: trait, hex: dark ? 0xFFFFFF : 0x000000, alpha: alpha,
                            "edge (\(dark ? "dark" : "light"))")
            }
        }
    }

    // Component equality within 1/255: the tokens are authored as sRGB
    // 8-bit hex; the tolerance only absorbs float rounding.
    private func expectColor(_ color: Color, trait: UITraitCollection, hex: UInt32, alpha: CGFloat = 1, _ label: String) {
        let resolved = UIColor(color).resolvedColor(with: trait)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        #expect(resolved.getRed(&r, green: &g, blue: &b, alpha: &a), "\(label)")
        let er = CGFloat((hex >> 16) & 0xFF) / 255
        let eg = CGFloat((hex >> 8) & 0xFF) / 255
        let eb = CGFloat(hex & 0xFF) / 255
        let tolerance: CGFloat = 1.0 / 255.0
        #expect(abs(r - er) <= tolerance && abs(g - eg) <= tolerance && abs(b - eb) <= tolerance && abs(a - alpha) <= tolerance,
                "\(label): \(r * 255), \(g * 255), \(b * 255), \(a)")
    }
}
