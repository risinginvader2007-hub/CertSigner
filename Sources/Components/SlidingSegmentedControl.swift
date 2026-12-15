import SwiftUI

/// The system segmented picker.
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
    }
}
