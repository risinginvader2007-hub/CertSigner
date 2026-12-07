import SwiftUI

/// Short animated intro, shown once on first launch. Tap anywhere (or Skip) to dismiss.
/// Matches the launch-screen colour so launch → intro → app is seamless. Fades only with Reduce Motion.
struct IntroOverlay: View {
    let onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stage = 0
    @State private var finished = false

    var body: some View {
        ZStack {
            Color(red: 0.027, green: 0.031, blue: 0.055).ignoresSafeArea()
            // Prism ground: one soft spectral key light behind the mark, no aurora.
            RadialGradient(colors: [Prism.rgb(0x6C7BFF).opacity(0.28), .clear], center: .center, startRadius: 8, endRadius: 260)
                .ignoresSafeArea()
                .opacity(stage >= 1 ? 1 : 0)

            VStack(spacing: Space.x5) {
                ZStack {
                    LinearGradient(colors: Prism.spectrum, startPoint: .leading, endPoint: .trailing)
                        .frame(width: 150, height: 18)
                        .blur(radius: 22)
                        .opacity(stage >= 1 ? 0.55 : 0)
                        .offset(y: 54)
                    PrismMarkTile(side: 112)
                        .shadow(color: .black.opacity(0.45), radius: 24, y: 14)
                }
                .scaleEffect(reduceMotion ? 1 : (stage >= 1 ? 1 : 0.72))
                .opacity(stage >= 1 ? 1 : 0)

                VStack(spacing: Space.x2) {
                    Text("CertSigner")
                        .font(.system(size: 36, weight: .bold))
                        .tracking(-0.6)
                        .foregroundColor(.white)
                    Text("Sign. Install. Yours.")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.white.opacity(0.65))
                }
                .opacity(stage >= 2 ? 1 : 0)
                .offset(y: reduceMotion || stage >= 2 ? 0 : 12)
            }

            VStack {
                HStack {
                    Spacer()
                    Button("Skip") { finish() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white.opacity(0.8))
                        .frame(minWidth: 44, minHeight: 44)
                        .padding(.horizontal, Space.x4)
                }
                Spacer()
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("CertSigner")
        .accessibilityAction(named: "Skip intro") { finish() }
        .task {
            withAnimation(PrismMotion.animation(.success, reduceMotion: reduceMotion)) { stage = 1 }
            try? await Task.sleep(nanoseconds: 350_000_000)
            withAnimation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion)) { stage = 2 }
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            finish()
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        Haptics.impact(.light)
        onFinish()
    }
}
