import SwiftUI

/// Prism signing steps (PrismF-Signing): one content group of step rows, each with its Prism check
/// (done · the spectral "now" ring · waiting · failed), then the signing log behind a disclosure.
/// The ring itself is the signing instrument above (PrismSigningRing, Codex motion); `showsRing`
/// keeps a compact ring for callers without it.
struct SigningProgressView: View {
    var currentStep: SigningStep?
    var progress: Double
    var log: [LogLine]
    var result: AnimatedResultIcon.Result?
    var failureMessage: String?
    /// False when a screen shows the Prism signing instrument above the step list instead.
    var showsRing = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shakes = 0
    @State private var showsLog = false

    var body: some View {
        VStack(spacing: Space.x5) {
            if showsRing {
                ZStack {
                    if let result {
                        AnimatedResultIcon(result: result, size: 120)
                            .transition(.scale.combined(with: .opacity))
                    } else {
                        ProgressRing(progress: progress, lineWidth: 10)
                            .frame(width: 132, height: 132)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(height: 140)
                .shake(shakes)
                .animation(PrismMotion.animation(.success, reduceMotion: reduceMotion), value: result)
            }

            if let failureMessage, result == .failure {
                Text(failureMessage)
                    .font(.subheadline)
                    .foregroundStyle(Prism.bad)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }

            stepList
            logView
        }
        .onChange(of: result) { newValue in
            if newValue == .failure, !reduceMotion {
                withAnimation(.linear(duration: 0.45)) { shakes += 1 }
            }
        }
    }

    private var stepList: some View {
        PrismGroup {
            ForEach(Array(SigningStep.allCases.enumerated()), id: \.element) { index, step in
                if index > 0 { PrismHairline(inset: 56) }
                StepRow(title: title(step), state: state(step))
            }
        }
        .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: currentStep)
        .animation(PrismMotion.animation(.success, reduceMotion: reduceMotion), value: result)
    }

    private var logView: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                Haptics.selection()
                withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { showsLog.toggle() }
            } label: {
                HStack(spacing: Space.x3) {
                    Image(systemName: "text.alignleft")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Prism.ink2)
                        .frame(width: 24)
                    Text("Signing log")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Prism.ink)
                    Spacer(minLength: Space.x2)
                    Text("\(log.count)")
                        .font(Prism.Typeface.footnote)
                        .monospacedDigit()
                        .foregroundStyle(Prism.ink3)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Prism.ink3)
                        .rotationEffect(.degrees(showsLog ? 90 : 0))
                }
                .padding(.horizontal, Space.x4)
                .frame(minHeight: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle(scale: 0.99))
            .accessibilityLabel(showsLog ? "Hide signing log" : "Show signing log")

            if showsLog {
                PrismHairline(inset: Space.x4)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            ForEach(log) { line in
                                Text(line.text)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(line.isError ? Prism.bad : Prism.ink2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                                    .id(line.id)
                            }
                        }
                        .padding(Space.x4)
                    }
                    .frame(height: 180)
                    .onAppear { if let last = log.last { proxy.scrollTo(last.id, anchor: .bottom) } }
                    .onChange(of: log.count) { _ in
                        guard let last = log.last else { return }
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
                .transition(.opacity)
            }
        }
        .prismContent(cornerRadius: 24)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func title(_ step: SigningStep) -> String {
        guard state(step) == .ok else { return step.title }
        switch step {
        case .unpacking: return "Prepared the app"
        case .patching: return "Patched"
        case .signing: return "Signed"
        case .packaging: return "Packaged"
        }
    }

    private func state(_ step: SigningStep) -> PrismCheck.Kind {
        if result == .success { return .ok }
        guard let currentStep else { return .wait }
        if step.rawValue < currentStep.rawValue { return .ok }
        if step == currentStep { return result == .failure ? .bad : .now }
        return .wait
    }
}

/// One Prism step row: 50 pt, check, title (semibold while active, ink3 while waiting).
private struct StepRow: View {
    let title: String
    let state: PrismCheck.Kind

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spin = false

    var body: some View {
        HStack(spacing: Space.x3) {
            PrismCheck(state: state)
                .rotationEffect(.degrees(state == .now && spin ? 360 : 0))
                .id(state)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            Text(title)
                .font(.body.weight(state == .now ? .semibold : .medium))
                .foregroundStyle(state == .wait ? Prism.ink3 : (state == .bad ? Prism.bad : Prism.ink))
                .lineLimit(1)
            Spacer(minLength: Space.x2)
        }
        .padding(.horizontal, Space.x4)
        .frame(minHeight: 50)
        .onAppear { startSpin() }
        .onChange(of: state) { _ in startSpin() }
        .accessibilityElement(children: .combine)
        .accessibilityValue(label)
    }

    private func startSpin() {
        // The active ring turns slowly while its step runs; it is the step's progress signal, not
        // decoration, and stops for Reduce Motion.
        guard state == .now, !reduceMotion else { spin = false; return }
        spin = false
        withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) { spin = true }
    }

    private var label: String {
        switch state {
        case .ok: return "Done"
        case .now: return "In progress"
        case .bad: return "Failed"
        case .warn: return "Needs attention"
        case .wait: return "Pending"
        }
    }
}
