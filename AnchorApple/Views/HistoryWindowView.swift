import SwiftUI

/// History 窗口（对标 DeskMinder 的 History 视图：标题 + 三段筛选 + 搜索框 + 空状态）。
/// 视觉走 macOS 26 Liquid Glass：背景由窗口的 `NSGlassEffectView` 提供，
/// 这里只用系统控件 + 半透明材质分层，不再自绘灰底。
struct HistoryWindowView: View {
    @EnvironmentObject var timers: TimerManager
    @EnvironmentObject var settings: AppSettings
    @ObservedObject private var entitlements = Entitlements.shared

    @State private var filter: Filter = .all
    @State private var query = ""
    @State private var hoveredID: UUID?
    @State private var showClearConfirm = false
    @State private var showPro = false

    enum Filter: String, CaseIterable, Identifiable {
        case all
        case tasks
        case reminders
        var id: String { rawValue }

        /// rawValue 是 String，直接塞进 Text 会绕过本地化，所以单独给 LocalizedStringKey
        var title: LocalizedStringKey {
            switch self {
            case .all: return "All History"
            case .tasks: return "Tasks"
            case .reminders: return "Reminders"
            }
        }
    }

    private var items: [TimerReminder] {
        timers.history.filter { item in
            let modeOK: Bool
            switch filter {
            case .all: modeOK = true
            case .tasks: modeOK = item.mode == .task
            case .reminders: modeOK = item.mode == .reminder
            }
            // 用 displayTitle 搜索：空标题条目在列表里显示的是模式名，搜英文/中文都能命中
            let textOK = query.isEmpty || item.displayTitle.localizedCaseInsensitiveContains(query)
            return modeOK && textOK
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            searchField
            Divider().opacity(0.45)

            if !entitlements.historyUnlocked {
                upgradeGate
            } else if items.isEmpty {
                emptyState
            } else {
                list
            }
        }
        .frame(minWidth: 480, minHeight: 380)
        .background(Color.clear)
        .sheet(isPresented: $showPro) { ProPaywallView().environmentObject(settings) }
        .confirmationDialog("Clear all history?",
                            isPresented: $showClearConfirm,
                            titleVisibility: .visible) {
            Button("Clear All", role: .destructive) { timers.clearHistory() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This cannot be undone.")
        }
    }

    // MARK: 会员闸门（历史记录是 PRO 功能）

    private var upgradeGate: some View {
        VStack(spacing: 14) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            Text("History is a PRO feature")
                .font(.headline)
            Text("Upgrade to keep every completed reminder and task, and sync it across Mac and Windows.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            Button("Upgrade to PRO") { showPro = true }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    // MARK: 顶部

    private var header: some View {
        HStack(spacing: 14) {
            Text("History")
                .font(.system(size: 22, weight: .bold))

            Spacer(minLength: 8)

            Picker("", selection: $filter) {
                ForEach(Filter.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 300)

            Button {
                showClearConfirm = true
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Clear History")
            .disabled(timers.history.isEmpty)
        }
        .padding(.horizontal, 20)
        .padding(.top, 2)
        .padding(.bottom, 12)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("Search...", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(.thinMaterial)
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1))
        )
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    // MARK: 空状态 / 列表

    /// 同 planText：三元表达式必须显式标类型，否则会退化成 String
    private var emptyTitle: LocalizedStringKey {
        switch filter {
        case .all: return "No timers"
        case .tasks: return "No tasks"
        case .reminders: return "No reminders"
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "clock")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.tertiary)
            Text(emptyTitle)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("All your timers will appear here")
                .font(.system(size: 13))
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(items) { item in
                    HStack(spacing: 10) {
                        Image(systemName: item.mode == .task ? "checkmark.circle" : "clock")
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            // 标题是用户数据；空标题才回退到本地化占位文案
                            Text(item.displayTitle)
                                .font(.system(size: 13))
                                .lineLimit(1)
                            Text(item.completedAt ?? item.createdAt, style: .date)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(TimerReminder.mmss(item.duration))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(hoveredID == item.id ? Color.primary.opacity(0.06) : Color.clear)
                    )
                    .onHover { inside in
                        hoveredID = inside ? item.id : (hoveredID == item.id ? nil : hoveredID)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }
}
