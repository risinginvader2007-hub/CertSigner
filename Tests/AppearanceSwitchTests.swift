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
        window.rootViewController = UIHostingController(rootView: Prism.groundSolid.ignoresSafeArea())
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
        let expected = RGBA(Prism.groundSolid, traits: UITraitCollection(userInterfaceStyle: style)), now = try drawn(window)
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
}
