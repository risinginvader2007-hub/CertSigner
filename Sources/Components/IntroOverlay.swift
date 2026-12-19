import SwiftUI

/// Shown once, on first launch: the signing ring closes around the app's own icon, then its name. It starts on
/// the launch screen's colour, so nothing flashes. Tap anywhere to skip. Fades only with Reduce Motion.
struct IntroOverlay: View {
    let onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var lit = false
    @State private var named = false
    @State private var finished = false

    var body: some View {
        ZStack {
            Color("LaunchBackground").ignoresSafeArea()
            VStack(spacing: Space.x8) {
                SigningInstrument(state: lit ? .finished : InstrumentState(), icon: UIImage(named: "IconPreview-Default"), name: "CertSigner", size: 260)
                    .opacity(shown ? 1 : 0)
                    .accessibilityHidden(true)
                VStack(spacing: Space.x2) {
                    Text("CertSigner").prismText(.title).foregroundStyle(Prism.ink)
                    Text("Signs apps on your iPhone.").prismText(.body).foregroundStyle(Prism.ink2)
                }
                .opacity(named ? 1 : 0)
            }
            .padding(.horizontal, Space.x6)
        }
        .overlay(alignment: .topTrailing) {
            Button("Skip") { finish() }
                .prismText(.button)
                .foregroundStyle(Prism.ink2)
                .frame(minWidth: 60, minHeight: 44)
                .padding(.horizontal, Space.x2)
        }
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Skip intro") { finish() }
        .task {
            withAnimation(PrismMotion.animation(.appearance, reduceMotion: reduceMotion)) { shown = true }
            try? await Task.sleep(nanoseconds: 260_000_000)
            lit = true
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
