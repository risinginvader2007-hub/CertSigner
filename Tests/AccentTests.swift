import XCTest
import SwiftUI
@testable import CertSigner

/// Accents: a selection stored by an older version still resolves, every accent is readable as text and
/// visible as a mark in both appearances, and custom blends save and delete.
@MainActor
final class AccentTests: XCTestCase {
    func testSelectionsFromOlderVersionsStillResolve() {
        for option in AccentOption.allCases { XCTAssertEqual(Accent.resolve(id: option.rawValue).id, option.rawValue) }
        XCTAssertEqual(Accent.resolve(id: nil).id, "aurora")
        XCTAssertEqual(Accent.resolve(id: "custom.deleted").id, "aurora", "unknown ids fall back")
    }

    func testEveryAccentIsReadableOnTheLeastFavourableGround() {
        XCTAssertEqual(Accent.blends.count, 16)
        XCTAssertEqual(Set((Accent.solids + Accent.blends).map(\.id)).count, Accent.solids.count + 16, "unique ids")
        XCTAssertEqual(Accent.resolve(id: "blend.galaxy").colors.count, 3)
        let extremes = [Accent(id: "a", name: "White", hex: ["#FFFFFF", "#FFFFFF"]), Accent(id: "b", name: "Black", hex: ["#000000", "#000000"])]
        for accent in Accent.solids + Accent.blends + extremes {
            let c = accent.resolved
            XCTAssertGreaterThanOrEqual(c.textLight.contrast(with: Accent.groundLight), 4.5, "\(accent.name) text, light")
            XCTAssertGreaterThanOrEqual(c.textDark.contrast(with: Accent.groundDark), 4.5, "\(accent.name) text, dark")
            XCTAssertGreaterThanOrEqual(c.fillLight.contrast(with: Accent.groundLight), 3, "\(accent.name) mark, light")
            XCTAssertGreaterThanOrEqual(c.fillDark.contrast(with: Accent.groundDark), 3, "\(accent.name) mark, dark")
            // The better of white and near black: nothing on every colour can do more than this.
            XCTAssertGreaterThanOrEqual(c.fillLight.contrast(with: Accent.label(on: c.fillLight, first: Accent.paper)), 4.4, "\(accent.name) label, light")
            XCTAssertGreaterThanOrEqual(c.fillDark.contrast(with: Accent.label(on: c.fillDark, first: Accent.night)), 4.4, "\(accent.name) label, dark")
        }
    }

    /// The fixed inks, measured the same way.
    func testInksAreReadableOnTheLeastFavourableGround() {
        for (style, ground) in [(UIUserInterfaceStyle.light, Accent.groundLight), (.dark, Accent.groundDark)] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            for (name, color) in [("ink", Prism.ink), ("ink2", Prism.ink2), ("ok", Prism.ok), ("signal", Prism.signal)] {
                XCTAssertGreaterThanOrEqual(RGBA(color, traits: traits).contrast(with: ground), 4.5, "\(name), \(style == .dark ? "dark" : "light")")
            }
        }
    }

    /// Two copies of one accent are the same accent, so choosing it again changes nothing on screen.
    func testTheSameAccentIsEqualAndADifferentOneIsNot() {
        XCTAssertEqual(Accent(.orange), Accent(.orange))
        XCTAssertNotEqual(Accent(.orange), Accent(.green))
        func blend(_ name: String, _ hex: [String]) -> Accent { Accent(id: "mine", name: name, hex: hex, isCustom: true) }
        XCTAssertEqual(blend("Mine", ["#112233", "#AABBCC"]), blend("Mine", ["#112233", "#AABBCC"]))
        XCTAssertNotEqual(blend("Mine", ["#112233", "#AABBCC"]), blend("Mine", ["#112233", "#AABBCD"]), "an edited blend is a change")
        XCTAssertNotEqual(blend("Mine", ["#112233"]), blend("Yours", ["#112233"]))
    }

    func testLightLevelIsStoredPerAppearance() throws {
        let suite = "light-level-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(GlowLevel.stored(dark: false, defaults: defaults), .normal)
        defaults.set(GlowLevel.high.rawValue, forKey: GlowLevel.storageKey(dark: false))
        XCTAssertEqual(GlowLevel.stored(dark: false, defaults: defaults), .high)
        XCTAssertEqual(GlowLevel.stored(dark: true, defaults: defaults), .normal)
    }

    func testCustomBlendSaveResolveDelete() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "accent-test-\(UUID().uuidString)"))
        let library = AccentLibrary(defaults: defaults)
        let saved = library.add(name: "  ", hex: ["#112233", "#AABBCC"])
        XCTAssertEqual(saved.name, "My Blend")
        XCTAssertTrue(saved.isCustom)
        XCTAssertEqual(library.customs.map(\.id), [saved.id])
        XCTAssertEqual(Accent.resolve(id: saved.id, defaults: defaults).id, saved.id)
        XCTAssertEqual(AccentLibrary(defaults: defaults).customs.count, 1, "persists")
        library.delete(saved.id)
        XCTAssertTrue(library.customs.isEmpty)
        XCTAssertEqual(Accent.resolve(id: saved.id, defaults: defaults).id, "aurora")
        XCTAssertEqual(RGBA(hex: "#FF0080")?.hex, "#FF0080")
    }
}
