import SwiftUI

extension Color {
    static func prismSample(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 255) / 255,
              green: Double((hex >> 8) & 255) / 255,
              blue: Double(hex & 255) / 255)
    }
}

struct FixtureAppIcon: View {
    let size: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
        ZStack {
            if reduceTransparency {
                shape.fill(Color.prismSample(0x1748A8))
            } else {
                shape.fill(.linearGradient(colors: [.prismSample(0x6EC4FF), .prismSample(0x1763DE), .prismSample(0x153789)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing))
                shape.strokeBorder(Color.white.opacity(0.18))
            }
            Image(systemName: "water.waves")
                .font(.system(size: size * 0.47, weight: .medium))
                .foregroundStyle(Color.white)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

@MainActor
struct SigningFixtureView: View {
    @ObservedObject var session: SigningMotionSession
    @ObservedObject var driver: SigningFixtureDriver
    var context: MotionContext
    let close: () -> Void
    @State private var fixture = SigningFixture.standard
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @ScaledMetric(relativeTo: .title2) private var iconSize: CGFloat = 104

    private var phase: SigningPresentation.Phase { session.snapshot.presentation.phase }

    private var title: String {
        if case .succeeded = phase { return "Tidepool is signed" }
        return "Tidepool"
    }

    private var status: String {
        guard driver.hasStarted else { return "Choose a fixture to start the simulation." }
        switch phase {
        case .inProgress(.preparing): return "Preparing the app"
        case .inProgress(.signing): return "Signing app and extensions"
        case .inProgress(.packaging): return "Packaging the signed IPA"
        case .waiting: return "Waiting for the simulated signer"
        case let .failed(_, message): return message
        case .cancelled: return "Simulation cancelled"
        case .succeeded: return "Signed fixture ready to install"
        }
    }

    private let spectrum: [Color] = [
        0xFF7C98, 0xFFC071, 0xF6DE6A, 0x6FDCA6, 0x5CCBF6, 0x7887FF, 0xB497FF, 0xFF7C98
    ].map(Color.prismSample)

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Text("SIMULATED DATA").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                PrismSigningInstrument(
                    session: session, context: context, spectrum: spectrum, title: title, status: status,
                    appIcon: FixtureAppIcon(size: min(iconSize, 120)),
                    opticalWell: well
                )
                .padding(.top, 2)
                steps
                fixtureActions
            }
            .padding(16)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
        }
        .background(ground)
        .navigationTitle("Signing")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Hide", action: close) }
            if !phase.isTerminal {
                ToolbarItem(placement: .primaryAction) {
                    Button("Cancel", role: .cancel) { driver.cancel() }
                }
            }
        }
    }

    @ViewBuilder private var ground: some View {
        let base: Color = scheme == .dark ? .prismSample(0x0B0D13) : .prismSample(0xF4F5FA)
        if solid { base.ignoresSafeArea() }
        else {
            base.overlay(alignment: .top) {
                RadialGradient(colors: [.indigo.opacity(scheme == .dark ? 0.25 : 0.13), .clear],
                               center: .topTrailing, startRadius: 5, endRadius: 375)
            }
            .ignoresSafeArea()
        }
    }

    @ViewBuilder private var well: some View {
        if solid {
            Circle().fill(Color(uiColor: .secondarySystemBackground))
        } else {
            Circle()
                .fill(LinearGradient(colors: [
                    Color(uiColor: .systemBackground).opacity(0.66), .indigo.opacity(0.17), .cyan.opacity(0.15)
                ], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.12)))
        }
    }

    private var steps: some View {
        VStack(spacing: 0) {
            stageRow("Prepared the app", stage: .preparing)
            Divider().padding(.leading, 46)
            stageRow("Signing", stage: .signing)
            Divider().padding(.leading, 46)
            stageRow("Packaging", stage: .packaging)
            Divider().padding(.leading, 46)
            HStack {
                Image(systemName: driver.install == .confirmed ? "checkmark.circle" : "circle")
                Text("Install").fontWeight(.semibold)
                Spacer()
                if driver.install == .confirmed { Text("Confirmed").foregroundStyle(.secondary) }
            }
            .padding(13)
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
    }

    private func stageRow(_ label: String, stage: SigningPresentation.Stage) -> some View {
        let finished = phase.stage.rawValue > stage.rawValue || didSign
        let current = phase.stage == stage
        let image = finished ? "checkmark.circle" : current && !phase.isTerminal ? "circle.dotted" : "circle"
        return HStack {
            Image(systemName: image).foregroundStyle(finished ? Color.green : Color.secondary)
            Text(label).fontWeight(.semibold)
            Spacer()
            if finished { Text("Done").foregroundStyle(.secondary) }
        }
        .padding(13)
        .accessibilityElement(children: .combine)
    }

    private var didSign: Bool {
        if case .succeeded = phase { return true }
        return false
    }

    private var fixtureActions: some View {
        VStack(alignment: .leading, spacing: 12) {
            if didSign {
                Text(driver.install.status).font(.footnote).foregroundStyle(.secondary)
                if driver.install != .confirmed {
                    Button(driver.install.nextAction) { driver.advanceInstall() }
                        .buttonStyle(.borderedProminent)
                }
            }
            Picker("Signing fixture", selection: $fixture) {
                ForEach(SigningFixture.allCases) { Text($0.rawValue).tag($0) }
            }
            .disabled(!phase.isTerminal)
            Button(driver.hasStarted ? "Run another attempt" : "Run simulation") { driver.start(fixture) }
                .buttonStyle(.bordered)
                .disabled(!phase.isTerminal)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
