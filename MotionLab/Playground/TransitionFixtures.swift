import SwiftUI

private enum FixtureRoute: Hashable {
    case certificate, app
    static let certificateID = UUID(uuidString: "32F2915D-1326-4AA1-9D59-9C9B26028745")!
    static let appID = UUID(uuidString: "C8B890F5-3D4E-4B74-9B27-4C72EBA9064C")!

    var transition: PrismTransitionID {
        switch self {
        case .certificate: return .certificate(Self.certificateID)
        case .app: return .appIcon(Self.appID)
        }
    }
}

struct LabTransitions: View {
    let showSigning: () -> Void
    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.prismReduceMotionOverride) private var forceReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var solid

    private var zoomEnabled: Bool { !(reduceMotion || forceReduceMotion) }

    var body: some View {
        NavigationStack {
            List {
                Section("Home certificate fixture") {
                    NavigationLink(value: FixtureRoute.certificate) {
                        fixtureCertificate
                            .prismZoomSource(FixtureRoute.certificate.transition, namespace: namespace, enabled: zoomEnabled)
                    }
                    .buttonStyle(.plain)
                }
                Section("Library fixture") {
                    NavigationLink(value: FixtureRoute.app) {
                        HStack(spacing: 12) {
                            FixtureAppIcon(size: 44)
                                .prismZoomSource(FixtureRoute.app.transition, namespace: namespace, enabled: zoomEnabled)
                            Text("Tidepool")
                        }
                    }
                }
            }
            .navigationTitle("Transitions")
            .navigationDestination(for: FixtureRoute.self) { route in
                destination(route)
                    .prismZoomDestination(route.transition, namespace: namespace, enabled: zoomEnabled)
            }
        }
    }

    @ViewBuilder
    private func destination(_ route: FixtureRoute) -> some View {
        switch route {
        case .certificate:
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    fixtureCertificate
                    LabeledContent("Team", value: "ABCDE12345")
                    LabeledContent("Profile", value: "Personal Development")
                    LabeledContent("Expires", value: "July 7, 2027")
                    Text("Fictional certificate").font(.footnote).foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle("Certificate")
        case .app:
            ReviewSwap(id: route.transition, showSigning: showSigning)
                .navigationTitle("Tidepool")
        }
    }

    private var fixtureCertificate: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Active certificate", systemImage: "checkmark.seal").font(.subheadline)
            Text("Personal Development").font(.headline)
            HStack(alignment: .firstTextBaseline) {
                Text("212").font(.largeTitle.weight(.light)).monospacedDigit()
                Text("days left")
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if solid {
                RoundedRectangle(cornerRadius: 25).fill(Color(uiColor: .secondarySystemBackground))
            } else {
                RoundedRectangle(cornerRadius: 25)
                    .fill(LinearGradient(colors: [.indigo.opacity(0.13), .pink.opacity(0.11), .cyan.opacity(0.13)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
    }
}

private struct ReviewSwap: View {
    let id: PrismTransitionID
    let showSigning: () -> Void
    @Namespace private var namespace
    @State private var review = false
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.prismReduceMotionOverride) private var forceReduceMotion

    var body: some View {
        let reduced = systemReduceMotion || forceReduceMotion
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ZStack(alignment: .topLeading) {
                    if review {
                        VStack(alignment: .leading, spacing: 16) {
                            FixtureAppIcon(size: 98)
                                .prismMatchedElement(id, namespace: namespace, enabled: !reduced)
                            Text("Review & Sign").font(.title2.weight(.semibold))
                            LabeledContent("Certificate", value: "Personal Development")
                            Button("Open signing instrument", action: showSigning).buttonStyle(.borderedProminent)
                        }
                        .transition(.opacity)
                    } else {
                        HStack(spacing: 14) {
                            FixtureAppIcon(size: 68)
                                .prismMatchedElement(id, namespace: namespace, enabled: !reduced)
                            VStack(alignment: .leading) {
                                Text("Tidepool").font(.headline)
                                Text("4.2.0 · 38 MB").foregroundStyle(.secondary)
                            }
                        }
                        .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 225, alignment: .topLeading)

                Button(review ? "Return to details" : "Review & Sign") {
                    withAnimation(PrismMotion.animation(.sharedElement, reduceMotion: reduced)) {
                        review.toggle()
                    }
                }
                .buttonStyle(.bordered)
            }
            .padding()
        }
    }
}

private extension View {
    /// For an alternate element inside the same hierarchy. Keep one source at a time.
    @ViewBuilder
    func prismMatchedElement(_ id: PrismTransitionID, namespace: Namespace.ID, enabled: Bool) -> some View {
        if enabled {
            matchedGeometryEffect(id: id, in: namespace)
        } else {
            self
        }
    }
}
