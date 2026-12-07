import SwiftUI

struct StatusBadge: View {
    enum Kind { case success, warning, danger, info, neutral }

    let text: String
    var systemImage: String? = nil
    var kind: Kind = .neutral

    var body: some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage).font(.caption2.weight(.bold))
            } else if kind != .neutral && kind != .info {
                Circle().frame(width: 6, height: 6)
            }
            Text(text)
                .lineLimit(1)
        }
        .font(.footnote.weight(.semibold))
        .monospacedDigit()
        .padding(.horizontal, 10)
        .frame(minHeight: 26)
        .foregroundStyle(color)
        .background(Capsule().fill(kind == .neutral || kind == .info ? Prism.ink.opacity(0.065) : color.opacity(0.11)))
        .overlay(Capsule().strokeBorder(kind == .neutral || kind == .info ? Prism.line : color.opacity(0.35), lineWidth: 0.5))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
    }

    private var color: Color {
        switch kind {
        case .success: return Theme.success
        case .warning: return Theme.warning
        case .danger: return Theme.danger
        case .info: return Prism.ink2
        case .neutral: return Prism.ink2
        }
    }
}
