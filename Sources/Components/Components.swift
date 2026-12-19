import SwiftUI

// MARK: - Status glyph

/// The mark of a step: done, needs something, waiting, working.
struct PrismCheck: View {
    enum Kind: Hashable { case ok, bad, wait, now }
    let state: Kind
    var size: CGFloat = 24
    @Environment(\.prismAccent) private var accent

    var body: some View {
        ZStack {
            switch state {
            case .ok:
                Circle().fill(Prism.solid)
                glyph("checkmark", Prism.onSolid)
            case .bad:
                Circle().fill(Prism.signalWash)
                glyph("exclamationmark", Prism.signal)
            case .wait:
                Circle().strokeBorder(Prism.unlit, lineWidth: 1.5)
            case .now:
                Circle().strokeBorder(Prism.ink, lineWidth: 1.5)
                Circle().fill(accent.fill).frame(width: size / 3, height: size / 3)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func glyph(_ name: String, _ color: Color) -> some View {
        Image(systemName: name)
            .font(.system(size: size * 0.46, weight: .bold))
            .foregroundStyle(color)
    }
}

/// Work with no measure, small: a ring with one lit part that goes round.
struct PrismSpinner: View {
    var size: CGFloat = 20

    var body: some View {
        PrismProgressFrames(turning: true) { _, turn in
            ZStack {
                Circle().strokeBorder(Prism.unlit, lineWidth: 2)
                Circle().inset(by: 1).trim(from: 0, to: 0.25)
                    .stroke(Prism.ink, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(turn * 360 - 90))
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel("In progress")
    }
}

/// A short fact beside a name: a version, "Debug".
struct PrismTag: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(Prism.ink2)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(minHeight: 22)
            .prismRecess(radius: 7)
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
            VStack(spacing: Space.x2) {
                if let onRetry {
                    Button(action: onRetry) { Label(retryTitle, systemImage: "arrow.clockwise") }
                        .buttonStyle(.app(.secondary, size: .medium))
                        .fixedSize(horizontal: true, vertical: false)
                }
                if let details, !details.isEmpty {
                    Button(showsDetails ? "Hide Details" : "Show Details") {
                        withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { showsDetails.toggle() }
                    }
                    .buttonStyle(.app(.text))
                    if showsDetails {
                        Text(details)
                            .prismText(.identifier)
                            .foregroundStyle(Prism.ink2)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Space.x3)
                            .prismRecess()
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
