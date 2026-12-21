import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// A value printed after its label, on a typed page that Scan reads whole, as
// the app runs it, at its three settings. What is asked is the box: whether
// every letter and digit of the value lies under one. The other lines of the
// page hold nothing Scan lists, so a row or a box here comes from the value's
// own line.

@Suite("Scan and a value after its label", .tags(.search))
struct ScanLabelledValueTests {

    /// Lines set between plain ones, one of them holding a value.
    struct Labelled: Sendable, CustomTestStringConvertible {
        let lines: [String]
        /// The value, whole, as it is printed.
        let value: String
        /// What kind of value it is.
        let kind: PIICategory
        /// The settings that should list it.
        var settings = CourierPageScan.settings

        init(_ lines: String..., value: String, _ kind: PIICategory, at settings: [SettingsPreset] = CourierPageScan.settings) {
            self.lines = lines
            self.value = value
            self.kind = kind
            self.settings = settings
        }

        var testDescription: String { lines.joined(separator: " / ") }
        var page: CourierPageScan { ScanLabelledValueTests.page(lines) }
        /// The value's line on the page.
        var line: Int? { page.typed.firstIndex { $0.contains(value) } }
    }

    static func page(_ lines: [String]) -> CourierPageScan {
        CourierPageScan(typed: [
            "The blue folder stays on the shelf beside the green door.",
            "Please leave the lamp on when the last person goes home at night.",
        ] + lines + [
            "The garden gate is painted every spring before the first warm week.",
            "Tea and bread are set out on the long table in the hall.",
        ])
    }

    /// The page's text holds each of `lines` as it was drawn, so that a miss
    /// is the rule's and not the page's.
    static func requireReadAsDrawn(_ page: CourierPageScan, _ lines: [String]) throws {
        let text = try #require(page.document()?.page(at: 0)?.string)
        for line in lines { try #require(text.contains(line), "the page's text reads \(text.debugDescription)") }
    }

    // MARK: - What stays unlisted

    /// Numbers a wider rule for labels could take: a range of blood sugar
    /// after "dL", a loan's number written like a phone's, and ten digits
    /// after "Work", which no phone rule may read as a phone's label.
    static let notPersonal = ["mg/dL 70-99", "Loan Number 312-621-4862", "Work Order 3126214862"]

    @Test("A measured range, a loan number and an order number are on no list", arguments: notPersonal)
    func staysUnlisted(line: String) async throws {
        let page = Self.page([line])
        try Self.requireReadAsDrawn(page, [line])
        for setting in CourierPageScan.settings {
            let rows = try await page.rows(at: setting)
            #expect(rows.isEmpty, "\(setting): \(rows.map(CourierPageScan.name))")
        }
    }
}
