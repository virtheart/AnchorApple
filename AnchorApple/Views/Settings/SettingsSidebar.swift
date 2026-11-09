import SwiftUI

/// 设置左侧栏：原生搜索框 + App 标识 + 分组页签列表。
///
/// 选中胶囊、行高、分隔与滚动条全部交给 `List`（NavigationSplitView 的 sidebar
/// 列自动是 `.sidebar` 样式），不自绘 —— 这样强调色、深浅色、滚动条留白都跟系统一致。
/// 搜索框用 `.searchable(placement: .sidebar)`，位置在标识行上方，与系统设置一致。
struct SettingsSidebar: View {
    @Binding var selection: SettingsTab?
    @Binding var searchText: String
    let isPro: Bool

    var body: some View {
        VStack(spacing: 0) {
            identity
            List(selection: $selection) {
                ForEach(visibleGroups, id: \.self) { group in
                    Section {
                        ForEach(group) { tab in
                            Label {
                                Text(tab.title)
                            } icon: {
                                SettingsTabIcon(tab: tab)
                            }
                            .tag(tab)
                        }
                    }
                }
            }
        }
        .searchable(text: $searchText, placement: .sidebar, prompt: "Search")
        // 系统设置没有「收起侧栏」按钮，它会把工具栏撑高、把右侧内容整体下压
        .toolbar(removing: .sidebarToggle)
        // 必须放在最后：searchable / toolbar 会截断偏好向上传递，
        // 写在它们前面时列宽被静默忽略，侧栏塌成 143.5pt（实测）。
        .navigationSplitViewColumnWidth(min: 200, ideal: DMDesign.settingsSidebarWidth, max: 300)
    }

    /// App 标识行（对应系统设置顶部的 Apple 账户行）
    private var identity: some View {
        HStack(spacing: 10) {
            AppGlyph(size: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text("Anchor").font(.system(size: 13, weight: .semibold))
                Text(verbatim: isPro ? "PRO" : "Free")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var visibleGroups: [[SettingsTab]] {
        SettingsTab.groups
            .map { $0.filter(matches) }
            .filter { !$0.isEmpty }
    }

    /// 按英文 key 与当前语言标题同时匹配，切到中文也能用中文搜
    private func matches(_ tab: SettingsTab) -> Bool {
        guard !searchText.isEmpty else { return true }
        return tab.rawValue.localizedCaseInsensitiveContains(searchText)
            || L(tab.rawValue).localizedCaseInsensitiveContains(searchText)
    }
}