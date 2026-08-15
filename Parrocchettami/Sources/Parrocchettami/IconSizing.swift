import SwiftUI

enum AppIconRole {
    case inline
    case control
    case sidebar
    case section
    case feature

    fileprivate var pointSize: Double {
        switch self {
        case .inline: return 13
        case .control, .sidebar: return 15
        case .section: return 18
        case .feature: return 26
        }
    }
}

private struct AppIconFontModifier: ViewModifier {
    @Environment(\.interfaceZoom) private var interfaceZoom

    let role: AppIconRole
    let weight: Font.Weight

    func body(content: Content) -> some View {
        content.font(.system(size: role.pointSize * interfaceZoom, weight: weight))
    }
}

extension View {
    func appIcon(_ role: AppIconRole, weight: Font.Weight = .regular) -> some View {
        modifier(AppIconFontModifier(role: role, weight: weight))
    }
}
