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

/// A short message over the tab bar: ink, with its one action.
struct ToastView: View {
    let toast: Toast
    var onAction: () -> Void = {}

    var body: some View {
        HStack(spacing: Space.x2) {
            if toast.kind == .error || toast.kind == .warning {
                Image(systemName: "exclamationmark.circle").font(.body.weight(.semibold)).accessibilityHidden(true)
            }
            Text(toast.message)
                .prismText(.keyMedium)
                .fontWeight(.medium)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, Space.x3)
            if let title = toast.actionTitle {
                Button(action: onAction) {
                    Text(title).prismText(.keyMedium).fontWeight(.bold).padding(.horizontal, Space.x3).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
            }
        }
        .foregroundStyle(Prism.onSolid)
        .padding(.leading, Space.x5)
        .padding(.trailing, toast.actionTitle == nil ? Space.x5 : Space.x2)
        .frame(minHeight: 54)
        .background { RoundedRectangle(cornerRadius: 27, style: .continuous).fill(Prism.solid).shadow(color: .black.opacity(0.3), radius: 12, y: 10) }
        .padding(.horizontal, Space.x6)
        .accessibilityElement(children: toast.actionTitle == nil ? .combine : .contain)
    }
}

struct ToastHost: ViewModifier {
    @ObservedObject var center: ToastCenter
    /// Downward drag in progress (swipe down to dismiss).
    @State private var drag: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let toast = center.current {
                ToastView(toast: toast, onAction: { center.performAction() })
                    .id(toast.id)
                    // Over the tab bar, where the thumb is; never over it.
                    .padding(.bottom, 70)
                    .offset(y: max(0, drag) + min(0, drag) * 0.15) // rubber-band when pulled up
                    .opacity(1 - Double(max(0, drag)) / 120)
                    .transition(reduceMotion ? .opacity : .offset(y: 24).combined(with: .opacity))
                    .onTapGesture { center.dismiss() }
                    .gesture(
                        DragGesture(minimumDistance: 6)
                            .onChanged { drag = $0.translation.height }
                            .onEnded { value in
                                if value.translation.height > 24 || value.predictedEndTranslation.height > 60 {
                                    center.dismiss()
                                }
                                withAnimation(PrismMotion.animation(.release)) { drag = 0 }
                            }
                    )
                    .accessibilityHint(toast.actionTitle == nil ? "Tap or swipe down to dismiss" : "Swipe down to dismiss")
                    .zIndex(1)
            }
        }
    }
}
