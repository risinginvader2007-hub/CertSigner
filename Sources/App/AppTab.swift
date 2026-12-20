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
        case .home: return "house"
        case .library: return "text.badge.plus"
        case .sources: return "doc.text"
        case .settings: return "slider.horizontal.3"
        case .search: return "magnifyingglass"
        }
    }
}
