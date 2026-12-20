import SwiftUI

/// How the app looks: light or dark, the accent, how the certificate takes the light, the icon.
struct AppearanceView: View {
    @AppStorage(SettingsKeys.appearance) private var appearance: AppearanceOption = .system
    @AppStorage(SettingsKeys.accent) private var accent = Accent.defaultID
    @AppStorage(SettingsKeys.backgroundAnimation) private var lightMoves = true
    @AppStorage(SettingsKeys.glowIntensityLight) private var lightLevel: GlowLevel = .normal
    @AppStorage(SettingsKeys.glowIntensityDark) private var darkLevel: GlowLevel = .normal
    @EnvironmentObject private var certificates: CertificateStore
    @ObservedObject private var icons = AppIconStore.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        PrismScreen("Appearance", style: .inline) {
            VStack(alignment: .leading, spacing: 26) {
                LightStage(certificate: certificates.active ?? certificates.certificates.first)
                VStack(alignment: .leading, spacing: 0) {
                    PrismGroupTitle("Theme", note: appearance.title)
                    SlidingSegmentedControl(selection: $appearance, options: AppearanceOption.allCases.map { .init(value: $0, title: $0.title) },
                                            accessibilityTitle: "Theme", height: 112) { AnyView(AppearanceMiniature(option: $0)) }
                }
                AccentPicker(selection: $accent)
                PrismGroup("Lighting") {
                    Toggle(isOn: $lightMoves) {
                        SettingLabel("Follows iPhone movement", "Off with Reduce Motion, in Low Power Mode and when the iPhone is warm")
                    }
                    .frame(minHeight: 66)
                    // Stored per appearance: this edits the one on screen.
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Strength").prismText(.row).foregroundStyle(Prism.ink)
                            Spacer(minLength: Space.x3)
                            Text(scheme == .dark ? "Saved for Dark" : "Saved for Light").prismText(.caption).foregroundStyle(Prism.ink2)
                        }
                        SlidingSegmentedControl(selection: scheme == .dark ? $darkLevel : $lightLevel,
                                                options: GlowLevel.allCases.map { .init(value: $0, title: $0.title) },
                                                accessibilityTitle: "Lighting strength")
                    }
                    .padding(.vertical, 14)
                }
                PrismGroup {
                    NavigationLink { AppIconView.Picker() } label: {
                        PrismRow("App Icon", value: AppIconView.Picker.title(for: icons.selected), opens: true)
                    }
                    .buttonStyle(RowPressStyle())
                }
            }
            .padding(.top, Space.x2)
        }
        .onAppear { icons.sync() }
    }
}

/// The text of a row whose other half is a switch or a choice.
struct SettingLabel: View {
    let title: String
    var detail: String?

    init(_ title: String, _ detail: String? = nil) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).prismText(.row).foregroundStyle(Prism.ink)
            if let detail {
                Text(detail).prismText(.rowDetail).foregroundStyle(Prism.ink2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, detail == nil ? 0 : Space.x2)
    }
}

// MARK: - The light

/// The certificate under a lamp that can be moved around it. Let go, and the lamp swings back to where the
/// light really stands.
private struct LightStage: View {
    let certificate: Certificate?
    @State private var angle = Self.rest
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var width: CGFloat = 350

    static let rest = -115.0
    private static let height: CGFloat = 330

    private var track: CGSize { CGSize(width: min(372, width - 56), height: 256) }

    var body: some View {
        let cardWidth = max(0, min(280, width - 60)), shape = RoundedRectangle(cornerRadius: Prism.Radius.tile, style: .continuous)
        LampFrames(angle: angle) { angle in
            let spot = Self.place(angle, on: track)
            ZStack {
                Ellipse().strokeBorder(Prism.line, lineWidth: 1).frame(width: track.width, height: track.height)
                PrismCertificateCard(face: certificate.map { CertificateFace($0) } ?? .sample, light: Self.light(angle))
                    .frame(width: cardWidth)
                    .dynamicTypeSize(.large)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                lamp.offset(x: spot.x, y: spot.y)
            }
            .offset(y: -5)
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
        }
        .overlay(alignment: .bottom) {
            Text(certificate == nil ? "An example card. Yours appears here once you add one" : "Drag the light to preview the reflections")
                .prismText(.caption).foregroundStyle(Prism.ink2).multilineTextAlignment(.center).padding(.horizontal, Space.x4).padding(.bottom, 12)
        }
        .clipShape(shape)
        .prismTile(fill: scheme == .dark ? Prism.recess : Prism.tile)
        .coordinateSpace(.named("stage"))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var lamp: some View {
        Circle()
            .fill(RadialGradient(stops: [.init(color: .white, location: 0.33), .init(color: Prism.rgb(0xFFF6DF), location: 0.42), .init(color: Prism.rgb(0xF2E3BE), location: 1)],
                                 center: .center, startRadius: 0, endRadius: 12))
            .overlay(Circle().strokeBorder(scheme == .dark ? Color.white.opacity(0.5) : Prism.ink, lineWidth: 1.5).padding(-1.5))
            .shadow(color: scheme == .dark ? Prism.rgb(0xFFF8E1).opacity(0.45) : .black.opacity(0.25), radius: scheme == .dark ? 11 : 3, y: scheme == .dark ? 0 : 2)
            .frame(width: 24, height: 24)
            .background { if scheme == .dark { Circle().fill(Prism.rgb(0xFFF8E1).opacity(0.4)).frame(width: 38, height: 38).blur(radius: 11) } }
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("stage"))
                    .onChanged { value in
                        let dx = (value.location.x - width / 2) / max(1, track.width / 2), dy = (value.location.y - Self.height / 2 + 5) / (track.height / 2)
                        guard hypot(dx, dy) > 0.1 else { return }
                        angle = Self.nearest(atan2(dy, dx) * 180 / .pi, to: angle)
                    }
                    .onEnded { _ in back() }
            )
            .accessibilityElement()
            .accessibilityLabel("Light position")
            .accessibilityValue(Self.name(angle))
            .accessibilityAdjustableAction { direction in
                withAnimation(PrismMotion.animation(.elevation, reduceMotion: reduceMotion)) { angle += direction == .increment ? 45 : -45 }
            }
    }

    private func back() {
        Haptics.impact(.light)
        // The short way round.
        let end = Self.nearest(Self.rest, to: angle)
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .interpolatingSpring(stiffness: 110, damping: 17.2)) { angle = end }
    }

    static func place(_ angle: Double, on track: CGSize) -> CGPoint {
        let a = angle * .pi / 180
        return CGPoint(x: track.width / 2 * cos(a), y: track.height / 2 * sin(a))
    }

    static func light(_ angle: Double) -> CGPoint {
        let a = angle * .pi / 180
        return CGPoint(x: cos(a) * 0.8, y: -sin(a) * 0.8)
    }

    /// The same direction, as few turns away as it can be.
    static func nearest(_ angle: Double, to other: Double) -> Double { angle + ((other - angle) / 360).rounded() * 360 }

    static func name(_ angle: Double) -> String {
        let names = ["Right", "Lower right", "Below", "Lower left", "Left", "Upper left", "Above", "Upper right"]
        let turn = (angle / 45).rounded().truncatingRemainder(dividingBy: 8)
        return names[Int(turn < 0 ? turn + 8 : turn) % 8]
    }
}

/// Draws its content at every angle on the way, so the lamp and what it lights stay together.
private struct LampFrames<Content: View>: View, Animatable {
    var angle: Double
    @ViewBuilder let content: (Double) -> Content

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    var body: some View { content(angle) }
}

// MARK: - Light, dark, system

/// The app the size of a stamp: its ground, a certificate and one line in the accent.
private struct AppearanceMiniature: View {
    let option: AppearanceOption
    @Environment(\.prismAccent) private var accent

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        HStack(spacing: 0) {
            switch option {
            case .light: Prism.rgb(0xECECE8)
            case .dark: Prism.rgb(0x08090A)
            case .system: Prism.rgb(0xECECE8); Prism.rgb(0x08090A)
            }
        }
        .overlay(alignment: .top) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Prism.rgb(option == .dark ? 0x232529 : 0x17181A))
                .overlay(alignment: .trailing) {
                    Circle().fill(Prism.rgb(option == .dark ? 0xA7ABB0 : 0x8D9196)).frame(width: 10, height: 10)
                        .overlay(Circle().strokeBorder(Prism.rgb(option == .dark ? 0x5C6065 : 0x4C5055), lineWidth: 1.5).padding(-2))
                        .padding(.trailing, 8)
                }
                .frame(height: 25)
                .shadow(color: .black.opacity(0.25), radius: 2, y: 2)
                .padding(.horizontal, 9)
                .padding(.top, 9)
        }
        .overlay(alignment: .bottomLeading) { Capsule().fill(accent.fill).frame(width: 30, height: 3).padding(9) }
        .frame(width: 72, height: 54)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.gray.opacity(0.4), lineWidth: 0.75))
        .accessibilityHidden(true)
    }
}

// MARK: - Accent

/// One accent, as it was mixed: a blend shows its colours beside each other, not run together.
struct AccentChip: View {
    let accent: Accent
    let isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func stops(_ accent: Accent) -> [Gradient.Stop] {
        let count = Double(max(1, accent.colors.count))
        return accent.colors.enumerated().flatMap { index, color in
            [Gradient.Stop(color: color, location: Double(index) / count), Gradient.Stop(color: color, location: Double(index + 1) / count)]
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        shape
            .fill(LinearGradient(stops: Self.stops(accent), startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay { shape.fill(LinearGradient(stops: [.init(color: .white.opacity(0.34), location: 0), .init(color: .white.opacity(0), location: 0.42), .init(color: .black.opacity(0.2), location: 1)], startPoint: .top, endPoint: .bottom)) }
            .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .black.opacity(0.25)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75) }
            .shadow(color: .black.opacity(isOn ? 0.3 : 0.2), radius: isOn ? 5 : 1, y: isOn ? 4 : 1)
            .overlay { RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Prism.ink, lineWidth: 1.75).padding(-4).opacity(isOn ? 1 : 0) }
            .frame(height: 44)
            .offset(y: isOn && !reduceMotion ? -3 : 0)
            .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: isOn)
    }
}

/// Every accent at once, Solid or Blended. Blended ends with the user's own blends and "+".
struct AccentPicker: View {
    @Binding var selection: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var library = AccentLibrary.shared
    @State private var group: Accent.Group
    @State private var showCustom = false

    init(selection: Binding<String>) {
        _selection = selection
        _group = State(initialValue: Accent.resolve(id: selection.wrappedValue).group)
    }

    private var current: Accent { Accent.resolve(id: selection) }
    private var visible: [Accent] { group == .solid ? Accent.solids : Accent.blends + library.customs }

    var body: some View {
        PrismGroup("Accent", note: current.name, footer: library.customs.isEmpty || group == .solid ? nil : "Hold one of your own to delete it.") {
            VStack(alignment: .leading, spacing: 16) {
                SlidingSegmentedControl(selection: $group, options: [.init(value: .solid, title: "Solid"), .init(value: .blended, title: "Blended", count: Accent.blends.count + library.customs.count)],
                                        accessibilityTitle: "Accent type")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: group == .solid ? 5 : 4), spacing: 9) {
                    ForEach(visible) { chip($0) }
                    if group == .blended { addButton }
                }
                .id(group)
                .transition(.opacity)
                preview
            }
            .padding(.vertical, Space.x4)
        }
        .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: group)
        .sheet(isPresented: $showCustom) {
            CustomBlendSheet { name, hex in select(library.add(name: name, hex: hex).id) }.sheetChrome()
        }
    }

    /// What it does in the app, in the colours the app really uses.
    private var preview: some View {
        HStack(spacing: 14) {
            Text(current.group == .blended ? "Lights use one colour between these, adjusted to stay readable" : "Marks today and what is on")
                .prismText(.caption).foregroundStyle(Prism.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("Today").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(current.onFill)
                .padding(.horizontal, Space.x2).frame(height: 20).background(current.fill, in: Capsule())
                .fixedSize()
            Toggle("", isOn: .constant(true)).labelsHidden().allowsHitTesting(false)
        }
        .padding(.top, 14)
        .overlay(alignment: .top) { PrismHairline() }
        .environment(\.prismAccent, current)
        .accessibilityHidden(true)
    }

    private func select(_ id: String) {
        guard id != selection else { return }
        Haptics.selection()
        selection = id
    }

    @ViewBuilder
    private func chip(_ option: Accent) -> some View {
        let selected = selection == option.id
        let button = Button { select(option.id) } label: {
            AccentChip(accent: option, isOn: selected).contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle(scale: 0.94))
        .accessibilityLabel(option.name)
        .accessibilityAddTraits(selected ? .isSelected : [])

        if option.isCustom {
            button.contextMenu {
                Button(role: .destructive) {
                    if selection == option.id { select(Accent.defaultID) }
                    withAnimation(PrismMotion.animation(.listEdit, reduceMotion: reduceMotion)) { library.delete(option.id) }
                } label: {
                    Label("Delete \(option.name)", systemImage: "trash")
                }
            }
        } else {
            button
        }
    }

    private var addButton: some View {
        Button {
            showCustom = true
        } label: {
            Image(systemName: "plus")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Prism.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .prismRecess(radius: 11)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle(scale: 0.94))
        .accessibilityLabel("Make your own blend")
    }
}

/// Two colours, what they do in the app, a name.
struct CustomBlendSheet: View {
    let onSave: (_ name: String, _ hex: [String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var first = Color(red: 0.18, green: 0.44, blue: 0.86)
    @State private var second = Color(red: 0.12, green: 0.54, blue: 0.55)
    @State private var name = ""

    private var hex: [String] {
        let traits = UITraitCollection(userInterfaceStyle: .light)
        return [RGBA(first, traits: traits).hex, RGBA(second, traits: traits).hex]
    }

    var body: some View {
        // Exactly what the app will use, after the contrast correction.
        let accent = Accent(id: "preview", name: name, hex: hex)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x6) {
                    HStack(spacing: Space.x4) {
                        AccentChip(accent: accent, isOn: false).frame(width: 72)
                        VStack(alignment: .leading, spacing: 10) {
                            ProgressBar(progress: 0.64, color: accent.fill)
                            Text("What can be tapped, and what is on").prismText(.detail).fontWeight(.medium).foregroundStyle(accent.text)
                        }
                        Toggle("", isOn: .constant(true)).labelsHidden().allowsHitTesting(false)
                    }
                    .padding(Prism.Metrics.inset)
                    .prismTile()
                    .environment(\.prismAccent, accent)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Preview")
                    PrismGroup {
                        ColorPicker(selection: $first, supportsOpacity: false) { SettingLabel("From") }.frame(minHeight: 56)
                        ColorPicker(selection: $second, supportsOpacity: false) { SettingLabel("To") }.frame(minHeight: 56)
                    }
                    PrismFieldBlock("Name") { PrismTextField(placeholder: "My Blend", text: $name) }
                }
                .padding(.horizontal, Prism.Metrics.margin)
                .padding(.vertical, Space.x3)
            }
            .scrollDismissesKeyboard(.interactively)
            .prismBottomBar {
                Button("Save Blend") {
                    onSave(name, hex)
                    dismiss()
                }
                .buttonStyle(.app(.primary))
            }
            .navigationTitle("Your Own Blend")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .prismBars()
        .prismSheetSurface()
        .presentationDetents([.medium, .large])
    }
}

// MARK: - App icon

extension AppIconView {
    /// The icons the app ships with (asset catalogue, see project.yml).
    struct Picker: View {
        private struct Option: Identifiable {
            let title: String
            /// `nil` is the main icon.
            let iconName: String?
            let preview: String
            var id: String { preview }
        }

        private static let options = [
            Option(title: "Ocean", iconName: nil, preview: "IconPreview-Default"),
            Option(title: "Sunset", iconName: "AppIcon-Sunset", preview: "IconPreview-Sunset"),
            Option(title: "Mint", iconName: "AppIcon-Mint", preview: "IconPreview-Mint"),
            Option(title: "Midnight", iconName: "AppIcon-Midnight", preview: "IconPreview-Midnight")
        ]

        static func title(for iconName: String?) -> String { (options.first { $0.iconName == iconName } ?? options[0]).title }

        @EnvironmentObject private var toasts: ToastCenter
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @ObservedObject private var icons = AppIconStore.shared
        private let side: CGFloat = 112

        var body: some View {
            PrismScreen("App Icon", style: .inline) {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 30) {
                    ForEach(Self.options) { option in
                        let selected = icons.selected == option.iconName
                        let shape = RoundedRectangle(cornerRadius: side * 0.225, style: .continuous)
                        Button {
                            select(option)
                        } label: {
                            VStack(spacing: Space.x4) {
                                Image(option.preview)
                                    .resizable()
                                    .frame(width: side, height: side)
                                    .clipShape(shape)
                                    .shadow(color: .black.opacity(0.22), radius: 7, y: 5)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: side * 0.225 + 6, style: .continuous)
                                            .strokeBorder(Prism.ink, lineWidth: 1.75)
                                            .padding(-6)
                                            .opacity(selected ? 1 : 0)
                                    }
                                Text(option.title)
                                    .prismText(.detail)
                                    .fontWeight(selected ? .semibold : .regular)
                                    .foregroundStyle(selected ? Prism.ink : Prism.ink2)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableButtonStyle(scale: 0.96))
                        .accessibilityLabel("\(option.title) icon")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.top, Space.x6)
            }
            .onAppear { icons.sync() }
        }

        private func select(_ option: Option) {
            guard icons.selected != option.iconName else { return }
            guard icons.supportsAlternateIcons else {
                toasts.show("This copy of CertSigner can\u{2019}t change its icon.", kind: .warning)
                return
            }
            icons.select(option.iconName, animation: PrismMotion.animation(.selection, reduceMotion: reduceMotion)) { message in
                toasts.show("Couldn\u{2019}t change the icon. \(message)", kind: .error)
            }
        }
    }
}
