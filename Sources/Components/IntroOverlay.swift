import SwiftUI

/// Shown once, on first launch: the certificate's dial comes alight, then the app's name. It starts on
/// the launch screen's colour, so nothing flashes. Tap anywhere to skip. Fades only with Reduce Motion.
struct IntroOverlay: View {
    let onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lit = false
    @State private var named = false
    @State private var finished = false

    var body: some View {
        ZStack {
            Color("LaunchBackground").ignoresSafeArea()
            VStack(spacing: Space.x8) {
                SigningDial(share: lit || reduceMotion ? 1 : 0, accent: PrismOptics.valid) { EmptyView() }
                    .frame(width: 220, height: 220)
                    .scaleEffect(reduceMotion || lit ? 1 : 0.92)
                    .opacity(lit ? 1 : 0)
                VStack(spacing: Space.x2) {
                    Text("CertSigner").prismText(.title).foregroundStyle(Prism.coverInk)
                    Text("Signs apps on your iPhone.").prismText(.body).foregroundStyle(Prism.coverInk2.opacity(0.75))
                }
                .opacity(named ? 1 : 0)
            }
            .padding(.horizontal, Space.x6)
        }
        .environment(\.colorScheme, .dark)
        .overlay(alignment: .topTrailing) {
            Button("Skip") { finish() }
                .prismText(.button)
                .foregroundStyle(Prism.coverInk2)
                .frame(minWidth: 60, minHeight: 44)
                .padding(.horizontal, Space.x2)
        }
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Skip intro") { finish() }
        .task {
            withAnimation(PrismMotion.animation(.elevation, reduceMotion: reduceMotion)) { lit = true }
            try? await Task.sleep(nanoseconds: 420_000_000)
            withAnimation(PrismMotion.animation(.appearance, reduceMotion: reduceMotion)) { named = true }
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
