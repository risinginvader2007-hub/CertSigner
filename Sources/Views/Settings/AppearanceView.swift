import SwiftUI

/// How the app looks: light or dark, the accent, how the materials take the light, the icon.
struct AppearanceView: View {
    @AppStorage(SettingsKeys.appearance) private var appearance: AppearanceOption = .system
    @AppStorage(SettingsKeys.accent) private var accent = Accent.defaultID
    @AppStorage(SettingsKeys.backgroundAnimation) private var lightMoves = true
    @AppStorage(SettingsKeys.glowIntensityLight) private var lightLevel: GlowLevel = .normal
    @AppStorage(SettingsKeys.glowIntensityDark) private var darkLevel: GlowLevel = .normal
    @ObservedObject private var icons = AppIconStore.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        PrismScreen("Appearance", style: .inline) {
            VStack(alignment: .leading, spacing: 30) {
                AppearancePicker(selection: $appearance)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Accent").prismText(.group).foregroundStyle(Prism.ink2).accessibilityAddTraits(.isHeader)
                    AccentPicker(selection: $accent)
                }
                PrismGroup("Material") {
                    Toggle(isOn: $lightMoves) {
                        SettingLabel("Motion-responsive lighting", "Reflections on the certificate follow the movement of your iPhone")
                    }
                    .frame(minHeight: 58)
                    // Stored per appearance: this edits the one on screen.
                    AdaptiveRow(spacing: Space.x3, alignment: .center) {
                        SettingLabel("Light", scheme == .dark ? "While the app is dark" : "While the app is light")
                        Spacer(minLength: 0)
                        SlidingSegmentedControl(selection: scheme == .dark ? $darkLevel : $lightLevel,
                                                options: GlowLevel.allCases.map { .init(value: $0, title: $0.title) },
                                                accessibilityTitle: "How strong the light is")
                            .frame(maxWidth: 206, alignment: .leading)
                    }
                    .frame(minHeight: 58)
                    NavigationLink { AppIconView.Picker() } label: {
                        PrismRow("App icon", value: AppIconView.Picker.title(for: icons.selected), opens: true)
                    }
                    .buttonStyle(RowPressStyle())
                }
            }
            .padding(.top, Space.x5)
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
        VStack(alignment: .leading, spacing: Space.hair) {
            Text(title).prismText(.body).foregroundStyle(Prism.ink)
            if let detail {
                Text(detail).prismText(.rowDetail).foregroundStyle(Prism.ink2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, detail == nil ? 0 : Space.x2)
    }
}

// MARK: - Light, dark, system

/// Three small pages in the real materials. The choice is the picture, not a word for it.
private struct AppearancePicker: View {
    @Binding var selection: AppearanceOption
    @Environment(\.prismAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Space.x3) {
            ForEach(AppearanceOption.allCases) { option in
                let selected = selection == option
                let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
                Button {
                    guard !selected else { return }
                    Haptics.selection()
                    selection = option
                } label: {
                    VStack(spacing: 10) {
                        preview(option)
                            .frame(height: 194)
                            .clipShape(shape)
                            .overlay(shape.strokeBorder(Prism.line, lineWidth: 0.5))
                            .overlay {
                                RoundedRectangle(cornerRadius: 25.5, style: .continuous)
                                    .strokeBorder(accent.fill, lineWidth: 2.5)
                                    .padding(-5.5)
                                    .opacity(selected ? 1 : 0)
                                    .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: selected)
                            }
                        Text(option.title)
                            .prismText(.detail)
                            .fontWeight(selected ? .semibold : .regular)
                            .foregroundStyle(selected ? Prism.ink : Prism.ink2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableButtonStyle(scale: 0.97))
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    @ViewBuilder
    private func preview(_ option: AppearanceOption) -> some View {
        switch option {
        case .light: AppearanceMiniature().environment(\.colorScheme, .light)
        case .dark: AppearanceMiniature().environment(\.colorScheme, .dark)
        case .system:
            AppearanceMiniature().environment(\.colorScheme, .light)
                .overlay { AppearanceMiniature().environment(\.colorScheme, .dark).clipShape(LowerRight()) }
        }
    }

    private struct LowerRight: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                path.closeSubpath()
            }
        }
    }
}

/// The app's first page, the size of a stamp: its ground, a certificate, one key and two rows.
private struct AppearanceMiniature: View {
    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width - 20
            VStack(alignment: .leading, spacing: 9) {
                CertificateChip(face: .sample, width: width)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(LinearGradient(colors: [Prism.keyTop, Prism.keyBottom], startPoint: .top, endPoint: .bottom))
                    .frame(height: 17)
                Capsule().fill(Prism.ink.opacity(0.22)).frame(width: width * 0.8, height: 5).padding(.top, 3)
                Capsule().fill(Prism.ink.opacity(0.22)).frame(width: width * 0.55, height: 5)
            }
            .padding(.horizontal, 10)
            .padding(.top, 26)
        }
        .background(PrismGround())
        .accessibilityHidden(true)
    }
}

// MARK: - Accent

/// Swatches, Solid or Blended. Blended ends with the user's own blends and "+".
struct AccentPicker: View {
    @Binding var selection: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.prismAccent) private var accent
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
        VStack(alignment: .leading, spacing: Space.x3) {
            SlidingSegmentedControl(selection: $group, options: Accent.Group.allCases.map { .init(value: $0, title: $0.title) },
                                    accessibilityTitle: "Accent type")
                .prismEdge()
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(visible) { swatch($0) }
                    if group == .blended { addButton }
                }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .contentMargins(.horizontal, Prism.Metrics.margin - 6, for: .scrollContent)
            .padding(.horizontal, -Prism.Metrics.margin)
            .id(group)
            .transition(.opacity)
            Text(current.isCustom ? "\(current.name). Hold its swatch to delete it." : "\(current.name). Marks progress and what\u{2019}s selected.")
                .prismText(.detail)
                .foregroundStyle(Prism.ink2)
                .contentTransition(.opacity)
        }
        .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: group)
        .animation(PrismMotion.animation(.selection, reduceMotion: reduceMotion), value: selection)
        .sheet(isPresented: $showCustom) {
            CustomBlendSheet { name, hex in select(library.add(name: name, hex: hex).id) }.sheetChrome()
        }
    }

    private func select(_ id: String) {
        guard id != selection else { return }
        Haptics.selection()
        selection = id
    }

    @ViewBuilder
    private func swatch(_ option: Accent) -> some View {
        let selected = selection == option.id
        let button = Button {
            select(option.id)
        } label: {
            Circle()
                .fill(LinearGradient(colors: option.gradient, startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Circle().strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5))
                .frame(width: 30, height: 30)
                .overlay {
                    Circle()
                        .strokeBorder(option.fill, lineWidth: 2.5)
                        .padding(-5.5)
                        .opacity(selected ? 1 : 0)
                        .scaleEffect(selected || reduceMotion ? 1 : 0.85)
                }
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressableButtonStyle(scale: 0.88))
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
                .frame(width: 30, height: 30)
                .background(Circle().fill(Prism.fill))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressableButtonStyle(scale: 0.88))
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
                    VStack(alignment: .leading, spacing: Space.x3) {
                        ProgressBar(progress: 0.64)
                        Text("Progress, and text that can be tapped").prismText(.detail).fontWeight(.medium).foregroundStyle(accent.text)
                    }
                    .environment(\.prismAccent, accent)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Preview")
                    PrismGroup {
                        ColorPicker(selection: $first, supportsOpacity: false) { SettingLabel("From") }.frame(minHeight: 50)
                        ColorPicker(selection: $second, supportsOpacity: false) { SettingLabel("To") }.frame(minHeight: 50)
                    }
                    PrismTextField(placeholder: "Name", text: $name).prismEdge()
                }
                .padding(.horizontal, Space.x6)
                .padding(.vertical, Space.x5)
            }
            .scrollDismissesKeyboard(.interactively)
            .prismBottomBar {
                Button("Save Blend") {
                    onSave(name, hex)
                    dismiss()
                }
                .buttonStyle(.app(.primary))
            }
            .navigationTitle("Your own blend")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Cancel")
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
        @Environment(\.prismAccent) private var accent
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @ObservedObject private var icons = AppIconStore.shared
        private let side: CGFloat = 112

        var body: some View {
            PrismScreen("App icon", style: .inline) {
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
                                            .strokeBorder(accent.fill, lineWidth: 2.5)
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
