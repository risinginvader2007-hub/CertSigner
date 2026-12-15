import SwiftUI

enum AppTab: String, CaseIterable, Identifiable, Hashable {
    case home, library, sources, settings
    case search

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .library: return "Library"
        case .sources: return "Sources"
        case .settings: return "Settings"
        case .search: return "Search"
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "house.fill"
        case .library: return "square.stack.3d.up.fill"
        case .sources: return "shippingbox.fill"
        case .settings: return "gearshape.fill"
        case .search: return "magnifyingglass"
        }
    }
}
