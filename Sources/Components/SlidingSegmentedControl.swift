import SwiftUI

/// One choice out of a few: the system's segmented control. At accessibility text sizes the segments
/// can't hold their words, so the same choice becomes a menu.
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
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            Menu {
                picker.pickerStyle(.inline)
            } label: {
                HStack(spacing: Space.x2) {
                    Text(options.first { $0.value == selection }?.title ?? "")
                    Image(systemName: "chevron.down").imageScale(.small)
                }
            }
            .buttonStyle(.app(.secondary, size: .compact))
            .accessibilityLabel(accessibilityTitle)
            .accessibilityValue(options.first { $0.value == selection }?.title ?? "")
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    private var picker: some View {
        Picker(accessibilityTitle, selection: $selection) {
            ForEach(options) { option in
                if let symbol = option.systemImage {
                    Label(option.title, systemImage: symbol).tag(option.value)
                } else {
                    Text(option.title).tag(option.value)
                }
            }
        }
    }
}
