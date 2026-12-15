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
    /// Files it was opened with are in place before anything moves; animated, the rows would fly in
    /// from a collapsed page while the sheet rises.
    @State private var opened = false
    @FocusState private var focused: Field?

    private var canImport: Bool {
        p12 != nil && profileFile != nil && !nickname.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// A failed import whose message is about the password marks the password field.
    private var passwordInvalid: Bool {
        errorMessage?.localizedCaseInsensitiveContains("password") == true
    }

    /// What the empty place says: the next thing it needs.
    private var slot: (title: String, symbol: String, tone: Color) {
        if passwordInvalid { return ("Still locked", "key", Prism.bad) }
        if p12 == nil { return ("Start with the .p12 file", "doc.badge.plus", Prism.ink) }
        if profileFile == nil { return ("Now its profile", "doc.badge.plus", Prism.ink) }
        return ("Unlock it with its password", "key", Prism.ink)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CertificateSlot(title: slot.title, systemImage: slot.symbol, tone: slot.tone)
                        .prismEdge()
                        .onTapGesture {
                            if p12 == nil { openPicker(.p12) } else if profileFile == nil { openPicker(.profile) } else { focused = .password }
                        }
                        .accessibilityHidden(true)
                    PrismGroup {
                        fileRow("Certificate", name: p12?.name, detail: p12.map { Int64($0.data.count).byteString }, kind: .p12)
                        fileRow("Profile", name: profileFile?.name, detail: profileDetail, kind: .profile)
                    }
                    .padding(.top, Space.x5)
                    label("Name").padding(.top, Space.x6)
                    TextField("Personal Development", text: $nickname)
                        .focused($focused, equals: .nickname)
                        .submitLabel(.next)
                        .onSubmit { focused = .password }
                        .prismField(focused: focused == .nickname)
                        .prismEdge()
                        .accessibilityLabel("Name")
                    label("Password").padding(.top, Space.x5)
                    passwordField
                    note.padding(.top, 10)
                }
                .padding(.horizontal, Prism.Metrics.margin)
                .padding(.top, Space.x2)
                .padding(.bottom, Space.x6)
                .animation(opened ? PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion) : nil, value: errorMessage)
                .animation(opened ? PrismMotion.animation(.selection, reduceMotion: reduceMotion) : nil, value: slot.title)
            }
            .background(PrismGround())
            .prismBottomBar(on: Prism.groundFoot) {
                PrimaryButton(title: errorMessage == nil ? "Import Certificate" : "Try Again", isLoading: isImporting) {
                    Task { await runImport() }
                }
                .disabled(!canImport)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Import Certificate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Cancel")
                    .disabled(isImporting)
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
        .prismBars()
        .interactiveDismissDisabled(isImporting)
        .onAppear { consumeIncoming() }
        .task {
            try? await Task.sleep(for: .milliseconds(100))
            opened = true
        }
        .onChange(of: importer.pendingCertificateFiles.count) { _, _ in consumeIncoming() }
        .onChange(of: password) { _, _ in if passwordInvalid { errorMessage = nil } }
    }

    private func label(_ title: String) -> some View {
        Text(title).prismText(.section).foregroundStyle(Prism.ink).padding(.bottom, Space.x2).accessibilityHidden(true)
    }

    private func fileRow(_ title: String, name: String?, detail: String?, kind: PickTarget) -> some View {
        Button {
            openPicker(kind)
        } label: {
            PrismRow(title, detail: name == nil ? nil : detail) {
                PrismValue(text: name ?? "Choose", opens: true)
            }
        }
        .buttonStyle(RowPressStyle())
        .accessibilityLabel("\(title), \(name ?? "not chosen")")
        .accessibilityHint("Opens Files")
    }

    private var passwordField: some View {
        HStack(spacing: Space.x3) {
            Image(systemName: "key").foregroundStyle(Prism.ink2).accessibilityHidden(true)
            Group {
                if revealPassword {
                    TextField("Password", text: $password)
                } else {
                    SecureField("Password", text: $password)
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
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(revealPassword ? "Hide password" : "Show password")
            .padding(.trailing, -Space.x3)
        }
        .prismField(focused: focused == .password, invalid: passwordInvalid)
        .prismEdge()
        .refusal(passwordInvalid ? shakes : 0)
    }

    @ViewBuilder
    private var note: some View {
        if let errorMessage {
            VStack(alignment: .leading, spacing: Space.x1) {
                PrismNote(text: errorMessage)
                if passwordInvalid {
                    Text("It\u{2019}s the one chosen when the file was exported. Capitals count.")
                        .prismText(.detail)
                        .foregroundStyle(Prism.ink2)
                }
            }
            .transition(.opacity)
        } else {
            Text("Checked on this iPhone, then kept in its Keychain. Leave it empty if the .p12 has none.")
                .prismText(.detail)
                .foregroundStyle(Prism.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .transition(.opacity)
        }
    }

    private var profileDetail: String? {
        guard let profilePreview else { return nil }
        var parts = [profilePreview.type.rawValue]
        parts.append(profilePreview.provisionsAllDevices ? "every device"
                     : "\(profilePreview.devices.count) \(profilePreview.devices.count == 1 ? "device" : "devices")")
        if let expiry = profilePreview.expirationDate {
            let days = Int(ceil(expiry.timeIntervalSinceNow / 86_400))
            parts.append(days < 0 ? "expired" : "\(days) \(days == 1 ? "day" : "days") left")
        }
        return parts.joined(separator: ", ")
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
        shakes += 1
    }
}
