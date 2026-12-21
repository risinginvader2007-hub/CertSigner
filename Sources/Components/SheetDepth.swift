import SwiftUI

/// How many sheets are up. A live certificate under a sheet holds still and stops its sensor; one
/// inside the top sheet stays alive.
@MainActor
final class SheetDepth: ObservableObject {
    static let shared = SheetDepth()
    @Published private(set) var count = 0

    func appeared() { count += 1 }
    func disappeared() { count = max(0, count - 1) }
}

private struct SheetDepthKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    /// The number of sheets this view sits in.
    var sheetDepth: Int {
        get { self[SheetDepthKey.self] }
        set { self[SheetDepthKey.self] = newValue }
    }
}

private struct SheetChrome: ViewModifier {
    @Environment(\.sheetDepth) private var depth
    @Environment(\.prismAccent) private var accent

    func body(content: Content) -> some View {
        content
            .environment(\.sheetDepth, depth + 1)
            .tint(accent.text)
            // A sheet takes no styles from the page it was opened on.
            .toggleStyle(PrismToggleStyle())
            .contentTransition(.identity)
            .relit()
            .presentationDragIndicator(.visible)
            .onAppear { SheetDepth.shared.appeared() }
            .onDisappear { SheetDepth.shared.disappeared() }
    }
}

extension View {
    /// Every sheet: a visible grabber. Corners, glass and clipping are the system's, so the sheet
    /// follows the screen's curve.
    func sheetChrome() -> some View { modifier(SheetChrome()) }
}
