import SwiftUI
import Combine

@main
struct PrismMotionLabApp: App {
    var body: some Scene { WindowGroup { MotionLabRoot() } }
}

private enum LabTab: Hashable {
    case motion, transitions, search
}

private enum LabAppearance: String, CaseIterable, Identifiable {
    case system = "System", light = "Light", dark = "Dark"
    var id: Self { self }
    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

@MainActor
private struct MotionLabRoot: View {
    @StateObject private var driver = SigningFixtureDriver()
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = LabTab.motion
    @State private var showSigning = false
    @State private var showSheet = false
    @State private var reduceMotion = false
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var haptics = true
    @State private var appearance = LabAppearance.system

    private var context: MotionContext {
        MotionContext(isVisible: showSigning, isSceneActive: scenePhase == .active,
                      reduceMotion: reduceMotion || systemReduceMotion, isLowPower: lowPower)
    }

    var body: some View {
        shell
            .environment(\.prismReduceMotionOverride, reduceMotion)
            .preferredColorScheme(appearance.scheme)
            .sheet(isPresented: $showSigning) {
                NavigationStack {
                    SigningFixtureView(session: driver.session, driver: driver, context: context) {
                        showSigning = false
                    }
                }
            }
            .sheet(isPresented: $showSheet) {
                NavigationStack {
                    Form {
                        Text("Drag between detents or dismiss interactively.")
                        Text("System presentation owns the gesture and material.")
                    }
                    .navigationTitle("Sheet interaction")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showSheet = false }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .onAppear {
                driver.updateContext(context)
                driver.hapticsEnabled = haptics
            }
            .onChange(of: context) { driver.updateContext($0) }
            .onChange(of: haptics) { driver.hapticsEnabled = $0 }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
            .task(id: driver.run?.id) {
                guard let run = driver.run else { return }
                await driver.play(run)
            }
    }

    @ViewBuilder
    private var shell: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            TabView(selection: $tab) {
                Tab("Motion", systemImage: "waveform.path", value: LabTab.motion) { motion }
                Tab("Transitions", systemImage: "square.on.square", value: LabTab.transitions) { transitions }
                Tab(value: LabTab.search, role: .search) { LabSearch() }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
        } else {
            legacyShell
        }
        #else
        legacyShell
        #endif
    }

    private var legacyShell: some View {
        TabView(selection: $tab) {
            motion.tabItem { Label("Motion", systemImage: "waveform.path") }.tag(LabTab.motion)
            transitions.tabItem { Label("Transitions", systemImage: "square.on.square") }.tag(LabTab.transitions)
            LabSearch().tabItem { Label("Search", systemImage: "magnifyingglass") }.tag(LabTab.search)
        }
    }

    private var motion: some View {
        NavigationStack {
            Form {
                Section("Fixture environment") {
                    Picker("Appearance", selection: Binding(get: { appearance }, set: { value in
                        withAnimation(PrismMotion.animation(.appearance, reduceMotion: context.reduceMotion)) {
                            appearance = value
                        }
                    })) {
                        ForEach(LabAppearance.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Reduce Motion in lab", isOn: $reduceMotion)
                    Toggle("Custom haptics", isOn: $haptics)
                    Button("Show signing session") { showSigning = true }
                    Button("Show system detents") { showSheet = true }
                }
                LabPressFixtures(haptics: haptics)
                LabControlFixtures(haptics: haptics)
            }
            .navigationTitle("Prism Motion Lab")
        }
    }

    private var transitions: some View {
        LabTransitions { showSigning = true }
    }
}

struct LabSearch: View {
    @State private var query = ""
    private let samples = ["Tidepool", "Personal Development"]
    var body: some View {
        NavigationStack {
            List(samples.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }, id: \.self) { Text($0) }
                .navigationTitle("Search fixtures")
                .searchable(text: $query)
        }
    }
}
