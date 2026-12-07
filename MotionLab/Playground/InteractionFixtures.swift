import SwiftUI

@MainActor
struct LabPressFixtures: View {
    enum Action: String, CaseIterable, Identifiable {
        case primary = "Primary", secondary = "Secondary", icon = "Icon"
        case destructive = "Destructive", confirmation = "Confirmation"
        var id: Self { self }

        var glyph: String {
            switch self {
            case .primary: return "signature"
            case .secondary: return "arrow.down"
            case .icon: return "plus"
            case .destructive: return "trash"
            case .confirmation: return "checkmark"
            }
        }
    }

    let haptics: Bool
    @State private var disabled = false
    @State private var loading = false
    @State private var taps = 0
    @State private var requests = 0
    @State private var gate = SubmissionGate(request: UUID())
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        Section("Custom press surface") {
            Toggle("Disable sample actions", isOn: $disabled)
            Toggle("Loading", isOn: $loading)
            ForEach(Action.allCases) { kind in
                Button(role: kind == .destructive ? .destructive : nil) {
                    guard !disabled, !loading else { return }
                    taps += 1
                    if kind == .confirmation {
                        PrismFeedback.confirmation.play(enabled: haptics)
                    }
                } label: {
                    HStack {
                        if loading && kind == .primary {
                            ProgressView()
                            Text("Signing…")
                        } else if kind == .icon {
                            Image(systemName: kind.glyph)
                        } else {
                            Label(kind.rawValue, systemImage: kind.glyph)
                        }
                    }
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: kind == .icon ? 48 : .infinity, minHeight: 46)
                }
                .accessibilityLabel(kind == .icon ? "Sample icon button" : kind.rawValue)
                .buttonStyle(PrismPressStyle(isLoading: loading) { configuration, pose in
                    let capsule = Capsule()
                    let filled = kind == .primary || kind == .confirmation
                    let fill = kind == .destructive ? Color.red.opacity(0.13)
                        : filled ? Color.primary.opacity(0.88) : Color.secondary.opacity(0.13)
                    configuration.label
                        .foregroundStyle(filled ? Color(uiColor: .systemBackground)
                                            : kind == .destructive ? Color.red : Color.primary)
                        .background(fill, in: capsule)
                        .overlay {
                            if !solid {
                                capsule.fill(.white.opacity(pose.isEngaged ? 0.12 : 0.03))
                                    .allowsHitTesting(false)
                            }
                        }
                        .shadow(color: .black.opacity(pose.isEngaged ? 0.05 : 0.12),
                                radius: pose.isEngaged ? 2 : 5, y: pose.isEngaged ? 1 : 3)
                })
                .disabled(disabled || loading)
            }
            Text("Delivered actions: \(taps)").font(.footnote.monospacedDigit())
        }
        Section("One-shot request") {
            Button("Submit sample request") {
                let request = gate.request
                if gate.submit(request: request, isEnabled: !disabled && !loading) {
                    requests += 1
                    PrismFeedback.confirmation.play(enabled: haptics)
                }
            }
            .disabled(disabled || loading || gate.hasSubmitted)
            Button("New request") { gate.startRequest(UUID()) }
            Text("Accepted requests: \(requests)").font(.footnote.monospacedDigit())
        }
    }
}

@MainActor
struct LabControlFixtures: View {
    enum Mode: String, CaseIterable, Hashable {
        case compatibility = "Compatibility", strict = "Strict", profile = "Profile"
    }

    let haptics: Bool
    @State private var native = Mode.compatibility
    @State private var fallback = Mode.compatibility
    @State private var amount = 0.5
    @State private var auto = false
    @State private var enabled = true
    @Namespace private var glassNamespace
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        Section("System interactions") {
            Picker("Native mode", selection: $native) {
                ForEach(Mode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
            }
            .pickerStyle(.segmented)
            Slider(value: $amount, label: { Text("Native slider") })
            Toggle("Native toggle", isOn: $auto)
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                GlassEffectContainer(spacing: 12) {
                    HStack {
                        Button("Glass") { auto.toggle() }.buttonStyle(.glass)
                        Button("Confirm") { auto.toggle() }.buttonStyle(.glassProminent)
                        if auto {
                            Image(systemName: "checkmark")
                                .frame(width: 44, height: 44)
                                .glassEffect(.regular, in: Capsule())
                                .glassEffectID("fixture-confirmation", in: glassNamespace)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            #endif
        }

        Section("Legacy drag and cancellation") {
            PrismSelection(selection: $fallback, options: Mode.allCases,
                           accessibilityTitle: "Fallback mode", title: { $0.rawValue },
                           onCommit: { _ in PrismFeedback.selection.play(enabled: haptics) }) { value, selected in
                Text(value.rawValue)
                    .font(.subheadline.weight(selected ? .semibold : .regular))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 5)
            } lens: { lifted in
                Capsule()
                    .fill(solid ? Color(uiColor: .secondarySystemBackground) : Color.primary.opacity(0.09))
                    .scaleEffect(x: lifted ? 1.026 : 1, y: lifted ? 1.055 : 1)
            }
            .background(Color.primary.opacity(0.035), in: Capsule())
            .disabled(!enabled)
            Toggle("Enable fallback", isOn: $enabled)
            Text("Committed: \(fallback.rawValue)").font(.footnote)
        }
    }
}
