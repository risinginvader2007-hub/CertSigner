import SwiftUI

// MARK: - Status glyph

/// A step or status: done, warning, stopped, waiting, working.
struct PrismCheck: View {
    enum Kind: Hashable { case ok, warn, bad, wait, now }
    let state: Kind
    var size: CGFloat = 22
    @Environment(\.prismAccent) private var accent

    var body: some View {
        ZStack {
            switch state {
            case .ok: glyph("checkmark", Prism.ok)
            case .warn: glyph("exclamationmark", Prism.warn)
            case .bad: glyph("xmark", Prism.bad)
            case .wait: Circle().strokeBorder(Prism.ink2.opacity(0.4), lineWidth: 1.5)
            case .now:
                Circle().strokeBorder(Prism.track, lineWidth: 2)
                Circle().inset(by: 1).trim(from: 0, to: 0.28)
                    .stroke(accent.fill, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func glyph(_ name: String, _ color: Color) -> some View {
        Image(systemName: name)
            .font(.system(size: size * 0.66, weight: .bold))
            .foregroundStyle(color)
    }
}

// MARK: - Failure

/// Something failed: what happened, one plain sentence, the technical text one tap away, Retry.
struct ErrorState: View {
    let title: String
    let message: String
    var details: String? = nil
    var retryTitle = "Try Again"
    var onRetry: (() -> Void)? = nil
    @State private var showsDetails = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PrismStatement(title, message: message) {
            VStack(alignment: .leading, spacing: Space.x3) {
                if let onRetry {
                    Button(action: onRetry) { Label(retryTitle, systemImage: "arrow.clockwise") }
                        .buttonStyle(.app(.secondary, size: .medium))
                }
                if let details, !details.isEmpty {
                    Button(showsDetails ? "Hide Details" : "Show Details") {
                        withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { showsDetails.toggle() }
                    }
                    .buttonStyle(.app(.text))
                    if showsDetails {
                        Text(details)
                            .font(.footnote.monospaced())
                            .foregroundStyle(Prism.ink2)
                            .textSelection(.enabled)
                            .transition(.opacity)
                    }
                }
            }
        }
    }
}

// MARK: - Shake

/// A refused entry. Increase `animatableData` inside an animation.
private struct Shake: GeometryEffect {
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 7 * sin(animatableData * .pi * 6), y: 0))
    }
}

extension View {
    /// Shakes once per increase of `count`. Still with Reduce Motion.
    func refusal(_ count: Int) -> some View { modifier(Refusal(count: count)) }
}

private struct Refusal: ViewModifier {
    let count: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .modifier(Shake(animatableData: reduceMotion ? 0 : CGFloat(count)))
            .animation(reduceMotion ? nil : .linear(duration: 0.4), value: count)
    }
}
