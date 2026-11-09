import SwiftUI
import AppKit
import Combine

/// 设置窗口：6 个 Tab，逐页按对标 DeskMinder 真实截图还原
/// （窗口基准 550x532pt、左右边距 32.5pt、行高 48pt、大标题 26pt）。
struct SettingsRootView: View {
    @EnvironmentObject var timers: TimerManager
    @EnvironmentObject var settings: AppSettings
    @ObservedObject private var lang = LanguageManager.shared
    /// 「与 Apple 提醒事项同步」的授权 / 同步结果反馈
    @ObservedObject private var remindersSync = RemindersSyncService.shared

    /// 用 AppStorage 而不是 @State：语言切换会让整棵子树换 id 重建，
    /// @State 会丢，存在 defaults 里才能切完语言仍停在原来的 Tab。
    @AppStorage("settingsTab") private var selectionRaw = SettingsTab.shortcuts.rawValue
    private var selection: SettingsTab {
        get { SettingsTab(rawValue: selectionRaw) ?? .shortcuts }
        nonmutating set { selectionRaw = newValue.rawValue }
    }

    @State private var showPro = false
    /// 全局快捷键录制器
    @StateObject private var recorder = ShortcutRecorder()

    /// 交给 AppDelegate 把窗口高度调到当前页签的自然高度（对标截图每页高度不同）
    var onPaneHeightChange: ((CGFloat) -> Void)?


    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider().opacity(0.5)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) { pane }
                    .padding(.horizontal, SettingsMetrics.hPadding)
                    .padding(.top, selection.topPadding)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 背景交给窗口的 NSGlassEffectView（Liquid Glass），这里保持透明
        .background(Color.clear)
        .sheet(isPresented: $showPro) { ProPaywallView() }
        .background(KeyCaptureHost(recorder: recorder).frame(width: 0, height: 0))
        .onChange(of: selection) { _, tab in onPaneHeightChange?(tab.windowHeight) }
        .onAppear { onPaneHeightChange?(selection.windowHeight) }
    }

    // MARK: 工具栏（图标在上、文字在下，选中浅色块）

    private var toolbar: some View {
        HStack(spacing: 0) {
            ForEach(SettingsTab.allCases) { tab in
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { selection = tab }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.icon).font(.system(size: 19, weight: .regular))
                        Text(tab.title).font(.system(size: 12, weight: .regular))
                    }
                    .frame(width: 84, height: 44)
                    .foregroundStyle(selection == tab ? Color.accentColor : Color.primary.opacity(0.85))
                    .background {
                        if selection == tab {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(.regularMaterial)
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Color.primary.opacity(0.08), lineWidth: 1))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 0)
        .padding(.bottom, 6)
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

    // MARK: General（对标截图：Launch at Login / Sync with Apple Reminders）

    private var generalPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(label: "Language") {
                Picker("", selection: languageBinding) {
                    Text("Follow System").tag(AppLanguage.system)
                    // 语言名用各自的母语写法，不随界面语言翻译
                    Text(verbatim: "English").tag(AppLanguage.english)
                    Text(verbatim: "简体中文").tag(AppLanguage.chinese)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.regular)
                .frame(width: 160)
            }

            SettingsRow(label: "Launch at Login") {
                SettingsSwitch(isOn: $settings.launchAtLogin)
            }

            SettingsRow(label: "Menu Bar Mode") {
                SettingsSwitch(isOn: $settings.menuBarMode)
            }
            RowHint(text: "Hide the widget from your desktop and open it using a shortcut whenever needed.")

            SettingsRow(label: "Sync with Apple Reminders", showsDivider: false) {
                HStack(spacing: 10) {
                    Button("Sync Now") { remindersSync.syncNow() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!settings.syncWithReminders)
                    SettingsSwitch(isOn: $settings.syncWithReminders)
                }
            }
            RowHint(text: "Synchronizing with Apple Reminders will allow you to send reminders to your Apple Watch, iPhone, or iPad.")
            if settings.syncWithReminders, let status = remindersSync.statusMessage {
                Text(status)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 10)
            }

            HStack(spacing: 10) {
                Text(planText).font(.system(size: 13))
                Spacer()
                if !settings.isPro {
                    Button("Get PRO") { showPro = true }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            .padding(.top, 4)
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
        VStack(alignment: .leading, spacing: 0) {
            // 标题行右侧带「Hide in fullscreen」勾选
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Text("Widget").font(.system(size: SettingsMetrics.sectionTitleSize, weight: .bold))
                    Spacer()
                    MutedLabel(text: "Hide in fullscreen")
                    SettingsCheckbox(isOn: $settings.hideInFullscreen)
                }
                .frame(height: SettingsMetrics.rowHeight)
                SettingsDivider()
            }

            SettingsRow(label: "Always on Desktop") {
                SettingsSwitch(isOn: $settings.alwaysOnDesktop)
            }

            SettingsRow(label: "Animate Tray") {
                SettingsSwitch(isOn: $settings.animateTray)
            }

            SettingsRow(label: "Default Type") {
                Picker("", selection: $settings.defaultCreationType) {
                    Text("Reminder").tag(0)
                    Text("Task").tag(1)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 165)
            }

            SettingsRow(label: "Widget Effect") {
                Picker("", selection: $settings.widgetEffect) {
                    ForEach(WidgetEffect.allCases) { effect in
                        Text(effect.title).tag(effect)
                    }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 195)
            }

            SettingsRow(label: "Monitor") {
                Picker("", selection: monitorBinding) {
                    ForEach(Self.screenNames, id: \.self) { name in
                        Text(verbatim: name).tag(name)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.regular)
                .frame(width: 195)
            }

            SettingsRow(label: "Position") {
                Picker("", selection: $settings.widgetPosition) {
                    ForEach(WidgetPosition.allCases) { position in
                        Text(position.title).tag(position)
                    }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 195)
            }

            SettingsRow(label: "Size") {
                LabelledSlider(value: $settings.widgetSize)
            }

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Audio-Haptic Experiences")
                        .font(.system(size: SettingsMetrics.rowLabelSize))
                    Text("Adds tactile feedback on newer MacBook trackpads and sound while stretching the widget.")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                SettingsSwitch(isOn: audioHapticsBinding)
            }
            .padding(.top, 14)
        }
    }

    private var audioHapticsBinding: Binding<Bool> {
        Binding(get: { settings.audioHapticsEnabled },
                set: { settings.audioHapticsEnabled = $0 })
    }

    /// 屏幕名列表：外接显示器 + 内建屏
    private static var screenNames: [String] {
        let names = NSScreen.screens.map(\.localizedName)
        return names.isEmpty ? ["Main Display"] : names
    }

    /// 首次使用（monitorName 为空）时显示当前主屏，选中后写入具体名字
    private var monitorBinding: Binding<String> {
        Binding(get: {
            let names = Self.screenNames
            if names.contains(settings.monitorName) { return settings.monitorName }
            return NSScreen.main?.localizedName ?? names.first ?? "Main Display"
        }, set: { settings.monitorName = $0 })
    }

    // MARK: Notifications

    private var notificationsPane: some View {
        VStack(spacing: 0) {
            LaptopIllustration()
                .padding(.top, 6)

            HStack(spacing: 8) {
                Text("Notifications style")
                    .font(.system(size: SettingsMetrics.sectionTitleSize, weight: .semibold))
                Image(systemName: "eye.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.tint)
            }
            .padding(.top, 4)

            Picker("", selection: notificationStyleBinding) {
                Text("Blur Screen").tag(0)
                Text("Regular").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 200)
            .padding(.top, 12)

            Text("Experience a sleek, consistent notification display that works even when Focus mode is enabled and notifications are restricted.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 380)
                .padding(.top, 16)

            SettingsDivider().padding(.top, 22)

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("Custom sound")
                        .font(.system(size: SettingsMetrics.sectionTitleSize, weight: .semibold))
                    Button {
                        if settings.playNotificationSound { SoundManager.shared.play(.notification) }
                    } label: {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.tint)
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 12)
                    SettingsSwitch(isOn: $settings.playNotificationSound)
                }
                .frame(height: SettingsMetrics.rowHeight)
                SettingsDivider()
            }

            HStack(spacing: 8) {
                Text("Auto-close after 10 sec")
                    .font(.system(size: SettingsMetrics.sectionTitleSize, weight: .semibold))
                Spacer(minLength: 12)
                SettingsSwitch(isOn: $settings.autoCloseNotification)
            }
            .frame(height: SettingsMetrics.rowHeight)

            HStack(spacing: 8) {
                Text("Full Screen Appearance")
                    .font(.system(size: SettingsMetrics.sectionTitleSize, weight: .semibold))
                Spacer(minLength: 12)
                Picker("", selection: $settings.fullScreenAppearance) {
                    ForEach(FullScreenAppearance.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 195)
            }
            .frame(height: SettingsMetrics.rowHeight)
            RowHint(text: "Auto follows the system appearance; Dark and Light stay fixed.")

            HStack(spacing: 8) {
                Text("Show On")
                    .font(.system(size: SettingsMetrics.sectionTitleSize, weight: .semibold))
                Spacer(minLength: 12)
                Picker("", selection: $settings.screenTarget) {
                    ForEach(ScreenTarget.allCases) { target in
                        Text(target.title).tag(target)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.regular)
                .frame(width: 195)
            }
            .frame(height: SettingsMetrics.rowHeight)
        }
        .frame(maxWidth: .infinity)
    }

    /// 截图里是 Blur Screen | Regular 两段；内部仍沿用 0=系统通知 / 1=全屏虚化
    private var notificationStyleBinding: Binding<Int> {
        Binding(get: { settings.usesBlurScreenNotification ? 0 : 1 },
                set: { settings.notificationStyle = ($0 == 0) ? 1 : 0 })
    }

    // MARK: Focus

    private var focusPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            PaneHeader(title: "Focus Mode",
                       subtitle: "Works great for ADHD to boost productivity.")

            HStack {
                Text("Sounds")
                    .font(.system(size: SettingsMetrics.sectionTitleSize, weight: .bold))
                Spacer()
                SettingsSwitch(isOn: $settings.playFocusSound)
            }
            .padding(.top, 24)

            Text("Stay concentrated with background sounds. Choose the noise or rhythm that helps you enter the flow state.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)

            HStack(spacing: 9.5) {
                ForEach(FocusSound.allCases) { sound in
                    FocusSoundCard(sound: sound,
                                   isSelected: settings.soundIndex == sound.rawValue,
                                   isEnabled: settings.playFocusSound) {
                        settings.soundIndex = sound.rawValue
                        SoundManager.shared.play(sound.asset)
                    }
                }
            }
            .padding(.top, 16)

            SettingsDivider().padding(.top, 26)

            HStack(spacing: 7) {
                Text("Display full text in the widget")
                    .font(.system(size: SettingsMetrics.rowLabelSize))
                MutedLabel(text: "(only for Tasks)")
                Spacer(minLength: 8)
                SettingsSwitch(isOn: $settings.displayFullText)
            }
            .frame(height: SettingsMetrics.rowHeight)

            WidgetPreviewStrip()
                .padding(.top, 16)
        }
    }

    // MARK: Shortcuts

    private var shortcutsPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("General Shortcuts")
                    .font(.system(size: SettingsMetrics.sectionTitleSize, weight: .bold))
                Text("Click the button to start recording the shortcut.")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
            .padding(.bottom, 10)

            SettingsRow(label: "Open Widget") {
                hotKeyButton(.openWidget)
            }
            SettingsRow(label: "Cancel Last Reminder") { hotKeyButton(.cancelLastReminder) }

            VStack(alignment: .leading, spacing: 3) {
                Text("Fast Shortcuts")
                    .font(.system(size: SettingsMetrics.sectionTitleSize, weight: .bold))
                Text("Shortcuts for quickly creating reminders with a selected time.")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 26)
            .padding(.bottom, 10)

            ForEach(settings.fastShortcuts.indices, id: \.self) { index in
                fastRow(index: index)
            }
        }
    }

    private func fastRow(index: Int) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                TextField("", value: Binding(
                    get: {
                        settings.fastShortcuts.indices.contains(index)
                            ? settings.fastShortcuts[index].minutes : 5
                    },
                    set: { newValue in
                        guard settings.fastShortcuts.indices.contains(index) else { return }
                        settings.fastShortcuts[index].minutes = max(1, min(999, newValue))
                    }
                ), format: .number)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.center)
                    .font(.system(size: 14))
                    .frame(width: 74, height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
                Text("min timer").font(.system(size: SettingsMetrics.rowLabelSize))
                Spacer()
                // 与 Open Widget 共用同一套录制器；未设置时显示 "Not set"
                hotKeyButton(.fast(index))
            }
            .frame(height: SettingsMetrics.rowHeight)
            SettingsDivider()
        }
    }

    // MARK: 全局快捷键录制

    /// 快捷键行的按钮：显示当前绑定，点击进入录制
    private func hotKeyButton(_ which: HotKeyTarget) -> some View {
        HStack(spacing: 10) {
            if recorder.isRecording && recorder.target == which {
                Text("Press keys…")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            Button {
                recorder.startRecording(for: which)
            } label: {
                // 读 revision 是为了在绑定变化后让这段视图重新求值
                Text(recorder.currentDisplay(which))
                    .font(.system(size: 13, weight: .medium))
                    .monospaced()
                    .id(recorder.bindingRevision)
            }
            .buttonStyle(.glass)
            .controlSize(.regular)
            .disabled(recorder.isRecording && recorder.target == which)
        }
        .onReceive(recorder.$captured.compactMap { $0 }) { binding in
            // captured 一有值就写回设置并退出录制
            guard let target = recorder.target else { return }
            recorder.finishRecording(binding, for: target)
        }
    }

    // MARK: About

    private var aboutPane: some View {
        VStack(spacing: 0) {
            AppGlyph(size: 98)
                .shadow(color: Color.green.opacity(0.35), radius: 22)
                .padding(.top, 6)

            HStack(spacing: 8) {
                Text("Anchor").font(.system(size: 26, weight: .bold))
                Text(verbatim: settings.isPro ? "PRO" : "FREE")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.10)))
            }
            .padding(.top, 16)

            Text("Version \(appVersion)")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .padding(.top, 6)

            Text("© 2026 Anchor. All Rights Reserved.")
                .font(.system(size: 13))
                .foregroundStyle(.tertiary)
                .padding(.top, 4)

            SettingsDivider().padding(.top, 22)

            Text("We're a small team, and your support helps us grow. Enjoying the app? Leave a review and share your feedback or ideas by email.")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 400)
                .padding(.vertical, 22)

            SettingsDivider()

            HStack(spacing: 10) {
                Button {
                    NSWorkspace.shared.open(AppLinks.website)
                } label: {
                    HStack(spacing: 4) {
                        Text("Visit our Website")
                        Image(systemName: "arrow.up.forward.square")
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(.tint)
                }
                .buttonStyle(.plain)

                Spacer()

                aboutButton("App Review") {
                    NSWorkspace.shared.open(AppLinks.website)
                }
                aboutButton("Contact us") {
                    NSWorkspace.shared.open(AppLinks.supportMail)
                }
            }
            .padding(.top, 18)
        }
        .frame(maxWidth: .infinity)
    }

    private func aboutButton(_ title: LocalizedStringKey,
                             action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 13))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.primary.opacity(0.10))
            )
    }
}

/// 把录制用的 key capture view 塞进 SwiftUI 视图树，
/// 它才能拿到 first responder 收到真实按键。
struct KeyCaptureHost: NSViewRepresentable {
    let recorder: ShortcutRecorder

    func makeNSView(context: Context) -> NSView {
        let view = recorder.captureView
        view.frame = .zero
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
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

    /// 窗口高度：对标截图每个页签高度不同（这里是「对标高度 + 工具栏差值 + 我们的额外行」）
    var windowHeight: CGFloat {
        switch self {
        case .general: return 356
        case .widget: return 524
        case .notifications: return 604
        case .focus: return 552
        case .shortcuts: return 560
        case .about: return 512
        }
    }

    /// 内容区顶部留白（对标逐页实测：General 24 / Widget 10 / Focus 34 …）
    var topPadding: CGFloat {
        switch self {
        case .general: return 24
        case .widget: return 10
        case .notifications: return 30
        case .focus: return 34
        case .shortcuts: return 26
        case .about: return 26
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
    @State private var selected: MembershipPlan = .lifetimePro

    var body: some View {
        VStack(spacing: 0) {
            AppGlyph(size: 56)
            Text("Anchor PRO").font(.title2.bold())
                .padding(.top, 8)
            Text("Unlimited reminders, full history and every advanced feature.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 4)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10)],
                      spacing: 10) {
                ForEach(MembershipPlan.allCases) { plan in
                    planCard(plan)
                }
            }
            .padding(.top, 16)

            Text("Account login and in-app purchase are coming soon. Plans can be activated on our website for now.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)

            HStack(spacing: 10) {
                Button("Restore Purchases") { openWebsite() }
                Button("Continue on the Web") { openWebsite() }
                    .buttonStyle(.borderedProminent)
                if settings.isPro {
                    Text("PRO unlocked")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }
            .padding(.top, 14)

            #if DEBUG
            // 正式构建不出现：账号 / 支付上线前只用于本地调试
            Button("Unlock locally (debug)") {
                settings.isPro = true
                dismiss()
            }
            .buttonStyle(.plain)
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .padding(.top, 10)
            #endif
        }
        .padding(24)
        .frame(width: 470, height: 520)
    }

    private func planCard(_ plan: MembershipPlan) -> some View {
        Button { selected = plan } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(plan.title)
                        .font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 4)
                    if let badge = plan.badge {
                        Text(badge)
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                    }
                }
                Text(plan.price)
                    .font(.system(size: 20, weight: .bold))
                Text(plan.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected == plan
                          ? Color.accentColor.opacity(0.12)
                          : Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(selected == plan
                            ? Color.accentColor.opacity(0.70)
                            : Color.primary.opacity(0.10),
                            lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func openWebsite() {
        NSWorkspace.shared.open(AppLinks.website)
    }
}
