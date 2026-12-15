import SwiftUI

// Reusable Prism building blocks. Screens are assembled from these (plus Card / CardSection in
// Card.swift, PrimaryButton, ToastView, EmptyStateView). See DESIGN.md.

// MARK: - Section header

/// Prism section label above a group: 13 pt semibold, sentence case, ink2, with an optional
/// trailing accessory (a count, "See all", a button).
struct SectionHeader<Accessory: View>: View {
    let title: String
    var systemImage: String? = nil
    private let accessory: Accessory

    init(_ title: String, systemImage: String? = nil, @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.systemImage = systemImage
        self.accessory = accessory()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.x2) {
            Text(title)
                .font(Prism.Typeface.section)
                .foregroundStyle(Prism.ink2)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Space.x2)
            accessory
                .font(Prism.Typeface.footnote.weight(.semibold))
                .foregroundStyle(Prism.ink)
        }
        .padding(.horizontal, Space.x1)
    }
}

extension SectionHeader where Accessory == EmptyView {
    init(_ title: String, systemImage: String? = nil) {
        self.init(title, systemImage: systemImage) { EmptyView() }
    }
}

// MARK: - Icon tile

/// Prism tile: a small bevelled glass square (radius 8 at 30 pt) holding a coloured glyph.
/// Light: pearl bevel; dark: graphite bevel with a faint glow of the glyph colour.
struct IconTile: View {
    let systemImage: String
    var color: Color
    var size: CGFloat = 30
    /// Kept for call-site compatibility; Prism tiles are always pearl/graphite with a coloured glyph.
    var filled = true

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let radius = max(Prism.Radius.tile, size * 0.27)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Image(systemName: systemImage)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(color)
            .shadow(color: dark ? color.opacity(0.55) : .clear, radius: 5)
            .frame(width: size, height: size)
            .background {
                shape.fill(LinearGradient(colors: dark ? [Prism.rgb(0x272B39), Prism.rgb(0x161821)]
                                                       : [.white, Prism.rgb(0xEEF0F7)],
                                          startPoint: .top, endPoint: .bottom))
                    .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.16 : 1), .clear],
                                                               startPoint: .top, endPoint: .center), lineWidth: 1))
                    .overlay(shape.strokeBorder(dark ? Color.black.opacity(0.8) : Prism.rgb(0x1E2860).opacity(0.11),
                                                lineWidth: 0.5))
                    .shadow(color: dark ? .black.opacity(0.7) : Prism.rgb(0x1E2860).opacity(0.18), radius: 3.5, x: 0, y: 3)
            }
            .accessibilityHidden(true)
    }
}

// MARK: - List row

/// Prism row: tile, 16 pt medium title, 13 pt subtitle, trailing content. 52 pt minimum height.
struct ListRow<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var systemImage: String? = nil
    var tint: Color = Prism.ink
    private let trailing: Trailing

    init(_ title: String, subtitle: String? = nil, systemImage: String? = nil, tint: Color = Prism.ink,
         @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.tint = tint
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: Space.x3) {
            if let systemImage {
                IconTile(systemImage: systemImage, color: tint)
            }
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Prism.ink)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(Prism.Typeface.footnote)
                        .foregroundStyle(Prism.ink2)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: Space.x2)
            trailing
        }
        .frame(minHeight: Prism.Metrics.rowHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

extension ListRow where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil, systemImage: String? = nil, tint: Color = Prism.ink) {
        self.init(title, subtitle: subtitle, systemImage: systemImage, tint: tint) { EmptyView() }
    }
}

/// The trailing chevron of a navigation row.
struct PrismChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Prism.ink4)
            .accessibilityHidden(true)
    }
}

// MARK: - Pill / badge

/// The shared badge (kinds: success, warning, danger, info, neutral).
typealias Pill = StatusBadge

// MARK: - Stat tile

/// Prism readout tile: a light tabular number over a caption, on content glass. Numbers roll with a
/// numeric transition (iOS 17+).
struct StatTile: View {
    let value: String
    let label: String
    let systemImage: String
    let tint: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Shown value: counts up once from 0 when the tile first appears, then follows `value`.
    @State private var shown: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Image(systemName: systemImage)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(tint == Prism.ink ? Prism.ink3 : tint)
                .accessibilityHidden(true)
            Text(shown ?? value)
                .font(.system(.title, design: .default).weight(.light))
                .monospacedDigit()
                .tracking(-0.8)
                .foregroundStyle(Prism.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .numericTransition()
            Text(label)
                .font(Prism.Typeface.caption)
                .foregroundStyle(Prism.ink3)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, Space.x4)
        .padding(.vertical, Space.x3 + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .prismContent(cornerRadius: Prism.Radius.smallCard)
        .onAppear {
            guard shown == nil else { return }
            guard !reduceMotion, Int(value) != nil else { shown = value; return }
            shown = "0"
            withAnimation(.easeOut(duration: 0.45).delay(0.1)) { shown = value }
        }
        .onChange(of: value) { _, newValue in
            withAnimation(Motion.smooth) { shown = newValue }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(value)")
    }
}

// MARK: - Status glyph

/// Prism step / status glyph (24 pt circle): ok check, warn "!", bad cross, waiting ring,
/// "now" spectral ring.
struct PrismCheck: View {
    enum Kind: Hashable { case ok, warn, bad, wait, now }
    let state: Kind
    var size: CGFloat = 24

    var body: some View {
        ZStack {
            switch state {
            case .ok: tone(Prism.ok) { Image(systemName: "checkmark").font(.system(size: size * 0.46, weight: .heavy)) }
            case .warn: tone(Prism.warn) { Text("!").font(.system(size: size * 0.54, weight: .heavy)) }
            case .bad: tone(Prism.bad) { Image(systemName: "xmark").font(.system(size: size * 0.42, weight: .heavy)) }
            case .wait: Circle().strokeBorder(Prism.line2, lineWidth: 1.5)
            case .now:
                Circle().strokeBorder(AngularGradient(colors: Prism.spectrumLoop, center: .center), lineWidth: size * 0.12)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func tone<V: View>(_ color: Color, @ViewBuilder glyph: () -> V) -> some View {
        ZStack {
            Circle().fill(color.opacity(0.12))
            Circle().strokeBorder(color.opacity(0.7), lineWidth: 0.5)
            glyph().foregroundStyle(color)
        }
    }
}

// MARK: - Error state

/// Something failed: status glyph, short title, one plain-language sentence, Retry, and the
/// technical detail tucked into a "Details" disclosure.
struct ErrorState: View {
    var systemImage = "exclamationmark.triangle.fill"
    let title: String
    let message: String
    var details: String? = nil
    var retryTitle = "Try Again"
    var onRetry: (() -> Void)? = nil
    /// Compact inline version (inside a card or row) instead of a full-screen state.
    var compact = false

    @State private var showDetails = false

    var body: some View {
        VStack(alignment: compact ? .leading : .center, spacing: compact ? Space.x2 : Space.x3) {
            if compact {
                HStack(alignment: .top, spacing: Space.x3) {
                    PrismCheck(state: .warn)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.body.weight(.semibold)).foregroundStyle(Prism.ink)
                        Text(message)
                            .font(Prism.Typeface.footnote)
                            .foregroundStyle(Prism.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                ZStack {
                    Circle().fill(Prism.warn.opacity(0.12))
                    Circle().strokeBorder(Prism.warn.opacity(0.6), lineWidth: 0.5)
                    Image(systemName: systemImage).font(.title3.weight(.semibold)).foregroundStyle(Prism.warn)
                }
                .frame(width: 56, height: 56)
                .accessibilityHidden(true)
                Text(title)
                    .font(Prism.Typeface.title3)
                    .foregroundStyle(Prism.ink)
                    .multilineTextAlignment(.center)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Prism.ink2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let details, !details.isEmpty {
                DisclosureGroup(isExpanded: $showDetails) {
                    Text(details)
                        .font(.caption2.monospaced())
                        .foregroundStyle(Prism.ink2)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, Space.x1)
                } label: {
                    Text("Details").font(Prism.Typeface.footnote.weight(.semibold)).foregroundStyle(Prism.ink)
                }
                .tint(Prism.ink3)
                .frame(maxWidth: compact ? .infinity : 320)
            }
            if let onRetry {
                if compact {
                    Button(retryTitle, action: onRetry)
                        .buttonStyle(.app(.secondary, size: .compact))
                        .padding(.leading, 36)
                } else {
                    PrimaryButton(title: retryTitle, systemImage: "arrow.clockwise", style: .tinted, action: onRetry)
                        .frame(maxWidth: 240)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: compact ? .leading : .center)
        .padding(compact ? 0 : Space.x6)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Loading skeleton

/// Placeholder rows while content loads (one static shimmer, stops with Reduce Motion).
struct LoadingSkeleton: View {
    var rows = 3
    var showsIcon = true

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x4) {
            ForEach(0..<rows, id: \.self) { index in
                HStack(spacing: Space.x3) {
                    if showsIcon {
                        SkeletonBlock(width: 40, height: 40, cornerRadius: 9)
                    }
                    VStack(alignment: .leading, spacing: Space.x2) {
                        SkeletonBlock(width: index.isMultiple(of: 2) ? 150 : 120, height: 12)
                        SkeletonBlock(width: index.isMultiple(of: 2) ? 90 : 110, height: 10)
                    }
                    Spacer()
                    SkeletonBlock(width: 44, height: 12)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }
}

/// The shared empty state (art, title, one-line explanation, actions).
typealias EmptyState = EmptyStateView
