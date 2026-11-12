import SwiftUI
import AppKit

/// 设置窗口（macOS 27 系统设置风格）。
///
/// 结构完全走原生：`NavigationSplitView` = 侧栏 + 详情，详情里每个 pane 是一个
/// `Form`，由这里统一施加 `.formStyle(.grouped)` —— 分组卡片、行分隔线、
/// section 标题/说明的排版全部由系统负责，不再自绘。
/// 窗口标题由 `.navigationTitle` 驱动，所以它天然显示在前进/后退胶囊右侧。
struct SettingsRootView: View {
    @EnvironmentObject var settings: AppSettings

    /// 用 AppStorage 而不是 @State：语言切换会让整棵子树换 id 重建，
    /// @State 会丢，存在 defaults 里才能切完语言仍停在原来的页签。
    @AppStorage("settingsTab") private var selectionRaw = SettingsTab.general.rawValue
    @State private var searchText = ""
    /// 前进/后退的真实历史（系统设置里前进初始是禁用的，不是循环切页签）
    @State private var backStack: [SettingsTab] = []
    @State private var forwardStack: [SettingsTab] = []

    private var selection: SettingsTab {
        SettingsTab(rawValue: selectionRaw) ?? .general
    }

    var body: some View {
        NavigationSplitView {
            SettingsSidebar(selection: selectionBinding,
                            searchText: $searchText,
                            isPro: settings.isPro)
        } detail: {
            pane
                .formStyle(.grouped)
                .navigationTitle(selection.title)
                .toolbar {
                    ToolbarItemGroup(placement: .navigation) {
                        Button(action: goBack) {
                            Image(systemName: "chevron.backward")
                        }
                        .disabled(backStack.isEmpty)
                        Button(action: goForward) {
                            Image(systemName: "chevron.forward")
                        }
                        .disabled(forwardStack.isEmpty)
                    }
                }
        }
    }

    @ViewBuilder
    private var pane: some View {
        switch selection {
        case .account: AccountPane()
        case .general: GeneralPane()
        case .widget: WidgetPane()
        case .notifications: NotificationsPane()
        case .focus: FocusPane()
        case .shortcuts: ShortcutsPane()
        case .about: AboutPane()
        }
    }

    /// 侧栏点选走这里：记下历史再换页签。nil（点空白处取消选中）忽略，保持总有选中项。
    private var selectionBinding: Binding<SettingsTab?> {
        Binding(get: { selection }, set: { newValue in
            guard let newValue, newValue != selection else { return }
            backStack.append(selection)
            forwardStack.removeAll()
            selectionRaw = newValue.rawValue
        })
    }

    private func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(selection)
        selectionRaw = previous.rawValue
    }

    private func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(selection)
        selectionRaw = next.rawValue
    }
}