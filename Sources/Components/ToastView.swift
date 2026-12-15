import SwiftUI

struct Toast: Identifiable, Equatable {
    enum Kind { case success, error, warning, info }

    let id = UUID()
    let kind: Kind
    let message: String
    /// Optional trailing button (e.g. "Undo").
    var actionTitle: String? = nil
}

@MainActor
final class ToastCenter: ObservableObject {
    @Published private(set) var current: Toast?
    private var dismissTask: Task<Void, Never>?
    private var action: (() -> Void)?
    /// Runs once when the current toast goes away without its action being tapped
    /// (timed out, swiped away, or replaced by another toast).
    private var onExpire: (() -> Void)?

    /// Plain toasts show for 2.5 s. A toast with an action (e.g. Undo) stays for `duration`.
    func show(_ message: String, kind: Toast.Kind = .info, actionTitle: String? = nil,
              duration: TimeInterval? = nil, action: (() -> Void)? = nil, onExpire: (() -> Void)? = nil) {
        signal(message, kind: kind)
        expirePrevious()
        self.action = action
        self.onExpire = onExpire
        withAnimation(PrismMotion.animation(.sheetContent)) {
            current = Toast(kind: kind, message: message, actionTitle: action == nil ? nil : actionTitle)
        }
        dismissTask?.cancel()
        let seconds = duration ?? 2.5
        dismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if Task.isCancelled { return }
            self?.dismiss()
        }
    }

    /// What is felt and spoken without a banner, for a result the screen in front already shows.
    func signal(_ message: String, kind: Toast.Kind) {
        switch kind {
        case .success: Haptics.success()
        case .error: Haptics.error()
        case .warning: Haptics.warning()
        case .info: Haptics.impact(.light)
        }
        AccessibilityNotification.Announcement(message).post()
    }

    func dismiss() {
        dismissTask?.cancel()
        expirePrevious()
        withAnimation(PrismMotion.animation(.close)) { current = nil }
    }

    /// The toast's button was tapped: run the action instead of the expiry.
    func performAction() {
        let action = self.action
        self.action = nil
        onExpire = nil
        dismissTask?.cancel()
        withAnimation(PrismMotion.animation(.close)) { current = nil }
        action?()
    }

    private func expirePrevious() {
        let expire = onExpire
        onExpire = nil
        action = nil
        expire?()
    }
}

/// A short message on system glass, with its status glyph and one line of ink.
struct ToastView: View {
    let toast: Toast
    var onAction: () -> Void = {}

    private var check: PrismCheck.Kind {
        switch toast.kind {
        case .success: return .ok
        case .error: return .bad
        case .warning: return .warn
        case .info: return .wait
        }
    }

    var body: some View {
        HStack(spacing: Space.x3 - 2) {
            if toast.kind == .info {
                Image(systemName: "info.circle")
                    .font(.body)
                    .foregroundStyle(Prism.ink2)
                    .frame(width: 22, height: 22)
            } else {
                PrismCheck(state: check)
            }
            Text(toast.message)
                .prismText(.detail)
                .fontWeight(.medium)
                .foregroundStyle(Prism.ink)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if let title = toast.actionTitle {
                Button(title, action: onAction)
                    .buttonStyle(.app(.secondary, size: .compact))
                    .accessibilityLabel(title)
            }
        }
        .padding(.leading, Space.x3)
        .padding(.trailing, Space.x4 + 2)
        .padding(.vertical, Space.x2 + 1)
        .frame(minHeight: 46)
        .prismGlass(in: Capsule())
        .padding(.horizontal, Space.x6)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isStaticText)
    }
}

struct ToastHost: ViewModifier {
    @ObservedObject var center: ToastCenter
    /// Upward drag in progress (swipe up to dismiss).
    @State private var drag: CGFloat = 0

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let toast = center.current {
                ToastView(toast: toast, onAction: { center.performAction() })
                    .id(toast.id)
                    // Below the navigation bar's button row, so it never covers Back / toolbar buttons.
                    .padding(.top, 50)
                    .offset(y: min(0, drag) + max(0, drag) * 0.15) // rubber-band when pulled down
                    .opacity(1 + Double(min(0, drag)) / 120)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { center.dismiss() }
                    .gesture(
                        DragGesture(minimumDistance: 6)
                            .onChanged { drag = $0.translation.height }
                            .onEnded { value in
                                if value.translation.height < -24 || value.predictedEndTranslation.height < -60 {
                                    center.dismiss()
                                }
                                withAnimation(PrismMotion.animation(.release)) { drag = 0 }
                            }
                    )
                    .accessibilityHint(toast.actionTitle == nil ? "Tap or swipe up to dismiss" : "Swipe up to dismiss")
                    .zIndex(1)
            }
        }
    }
}
