import SwiftUI
import UIKit
import XCTest
@testable import CertSigner

/// Regression: changing the display mode flashed grey and left the screen washed out. A picture of the
/// old screen was laid over the change, and going back to System did not always return to the
/// system's appearance.
@MainActor
final class AppearanceSwitchTests: XCTestCase {
    private func makeWindow() throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: Prism.ground.ignoresSafeArea())
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }

    /// The colour really drawn in the middle of the window.
    private func drawn(_ window: UIWindow) throws -> RGBA {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1), format: format).image { _ in
            _ = window.drawHierarchy(in: CGRect(x: -100, y: -100, width: 200, height: 200), afterScreenUpdates: true)
        }
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var pixel = [UInt8](repeating: 0, count: 4)
        try pixel.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(try XCTUnwrap(image.cgImage), in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return RGBA(r: Double(pixel[0]) / 255, g: Double(pixel[1]) / 255, b: Double(pixel[2]) / 255, a: 1)
    }

    private func assertDraws(_ style: UIUserInterfaceStyle, _ window: UIWindow, _ message: String, line: UInt = #line) throws {
        let expected = RGBA(Prism.ground, traits: UITraitCollection(userInterfaceStyle: style)), now = try drawn(window)
        XCTAssertLessThan(abs(now.r - expected.r) + abs(now.g - expected.g) + abs(now.b - expected.b), 0.05, message, line: line)
    }

    func testRapidSwitchingEndsOnTheLastChoiceInItsFullColour() async throws {
        let window = try makeWindow()
        defer { window.isHidden = true }
        let views = window.subviews.count
        let styles: [UIUserInterfaceStyle] = [.light, .dark, .unspecified]
        for round in 0..<12 {
            let style = styles[round % styles.count]
            AppearanceSwitch.set(style, on: window, animated: true)
            XCTAssertEqual(window.overrideUserInterfaceStyle, style, "the choice is real at once, only its picture dissolves")
            try await Task.sleep(nanoseconds: 60_000_000)
        }
        for style in [UIUserInterfaceStyle.dark, .light] {
            AppearanceSwitch.set(style, on: window, animated: true)
            try await Task.sleep(nanoseconds: 900_000_000)
            try assertDraws(style, window, "no veil is left over the screen")
            XCTAssertEqual(window.subviews.count, views, "nothing was added to the window")
        }
    }

    func testSystemReturnsToTheSystemsOwnAppearance() async throws {
        let window = try makeWindow()
        defer { window.isHidden = true }
        let system = window.traitCollection.userInterfaceStyle
        AppearanceSwitch.set(system == .dark ? .light : .dark, on: window, animated: false)
        AppearanceSwitch.set(.unspecified, on: window, animated: true)
        try await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertEqual(window.traitCollection.userInterfaceStyle, system)
        try assertDraws(system, window, "System shows the system's colours")
    }

    func testANewWindowStartsInTheStoredAppearance() throws {
        let window = try makeWindow()
        defer { window.isHidden = true }
        window.rootViewController?.view.addSubview(AppearanceAnchor.Anchor(style: .dark))
        XCTAssertEqual(window.overrideUserInterfaceStyle, .dark, "set before the first frame, so a forced mode never flashes")
    }

    // MARK: While something else is on screen

    /// The whole window, small: 40 × 80 pixels. Only for a window at rest: a photograph taken during a
    /// dissolve disturbs it, and shows the old look at the wrong size or long after it has gone.
    private func picture(_ window: UIWindow, save name: String? = nil) throws -> [UInt8] {
        let format = UIGraphicsImageRendererFormat()
        format.scale = window.traitCollection.displayScale
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
        if let name, let folder = ProcessInfo.processInfo.environment["CS_SCREENSHOTS"], !folder.isEmpty {
            try? image.pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("Look-\(name).png"))
        }
        var pixels = [UInt8](repeating: 0, count: 40 * 80)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: 40, height: 80, bitsPerComponent: 8, bytesPerRow: 40,
                                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.interpolationQuality = .medium
            context.draw(try XCTUnwrap(image.cgImage), in: CGRect(x: 0, y: 0, width: 40, height: 80))
        }
        return pixels
    }

    private enum Setting: String, CaseIterable { case page, sheet, signing, navigating, typing }

    /// A window showing one setting in `style`. `.navigating` returns its navigation controller to push on.
    private func stage(_ setting: Setting, _ style: UIUserInterfaceStyle) async throws -> (window: UIWindow, navigation: UINavigationController?) {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = style
        let rows = VStack { PrismGroup("Rows") { PrismRow("Storage", value: "142 MB") }; Spacer() }
            .padding(.top, 120).frame(maxWidth: .infinity, maxHeight: .infinity).background(PrismGround())
        var navigation: UINavigationController?
        switch setting {
        case .page, .sheet:
            window.rootViewController = UIHostingController(rootView: rows)
        case .signing:
            let state = InstrumentState(phase: .running, share: 0.5)
            window.rootViewController = UIHostingController(rootView: SigningInstrument(state: state, icon: nil, name: "Tidepool", size: 316)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(PrismGround()))
        case .typing:
            let page = UIHostingController(rootView: rows), field = UITextField(frame: CGRect(x: 20, y: 60, width: 200, height: 40))
            field.placeholder = "Name"
            // The caret would be a difference of its own.
            field.tintColor = .clear
            page.view.addSubview(field)
            window.rootViewController = page
        case .navigating:
            let made = UINavigationController(rootViewController: UIHostingController(rootView: rows))
            window.rootViewController = made
            navigation = made
        }
        window.isHidden = false
        window.layoutIfNeeded()
        if setting == .typing {
            window.makeKey()
            window.rootViewController?.view.subviews.compactMap { $0 as? UITextField }.first?.becomeFirstResponder()
        }
        if setting == .sheet {
            window.rootViewController?.present(UIHostingController(rootView: PrismStatement("A sheet", message: "It changes with the rest.")
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(PrismGround())), animated: false)
        }
        try await Task.sleep(for: .milliseconds(700))
        return (window, navigation)
    }

    /// Light to dark and back with a sheet or the keyboard open, while signing and in the middle of a push. The flash
    /// came from a picture laid over the change, so nothing may be added to the window, and it has to
    /// end as if it had always been that way (no veil). The frames in between are judged on the screen's
    /// own pixels, in `AppearanceTaps`.
    func testTheAppearanceChangesCleanlyWhateverIsOnScreen() async throws {
        for setting in Setting.allCases {
            for (from, to) in [(UIUserInterfaceStyle.light, UIUserInterfaceStyle.dark), (.dark, .light)] {
                let way = "\(setting.rawValue)-\(to == .dark ? "dark" : "light")"
                let reference = try await stage(setting, to)
                reference.navigation?.pushViewController(UIHostingController(rootView: PrismGround()), animated: false)
                try await Task.sleep(for: .milliseconds(300))
                let expected = try picture(reference.window)
                reference.window.isHidden = true

                let (window, navigation) = try await stage(setting, from)
                defer { window.isHidden = true }
                navigation?.pushViewController(UIHostingController(rootView: PrismGround()), animated: true)
                let views = window.subviews.count
                AppearanceSwitch.set(to, on: window, animated: true)
                XCTAssertEqual(window.traitCollection.userInterfaceStyle, to, "\(way): the new look is real at once")
                XCTAssertEqual(window.subviews.count, views, "\(way): nothing is laid over the change")
                try await Task.sleep(for: .milliseconds(700))
                var difference = 1.0
                for attempt in 0..<10 where difference >= 0.02 {
                    try await Task.sleep(for: .milliseconds(400))
                    let now = try picture(window, save: "\(way)-\(attempt)")
                    difference = Double(zip(now, expected).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(now.count) / 255
                }
                XCTAssertLessThan(difference, 0.02, "\(way): a veil is left over the screen")
                XCTAssertEqual(window.subviews.count, views, "\(way): nothing is left in the window")
            }
        }
    }
}
