import SwiftUI
import UIKit

/// System segmented picker on iOS 26, Prism lens with the existing horizontal UIKit scrubber on older releases.
struct SlidingSegmentedControl<Value: Hashable>: View {
    struct Option: Identifiable {
        let value: Value
        let title: String
        var systemImage: String? = nil
        var id: Value { value }
    }

    @Binding var selection: Value
    let options: [Option]
    var accessibilityTitle: String = "Options"

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            Picker(accessibilityTitle, selection: $selection) {
                ForEach(options) { option in
                    if let symbol = option.systemImage {
                        Label(option.title, systemImage: symbol).tag(option.value)
                    } else {
                        Text(option.title).tag(option.value)
                    }
                }
            }
            .pickerStyle(.segmented)
        } else {
            legacy
        }
        #else
        legacy
        #endif
    }

    private var legacy: some View {
        LegacyPrismSegment(selection: $selection, options: options, accessibilityTitle: accessibilityTitle)
    }
}

private struct LegacyPrismSegment<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [SlidingSegmentedControl<Value>.Option]
    let accessibilityTitle: String
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        PrismSelection(selection: $selection, options: options.map(\.value), accessibilityTitle: accessibilityTitle,
                       title: { value in options.first { $0.value == value }?.title ?? "" },
                       onCommit: { _ in Haptics.selection() }) { value, selected in
            if let option = options.first(where: { $0.value == value }) {
                HStack(spacing: Space.x1 + 2) {
                    if let symbol = option.systemImage { Image(systemName: symbol) }
                    Text(option.title).lineLimit(1).minimumScaleFactor(0.75)
                }
                .font(TypeScale.subheadline.weight(.semibold))
                .foregroundStyle(selected ? Prism.ink : Prism.ink2)
                .padding(.horizontal, Space.x2)
            }
        } lens: { lifted in
            PrismLens(lifted: lifted)
        }
        .padding(Space.x1)
        .prismGlass(in: Capsule())
        .opacity(isEnabled ? 1 : 0.5)
    }
}
