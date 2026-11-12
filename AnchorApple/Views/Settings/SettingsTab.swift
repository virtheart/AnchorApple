import SwiftUI

/// 设置左侧栏的页签。
///
/// 分组照 macOS 27 系统设置：组与组之间由 `List` 的 `Section` 自动留空隙，
/// 不再自己算 padding。
enum SettingsTab: String, CaseIterable, Identifiable {
    case account = "Account"
    case general = "General"
    case widget = "Widget"
    case notifications = "Notifications"
    case focus = "Focus"
    case shortcuts = "Shortcuts"
    case about = "About"

    var id: String { rawValue }

    /// 文案按 LocalizedStringKey 返回（rawValue 是 String，直接 Text(rawValue) 会绕过本地化）
    var title: LocalizedStringKey {
        switch self {
        case .account: return "Account"
        case .general: return "General"
        case .widget: return "Widget"
        case .notifications: return "Notifications"
        case .focus: return "Focus"
        case .shortcuts: return "Shortcuts"
        case .about: return "About"
        }
    }

    var icon: String {
        switch self {
        case .account: return "person.crop.circle.fill"
        case .general: return "gearshape.fill"
        case .widget: return "square.grid.2x2.fill"
        case .notifications: return "bell.badge.fill"
        case .focus: return "circle.dashed"
        case .shortcuts: return "keyboard.fill"
        case .about: return "info"
        }
    }

    /// 左侧栏图标底色（参考系统设置的彩色圆角方块）
    var color: Color {
        switch self {
        case .account: return .blue
        case .general: return .gray
        case .widget: return .blue
        case .notifications: return .red
        case .focus: return .purple
        case .shortcuts: return .teal
        case .about: return .indigo
        }
    }

    /// 侧栏分组：基本 / 提醒体验 / 其他。搜索后空组会被过滤掉，不留空隙。
    static let groups: [[SettingsTab]] = [
        [.account, .general],
        [.widget, .notifications, .focus],
        [.shortcuts, .about],
    ]
}

/// 侧栏页签图标：20pt 彩色圆角方块 + 白色符号。
/// 实测系统设置参考图 2x 截图里图标正是 40x40px = 20pt。
struct SettingsTabIcon: View {
    let tab: SettingsTab

    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(tab.color.gradient)
            .frame(width: 20, height: 20)
            .overlay(
                Image(systemName: tab.icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
            )
    }
}