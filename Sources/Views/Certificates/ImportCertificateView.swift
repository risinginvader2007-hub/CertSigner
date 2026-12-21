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
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var signedApps: SignedAppsStore
    @EnvironmentObject private var queue: SigningQueue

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
    private var slot: (title: String, message: String) {
        p12 == nil ? ("Start with the .p12 file", "Then its provisioning profile.") : ("Now its profile", "The .mobileprovision file that came with it.")
    }

    /// The card as the files make it. The .p12 is locked until its password is tried, so the dates are the profile's.
    private var preview: CertificateFace? {
        guard p12 != nil, let profile = profilePreview else { return nil }
        let name = nickname.trimmingCharacters(in: .whitespaces), expires = profile.expirationDate
        let state: CertificateFace.State = switch CertificateStatus.evaluate(expiration: expires) {
        case .valid: .valid
        case .expiringSoon: .expiring
        case .expired: .expired
        case .unknown: .unknown
        }
        let days = expires.map { max(0, Calendar.current.dateComponents([.day], from: Date(), to: $0).day ?? 0) }
        let life = expires.flatMap { end in profile.creationDate.map { end.timeIntervalSince($0) } } ?? 0
        return CertificateFace(name: name.isEmpty ? profile.name : name, kind: profile.type.rawValue,
                               material: state == .expired ? .crystal : .obsidian, state: state, days: days,
                               remaining: life > 0 ? (expires?.timeIntervalSinceNow ?? 0) / life : 0, expires: expires)
    }

    /// What was being signed when a certificate was asked for is carried on with afterwards, and said here.
    private var next: String {
        switch importer.waiting {
        case nil: return ""
        case .quickSign: return " Then choose the IPA to sign."
        case .resign(let id): return " Then \(signedApps.apps.first { $0.id == id }?.name ?? "the app") is signed with it."
        case .retry(let id): return " Then \(queue.tasks.first { $0.id == id }?.name ?? "the app") is signed with it."
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let preview {
                        PrismCertificateCard(face: preview).accessibilityElement(children: .ignore).accessibilityLabel(preview.spoken)
                            .transition(.handover)
                    } else {
                        CertificateSlot(slot.title, message: slot.message) {
                            Button("Choose File") { openPicker(p12 == nil ? .p12 : .profile) }
                                .buttonStyle(.app(.primary, size: .medium))
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .transition(.handover)
                    }
                    Text("Read from the files. Nothing is saved until you import.\(next)")
                        .prismText(.detail)
                        .foregroundStyle(Prism.ink2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, Space.x3)
                        .padding(.horizontal, Space.x1)
                    PrismRows {
                        nameRow
                        fileRow("Certificate", symbol: "person.text.rectangle", name: p12?.name, detail: p12.map { Int64($0.data.count).byteString }, missing: "A .p12 file", kind: .p12)
                        fileRow("Provisioning profile", symbol: "doc", name: profileFile?.name, detail: profileDetail, missing: "A .mobileprovision file", kind: .profile)
                        passwordRow
                    }
                    .padding(.top, Space.x5)
                    if !passwordInvalid { PrismFootnote("Leave the password empty if the file has none.") }
                    if let errorMessage {
                        PrismNote(text: passwordInvalid ? "\(errorMessage) Passwords are case-sensitive." : errorMessage)
                            .onGround()
                            .padding(.top, 10)
                            .transition(.opacity)
                    }
                }
                .padding(.horizontal, Prism.Metrics.margin)
                .padding(.top, Space.x2)
                .padding(.bottom, Space.x6)
                .animation(opened ? PrismMotion.animation(.sheetContent, reduceMotion: reduceMotion) : nil, value: errorMessage)
                .animation(opened ? PrismMotion.animation(.selection, reduceMotion: reduceMotion) : nil, value: preview == nil ? slot.title : nil)
            }
            .prismBottomBar {
                PrimaryButton(title: "Import", isLoading: isImporting) {
                    Task { await runImport() }
                }
                .disabled(!canImport)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Add Certificate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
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
        .prismSheetSurface()
        .interactiveDismissDisabled(isImporting)
        .onAppear { consumeIncoming() }
        .task {
            try? await Task.sleep(for: .milliseconds(100))
            opened = true
        }
        .onChange(of: importer.pendingCertificateFiles.count) { _, _ in consumeIncoming() }
        .onChange(of: password) { _, _ in if passwordInvalid { errorMessage = nil } }
    }

    private var nameRow: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x1)) : AnyLayout(HStackLayout(spacing: Space.x4))
        return layout {
            Text("Name").prismText(.detail).foregroundStyle(Prism.ink2).accessibilityHidden(true)
            TextField("Personal Development", text: $nickname)
                .prismText(.detail)
                .foregroundStyle(Prism.ink)
                .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                .focused($focused, equals: .nickname)
                .submitLabel(.next)
                .onSubmit { focused = .password }
                .accessibilityLabel("Name")
        }
        .padding(.vertical, 10)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .onTapGesture { focused = .nickname }
    }

    private func fileRow(_ title: String, symbol: String, name: String?, detail: String?, missing: String, kind: PickTarget) -> some View {
        Button { openPicker(kind) } label: {
            PrismRow(title, detail: name.map { [$0, detail].compactMap { $0 }.joined(separator: " \u{00B7} ") } ?? missing, systemImage: symbol) {
                if name == nil {
                    PrismChevron()
                } else {
                    Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Prism.ok).accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(RowPressStyle())
        .accessibilityLabel("\(title), \(name ?? "not chosen")")
        .accessibilityHint("Opens Files")
    }

    private var passwordRow: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x1)) : AnyLayout(HStackLayout(spacing: 14))
        return layout {
            if !typeSize.isAccessibilitySize { PrismWell(systemImage: "lock", tint: passwordInvalid ? Prism.signal : Prism.ink) }
            VStack(alignment: .leading, spacing: 3) {
                Text("Password").prismText(.row).foregroundStyle(passwordInvalid ? Prism.signal : Prism.ink)
                Text("Kept in this iPhone\u{2019}s Keychain").prismText(.rowDetail).foregroundStyle(Prism.ink2)
            }
            .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
            .accessibilityHidden(true)
            passwordField
        }
        .padding(.vertical, 10)
        .frame(minHeight: 66)
        .contentShape(Rectangle())
        .onTapGesture { focused = .password }
        .refusal(passwordInvalid ? shakes : 0)
    }

    private var passwordField: some View {
        HStack(spacing: Space.x1) {
            Group {
                if revealPassword {
                    TextField("Password", text: $password, prompt: .prismPrompt("Empty"))
                } else {
                    SecureField("Password", text: $password, prompt: .prismPrompt("Empty"))
                }
            }
            .prismText(.detail)
            .foregroundStyle(Prism.ink)
            .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
            .accessibilityLabel(p12.map { "Password for \($0.name)" } ?? "Password of the .p12")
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
            importer.imported(result.certificate)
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
