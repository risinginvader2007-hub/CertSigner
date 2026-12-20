import SwiftUI

/// One choice out of a few: a thumb in a recessed track, which follows a tap or a finger drawn along it.
/// At accessibility text sizes the segments can't hold their words, so the same choice becomes a menu.
struct SlidingSegmentedControl<Value: Hashable>: View {
    struct Option: Identifiable {
        let value: Value
        let title: String
        var count: Int? = nil
        var id: Value { value }
    }

    @Binding var selection: Value
    let options: [Option]
    var accessibilityTitle: String = "Options"
    /// Room for a picture above each title.
    var height: CGFloat = 44
    var picture: ((Value) -> AnyView)?

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.prismAccent) private var accent
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var width: CGFloat = 0
    /// Where a finger has the thumb, in segments.
    @State private var held: CGFloat?

    private var index: Int { options.firstIndex { $0.value == selection } ?? 0 }
    private var inset: CGFloat { height > 60 ? 4 : 3 }

    var body: some View {
        if typeSize.isAccessibilitySize {
            Menu {
                Picker(accessibilityTitle, selection: $selection) { ForEach(options) { Text($0.title).tag($0.value) } }.pickerStyle(.inline)
            } label: {
                HStack(spacing: Space.x2) {
                    Text(options.first { $0.value == selection }?.title ?? "")
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                }
            }
            .buttonStyle(.app(.secondary, size: .medium))
            .accessibilityLabel(accessibilityTitle)
            .accessibilityValue(options.first { $0.value == selection }?.title ?? "")
        } else {
            track
        }
    }

    private var track: some View {
        let radius = height > 60 ? Prism.Radius.tile : height / 2, segment = max(0, width - inset * 2) / CGFloat(max(1, options.count))
        return HStack(spacing: 0) {
            ForEach(options) { option in
                Button { choose(option.value) } label: { label(option) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(option.value == selection ? .isSelected : [])
                    .accessibilityLabel(option.count.map { "\(option.title), \($0)" } ?? option.title)
            }
        }
        .padding(inset)
        .background(alignment: .leading) {
            if width > 0 {
                thumb(radius: radius - inset)
                    .frame(width: segment)
                    .padding(.vertical, inset)
                    .offset(x: inset + segment * (held ?? CGFloat(index)))
            }
        }
        .frame(height: height)
        .prismRecess(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .simultaneousGesture(
            DragGesture(minimumDistance: 10)
                .onChanged { value in
                    guard segment > 0, abs(value.translation.width) > abs(value.translation.height) || held != nil else { return }
                    let place = min(CGFloat(options.count - 1), max(0, (value.location.x - inset) / segment - 0.5))
                    withAnimation(held == nil ? PrismMotion.animation(.press) : nil) { held = place }
                    choose(options[Int(place.rounded())].value, animated: false)
                }
                .onEnded { _ in withAnimation(motion) { held = nil } }
        )
        .animation(held == nil ? motion : nil, value: index)
        // When the page moves it at the same time, it goes as one thing: without this the chosen word arrives before its track.
        .geometryGroup()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityTitle)
    }

    private var motion: Animation { reduceMotion ? .easeOut(duration: 0.12) : PrismMotion.animation(.segment) }

    private func label(_ option: Option) -> some View {
        let on = option.value == selection
        return VStack(spacing: 10) {
            if let picture { picture(option.value) }
            HStack(spacing: 5) {
                Text(option.title).prismText(.keySmall).foregroundStyle(on ? Prism.ink : Prism.ink2)
                if let count = option.count { Text("\(count)").prismText(.caption).monospacedDigit().foregroundStyle(Prism.ink2).numericTransition() }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private func thumb(radius: CGFloat) -> some View {
        let dark = scheme == .dark, shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return shape.fill(Prism.thumb)
            .overlay {
                shape.strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(dark ? 0.12 : 0.9), location: 0), .init(color: .white.opacity(0), location: 0.3)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 0.5)
            }
            .overlay(alignment: .bottom) { Capsule().fill(accent.fill).frame(width: 12, height: 2).padding(.bottom, height > 60 ? 6 : 4) }
            .compositingGroup()
            .shadow(color: .black.opacity(dark ? 0.6 : 0.10), radius: 1.5, y: 1)
            .shadow(color: .black.opacity(dark ? 0 : 0.10), radius: 4, y: 3)
    }

    private func choose(_ value: Value, animated: Bool = true) {
        guard value != selection else { return }
        Haptics.selection()
        withAnimation(animated ? motion : nil) { selection = value }
    }
}
