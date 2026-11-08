import SwiftUI

/// 按 DeskMinder 真实设置窗口截图重建：550x532pt、6 个图标+文字的工具栏 Tab、
/// 浅灰背景、分组标题 + 说明 + 行 + 白色胶囊按钮 + 细分隔线。
struct SettingsRootView: View {
    @EnvironmentObject var timers: TimerManager
    @EnvironmentObject var settings: AppSettings
    @ObservedObject private var lang = LanguageManager.shared

    /// 用 AppStorage 而不是 @State：语言切换会让整棵子树换 id 重建，
    /// @State 会丢，存在 defaults 里才能切完语言仍停在原来的 Tab。
    @AppStorage("settingsTab") private var selectionRaw = SettingsTab.shortcuts.rawValue
    private var selection: SettingsTab {
        get { SettingsTab(rawValue: selectionRaw) ?? .shortcuts }
        nonmutating set { selectionRaw = newValue.rawValue }
    }

    @State private var m1 = 5
    @State private var m2 = 10
    @State private var m3 = 15
    @State private var m4 = 25
    @State private var showPro = false

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider().opacity(0.5)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) { pane }
                    .padding(.horizontal, 26)
                    .padding(.vertical, 20)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 背景交给窗口的 NSGlassEffectView（Liquid Glass），这里保持透明
        .background(Color.clear)
        .sheet(isPresented: $showPro) { ProPaywallView() }
    }

    // MARK: 工具栏（对标：图标在上、文字在下，选中浅蓝底）

    private var toolbar: some View {
        HStack(spacing: 2) {
            ForEach(SettingsTab.allCases) { tab in
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { selection = tab }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.icon).font(.system(size: 19, weight: .regular))
                        Text(tab.title).font(.system(size: 11, weight: .regular))
                    }
                    .frame(width: 84, height: 50)
                    .foregroundStyle(selection == tab ? Color.accentColor : Color.primary.opacity(0.82))
                    .background {
                        if selection == tab {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(.regularMaterial)
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(Color.primary.opacity(0.10), lineWidth: 1))
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 2)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var pane: some View {
        switch selection {
        case .general: generalPane
        case .widget: widgetPane
        case .notifications: notificationsPane
        case .focus: focusPane
        case .shortcuts: shortcutsPane
        case .about: aboutPane
        }
    }

    // MARK: Shortcuts（真实截图逐项还原）

    private var shortcutsPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionHeader("General Shortcuts", "Click the button to start recording the shortcut.")
            labeledRow("Open Widget") { recordButton("Record Shortcut") }
            labeledRow("Cancel Last Reminder") { recordButton("Record Shortcut") }
            sectionHeader("Fast Shortcuts", "Shortcuts for quickly creating reminders with a selected time.")
            fastRow(minutes: $m1)
            fastRow(minutes: $m2)
            fastRow(minutes: $m3)
            fastRow(minutes: $m4)
        }
    }

    private func fastRow(minutes: Binding<Int>) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                TextField("", value: minutes, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 58)
                    .multilineTextAlignment(.center)
                Text("min timer").font(.system(size: 15))
                Spacer()
                recordButton("Record Shortcut")
            }
            .padding(.vertical, 8)
            Divider()
        }
    }

    // MARK: General

    private var generalPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("General", "Widget behaviour and integrations.")
            labeledRow("Language") {
                Picker("", selection: languageBinding) {
                    Text("Follow System").tag(AppLanguage.system)
                    // 语言名用各自的母语写法，不随界面语言翻译
                    Text(verbatim: "English").tag(AppLanguage.english)
                    Text(verbatim: "简体中文").tag(AppLanguage.chinese)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.regular)
                .frame(width: 148)
            }
            toggleRow("Always on Desktop", isOn: $settings.alwaysOnDesktop)
            toggleRow("Hide in fullscreen", isOn: $settings.hideInFullscreen)
            toggleRow("Collapse widget on focus loss", isOn: $settings.collapseOnFocusLoss)
            toggleRow("Animate tray icon", isOn: $settings.playDragSound)
            Picker("Default creation type", selection: .constant(0)) {
                Text("Reminder").tag(0)
                Text("Task").tag(1)
            }
            .pickerStyle(.segmented).frame(maxWidth: 330)
            Picker("Widget effect style", selection: .constant(0)) {
                Text("Glass").tag(0)
                Text("Solid").tag(1)
            }
            .pickerStyle(.segmented).frame(maxWidth: 330)
            toggleRow("Sync with Apple Reminders", isOn: $settings.syncWithReminders)
            Text("Synchronizing with Apple Reminders will allow you to send reminders to your Apple Watch, iPhone, or iPad.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            HStack {
                Text(planText)
                    .font(.system(size: 13))
                Spacer()
                if !settings.isPro { Button("Get PRO") { showPro = true } }
            }
        }
    }

    /// 三元表达式必须显式标成 LocalizedStringKey，否则会被推断成 String 而绕过本地化
    private var planText: LocalizedStringKey {
        settings.isPro ? "PRO unlocked" : "Free version — up to \(DMDesign.freeTimerLimit) reminders"
    }

    private var languageBinding: Binding<AppLanguage> {
        Binding(get: { lang.language }, set: { lang.select($0) })
    }

    // MARK: Widget

    private var widgetPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("Widget", "Position, size and appearance of the desktop widget.")
            toggleRow("Show always on desktop", isOn: $settings.alwaysOnDesktop)
            toggleRow("Display full text in the widget", isOn: $settings.displayFullText)
            toggleRow("Hide in fullscreen", isOn: $settings.hideInFullscreen)
            labeledRow("Widget position") { recordButton("Reset Position") }
            labeledRow("Widget screen") { recordButton("Main Display") }
        }
    }

    // MARK: Notifications

    private var notificationsPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("Notifications", "Please confirm the notifications in the top-right corner, because without them, we won't be able to send you reminders once the timers finish.")
            labeledRow("Allow Notifications") {
                Button("Request") { Task { await NotificationService.shared.requestIfNeeded() } }
                    .buttonStyle(.bordered)
            }
            Picker("Notifications style", selection: $settings.notificationStyle) {
                Text("Standard macOS notification").tag(0)
                Text("Blur screen notification").tag(1)
            }
            .pickerStyle(.radioGroup)
            toggleRow("Play notification sound", isOn: $settings.playNotificationSound)
            labeledRow("Test") {
                Button("Show test notification") {
                    let sample = TimerReminder(title: L("Call Alex"), duration: 1)
                    if settings.usesBlurScreenNotification {
                        ScreenNotificationPresenter.shared.present(timer: sample) { minutes in
                            timers.create(title: sample.title,
                                          duration: TimeInterval(minutes * 60),
                                          mode: sample.mode)
                        }
                    } else {
                        NotificationService.shared.fire(timer: sample, sound: settings.playNotificationSound)
                    }
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: Focus

    private var focusPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("Focus", "Stay concentrated with background sounds. Choose the noise or rhythm that helps you enter the flow state.")
            toggleRow("Play focus sound", isOn: $settings.playFocusSound)
            ForEach(Array(settings.soundNames.enumerated()), id: \.offset) { index, name in
                HStack {
                    Image(systemName: index == settings.soundIndex ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(index == settings.soundIndex ? Color.accentColor : Color.secondary)
                    Text(verbatim: name)
                    Spacer()
                    Button("Preview") { SoundManager.shared.play(.focus) }.buttonStyle(.borderless)
                }
                .onTapGesture { settings.soundIndex = index }
                Divider()
            }
        }
    }

    // MARK: About

    private var aboutPane: some View {
        VStack(spacing: 12) {
            Spacer(minLength: 12)
            AppGlyph(size: 92)
            Text("Anchor").font(.system(size: 22, weight: .bold))
            Text("Version \(appVersion)").font(.system(size: 12)).foregroundStyle(.secondary)
            Divider().padding(.vertical, 8)
            Text("The interface and interaction specifications come from public static binary analysis, runtime pixel measurement, onboarding video frame extraction and frame-by-frame animation recording of DeskMinder 2.1.1. All code and assets are independently authored.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 380)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: 通用行组件

    private func sectionHeader(_ title: LocalizedStringKey, _ subtitle: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 17, weight: .bold))
            Text(subtitle).font(.system(size: 13)).foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }

    private func labeledRow<A: View>(_ title: LocalizedStringKey, @ViewBuilder accessory: () -> A) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: 15))
                Spacer()
                accessory()
            }
            .padding(.vertical, 10)
            Divider()
        }
    }

    private func toggleRow(_ title: LocalizedStringKey, isOn: Binding<Bool>) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: 15))
                Spacer()
                Toggle("", isOn: isOn).labelsHidden()
            }
            .padding(.vertical, 8)
            Divider()
        }
    }

    /// 系统 Liquid Glass 按钮样式（macOS 26+），不再自绘白胶囊
    private func recordButton(_ title: LocalizedStringKey) -> some View {
        Button(title) { }
            .buttonStyle(.glass)
            .controlSize(.regular)
    }
}

enum SettingsTab: String, CaseIterable, Identifiable {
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
        case .general: return "gearshape"
        case .widget: return "plus.circle"
        case .notifications: return "app.badge"
        case .focus: return "circle.dashed"
        case .shortcuts: return "keyboard"
        case .about: return "info.circle"
        }
    }
}

/// 独立绘制的应用图形（绿色渐变圆角方 + 白色计时环 + 指针）
struct AppGlyph: View {
    var size: CGFloat = 92

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.36, green: 0.72, blue: 0.34),
                                              Color(red: 0.16, green: 0.50, blue: 0.24)],
                                     startPoint: .top, endPoint: .bottom))
            Circle()
                .stroke(Color.white.opacity(0.92), lineWidth: size * 0.075)
                .frame(width: size * 0.60, height: size * 0.60)
            Capsule()
                .fill(Color.white.opacity(0.94))
                .frame(width: size * 0.20, height: size * 0.075)
                .rotationEffect(.degrees(-28))
                .offset(x: size * 0.03, y: size * 0.02)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.18), radius: size * 0.06, y: size * 0.03)
    }
}

private struct ProPaywallView: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) var dismiss

    var body: some View {
        VStack(spacing: 14) {
            AppGlyph(size: 64)
            Text("Get PRO").font(.title2.bold())
            VStack(alignment: .leading, spacing: 7) {
                Label("Unlimited reminders and tasks", systemImage: "checkmark")
                Label("Keep track of all your timers history", systemImage: "checkmark")
                Label("Lifetime purchase forever", systemImage: "checkmark")
            }
            .font(.callout)
            Text("Local demo build: a real in-app purchase needs App Store Connect products and code signing.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Restore Purchases") { }
                Button("Unlock locally") { settings.isPro = true; dismiss() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(26)
        .frame(width: 390, height: 300)
    }
}
