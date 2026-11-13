import SwiftUI

/// 通用页：语言 / 启动 / Apple 提醒事项 / 套餐。
struct GeneralPane: View {
    @EnvironmentObject var settings: AppSettings
    @ObservedObject private var lang = LanguageManager.shared
    @ObservedObject private var remindersSync = RemindersSyncService.shared
    @ObservedObject private var entitlements = Entitlements.shared
    /// 用 AppStorage 而不是 @State：额度用尽时由 AppDelegate 跨窗口拉起付费墙
    @AppStorage("showProPaywall") private var showPro = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Language") {
                    Picker("", selection: languageBinding) {
                        Text("Follow System").tag(AppLanguage.system)
                        // 语言名用各自的母语写法，不随界面语言翻译
                        Text(verbatim: "English").tag(AppLanguage.english)
                        Text(verbatim: "简体中文").tag(AppLanguage.chinese)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .frame(width: 150)
                }
            }

            Section {
                Toggle("Launch at Login", isOn: $settings.launchAtLogin)
                Toggle("Menu Bar Mode", isOn: $settings.menuBarMode)
            } header: {
                Text("Startup")
            } footer: {
                Text("Hide the widget from your desktop and open it using a shortcut whenever needed.")
            }

            Section {
                LabeledContent("Sync with Apple Reminders") {
                    HStack(spacing: 10) {
                        Button("Sync Now") { remindersSync.syncNow() }
                            .controlSize(.small)
                            .disabled(!settings.syncWithReminders)
                        Toggle("", isOn: $settings.syncWithReminders)
                            .labelsHidden()
                    }
                }
            } header: {
                Text("Apple Reminders")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Synchronizing with Apple Reminders will allow you to send reminders to your Apple Watch, iPhone, or iPad.")
                    if settings.syncWithReminders, let status = remindersSync.statusMessage {
                        Text(status)
                    }
                }
            }

            Section {
                LabeledContent {
                    if !entitlements.isPro {
                        Button("Get PRO") { showPro = true }
                            .controlSize(.small)
                    }
                } label: {
                    Text(verbatim: entitlements.isPro
                         ? L("PRO unlocked")
                         : L("Free — %lld active reminders", entitlements.freeActiveLimit))
                }
                if !entitlements.isPro {
                    LabeledContent("Active reminders") {
                        Text(verbatim: "\(TimerManager.shared.activeCount) / \(entitlements.activeLimit.map(String.init) ?? "∞")")
                    }
                }
            } header: {
                Text("Plan")
            } footer: {
                Text("Free accounts can keep a limited number of active reminders. PRO removes the limit.")
            }
        }
        .sheet(isPresented: $showPro) { ProPaywallView() }
    }

    private var languageBinding: Binding<AppLanguage> {
        Binding(get: { lang.language }, set: { lang.select($0) })
    }
}