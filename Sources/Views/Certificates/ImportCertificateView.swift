import SwiftUI
import UniformTypeIdentifiers

struct ImportCertificateView: View {
    private enum PickTarget: String {
        case p12, profile

        var allowedExtensions: [String] {
            switch self {
            case .p12: return ["p12", "pfx"]
            case .profile: return ["mobileprovision"]
            }
        }

        var label: String {
            switch self {
            case .p12: return ".p12 certificate"
            case .profile: return ".mobileprovision profile"
            }
        }

        static func forExtension(_ ext: String) -> PickTarget? {
            if PickTarget.p12.allowedExtensions.contains(ext) { return .p12 }
            if PickTarget.profile.allowedExtensions.contains(ext) { return .profile }
            return nil
        }
    }

    private enum Field { case nickname, password }

    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var toasts: ToastCenter
    @EnvironmentObject private var importer: ImportCoordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var nickname = ""
    @State private var password = ""
    @State private var revealPassword = false
    @State private var p12: PickedFile?
    @State private var profileFile: PickedFile?
    @State private var profilePreview: ProvisioningProfile?
    @State private var showPicker = false
    @State private var pendingKind: PickTarget = .p12 // never cleared on dismiss
    @State private var isImporting = false
    @State private var errorMessage: String?
    @State private var shakes = 0
    @FocusState private var focused: Field?
    @State private var importFeedback: PrimaryButton.Feedback?

    private var canImport: Bool {
        p12 != nil && profileFile != nil && !nickname.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// A failed import whose message is about the password marks the password field.
    private var passwordInvalid: Bool {
        errorMessage?.localizedCaseInsensitiveContains("password") == true
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x5) {
                    field("Nickname") {
                        TextField("e.g. Personal Development", text: $nickname)
                            .focused($focused, equals: .nickname)
                            .submitLabel(.next)
                            .onSubmit { focused = .password }
                            .frame(minHeight: 24)
                            .focusGlow(focused == .nickname)
                    }

                    field("Files") {
                        PrismGroup(cornerRadius: 24) {
                            FilePickRow(
                                title: p12?.name ?? "Certificate (.p12)",
                                subtitle: p12.map { "Certificate · \(Int64($0.data.count).byteString)" } ?? "Tap to choose",
                                isDone: p12 != nil
                            ) { openPicker(.p12) }
                            PrismHairline(inset: 68)
                            FilePickRow(
                                title: profileFile?.name ?? "Provisioning profile",
                                subtitle: profileSubtitle,
                                isDone: profilePreview != nil
                            ) { openPicker(.profile) }
                        }
                    }

                    field("Password") {
                        HStack {
                            Group {
                                if revealPassword {
                                    TextField("p12 password", text: $password)
                                } else {
                                    SecureField("p12 password", text: $password)
                                }
                            }
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focused, equals: .password)
                            .submitLabel(.done)

                            Button {
                                revealPassword.toggle()
                                Haptics.selection()
                            } label: {
                                Image(systemName: revealPassword ? "eye.slash" : "eye")
                                    .foregroundStyle(Prism.ink2)
                                    .symbolReplace()
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel(revealPassword ? "Hide password" : "Show password")
                        }
                        .padding(.trailing, -Space.x2)
                        .frame(minHeight: 24)
                        .focusGlow(focused == .password, invalid: passwordInvalid)
                        .shake(passwordInvalid ? shakes : 0)
                        if let errorMessage {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Image(systemName: "xmark").font(.footnote.weight(.bold))
                                Text(errorMessage)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Prism.bad)
                            .padding(.horizontal, Space.x1)
                            .padding(.top, Space.x1)
                            .transition(.move(edge: .top).combined(with: .opacity))
                        }
                    }

                    HStack(alignment: .top, spacing: Space.x3) {
                        Image(systemName: "lock")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Prism.ink2)
                        Text("Saved in this iPhone\u{2019}s Keychain. The password and private key never leave the device. Leave the password empty if the .p12 has none.")
                            .font(Prism.Typeface.footnote)
                            .foregroundStyle(Prism.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, Space.x1)
                    .padding(.top, Space.x2)
                }
                .padding(.horizontal, Prism.Metrics.margin)
                .padding(.vertical, Space.x3)
                .animation(PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion), value: errorMessage)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                PrimaryButton(title: "Import Certificate", isLoading: isImporting, feedback: importFeedback) {
                    Task { await runImport() }
                }
                .disabled(!canImport)
                .shake(passwordInvalid ? 0 : shakes)
                .padding(.horizontal, Prism.Metrics.margin)
                .padding(.top, Space.x2)
                .padding(.bottom, Space.x3)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Import Certificate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .sheet(isPresented: $showPicker) {
                DocumentPicker(
                    contentTypes: [.item],
                    onPick: { url in
                        showPicker = false
                        AppLog.info("Certificate import: [\(pendingKind.rawValue)] delegate: picked \(url.lastPathComponent)")
                        readPicked(url, target: pendingKind)
                    },
                    onCancel: {
                        showPicker = false
                        AppLog.info("Certificate import: [\(pendingKind.rawValue)] delegate: cancelled")
                    }
                )
                .ignoresSafeArea()
            }
            // The sheet covers the root toast overlay, so host toasts here too.
            .modifier(ToastHost(center: toasts))
        }
        .interactiveDismissDisabled(isImporting)
        .onAppear { consumeIncoming() }
        .onChange(of: importer.pendingCertificateFiles.count) { _ in consumeIncoming() }
        .onChange(of: password) { _ in if passwordInvalid { errorMessage = nil } }
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            SectionHeader(title)
            content()
        }
    }

    private var profileSubtitle: String {
        if let profilePreview {
            var parts = [profilePreview.type.rawValue]
            if profilePreview.provisionsAllDevices {
                parts.append("all devices")
            } else {
                parts.append("\(profilePreview.devices.count) device\(profilePreview.devices.count == 1 ? "" : "s")")
            }
            if let expiry = profilePreview.expirationDate {
                let days = Int(ceil(expiry.timeIntervalSinceNow / 86_400))
                parts.append(days < 0 ? "expired" : "\(days) day\(days == 1 ? "" : "s") left")
            }
            return parts.joined(separator: " · ")
        }
        return profileFile?.name ?? "Tap to choose"
    }

    private func openPicker(_ kind: PickTarget) {
        focused = nil
        pendingKind = kind
        AppLog.info("Certificate import: [\(kind.rawValue)] opening picker…")
        showPicker = true
    }

    /// Picker URLs are copies in tmp (asCopy: true), so read directly and clean up.
    private func readPicked(_ url: URL, target: PickTarget) {
        let name = url.lastPathComponent
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let data = try Data(contentsOf: url)
            accept(PickedFile(name: name, data: data), target: target)
        } catch {
            AppLog.info("Certificate import: [\(target.rawValue)] \(name) → read failed: \(error.localizedDescription)")
            fail("Couldn't read \(name): \(error.localizedDescription)")
        }
    }

    /// Files shared into the app via "Open in" / Share → CertSigner.
    private func consumeIncoming() {
        for file in importer.takePendingCertificateFiles() {
            AppLog.info("Certificate import: open-in received \(file.name)")
            guard let target = PickTarget.forExtension(file.pathExtension) else {
                fail("\(file.name) isn't a certificate or profile.")
                continue
            }
            accept(file, target: target)
        }
    }

    private func accept(_ file: PickedFile, target: PickTarget) {
        let ext = file.pathExtension
        guard target.allowedExtensions.contains(ext) else {
            AppLog.info("Certificate import: [\(target.rawValue)] \(file.name) → rejected (extension .\(ext))")
            fail("\(file.name) isn't a \(target.label).")
            return
        }

        errorMessage = nil
        switch target {
        case .p12:
            p12 = file
            AppLog.info("Certificate import: [p12] \(file.name) → OK, \(file.data.count) bytes")
            toasts.show("Certificate file selected", kind: .success)
        case .profile:
            do {
                let parsed = try ProfileParser.parse(data: file.data)
                profileFile = file
                withAnimation(PrismMotion.animation(.selection, reduceMotion: reduceMotion)) { profilePreview = parsed }
                if nickname.isEmpty { nickname = parsed.name }
                AppLog.info("Certificate import: [profile] \(file.name) → OK, \(file.data.count) bytes, \"\(parsed.name)\"")
                toasts.show("Profile loaded: \(parsed.name)", kind: .success)
            } catch {
                profileFile = nil
                profilePreview = nil
                AppLog.info("Certificate import: [profile] \(file.name) → parse failed: \(error.localizedDescription)")
                fail(error.localizedDescription)
            }
        }
    }

    private func runImport() async {
        guard let p12, let profileFile else { return }
        focused = nil
        isImporting = true
        defer { isImporting = false }
        do {
            let result = try await certificates.importCertificate(
                nickname: nickname,
                p12Data: p12.data,
                profileData: profileFile.data,
                password: password
            )
            if let warning = result.warning {
                toasts.show(warning, kind: .warning)
            } else {
                toasts.show("Imported \(result.certificate.displayName)", kind: .success)
            }
            dismiss()
        } catch {
            AppLog.info("Certificate import: import failed: \(error.localizedDescription)")
            fail(error.localizedDescription)
        }
    }

    private func fail(_ message: String) {
        errorMessage = message
        toasts.show(message, kind: .error) // also plays the error haptic
        if !reduceMotion { withAnimation(.linear(duration: 0.45)) { shakes += 1 } }
        importFeedback = .error
        Task {
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            importFeedback = nil
        }
    }
}

/// One picked file (PrismF-ImportCertificate): a pearl document tile, file name, what it is, and a
/// Prism check once read (a chevron while still to choose).
struct FilePickRow: View {
    let title: String
    let subtitle: String
    let isDone: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.x3) {
                PrismSealTile(systemImage: "doc", side: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Prism.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(subtitle)
                        .font(Prism.Typeface.footnote)
                        .foregroundStyle(Prism.ink2)
                        .lineLimit(2)
                }
                Spacer(minLength: Space.x2)
                Group {
                    if isDone {
                        PrismCheck(state: .ok, size: 26)
                            .transition(.scale(scale: 0.5).combined(with: .opacity))
                    } else {
                        PrismChevron()
                    }
                }
                .animation(PrismMotion.animation(.success, reduceMotion: reduceMotion), value: isDone)
            }
            .padding(.horizontal, Space.x4)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityLabel("\(title): \(subtitle)")
        .accessibilityHint(isDone ? "Choose a different file" : "Choose a file")
    }
}
