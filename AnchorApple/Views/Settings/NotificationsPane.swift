import SwiftUI

/// 通知页：通知样式 / 声音 / 全屏提醒。
struct NotificationsPane: View {
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        Form {
            Section {
                VStack(spacing: 12) {
                    LaptopIllustration()
                    Picker("", selection: notificationStyleBinding) {
                        Text("Blur Screen").tag(0)
                        Text("Regular").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 200)
                }
                .frame(maxWidth: .infinity)
            } header: {
                Text("Notifications Style")
            } footer: {
                Text("Experience a sleek, consistent notification display that works even when Focus mode is enabled and notifications are restricted.")
            }

            Section {
                LabeledContent("Custom Sound") {
                    HStack(spacing: 10) {
                        Button {
                            if settings.playNotificationSound { SoundManager.shared.play(.notification) }
                        } label: {
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(.tint)
                        }
                        .buttonStyle(.plain)
                        .disabled(!settings.playNotificationSound)
                        Toggle("", isOn: $settings.playNotificationSound)
                            .labelsHidden()
                            // LabeledContent 内容位里的 Toggle 会退化成复选框，显式要开关
                            .toggleStyle(.switch)
                    }
                }
            } header: {
                Text("Sound")
            }

            Section {
                Toggle("Auto-close after 10 sec", isOn: $settings.autoCloseNotification)
                LabeledContent("Appearance") {
                    Picker("", selection: $settings.fullScreenAppearance) {
                        ForEach(FullScreenAppearance.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 190)
                }
                LabeledContent("Show On") {
                    Picker("", selection: $settings.screenTarget) {
                        ForEach(ScreenTarget.allCases) { target in
                            Text(target.title).tag(target)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .frame(width: 190)
                }
            } header: {
                Text("Full Screen")
            } footer: {
                Text("Auto follows the system appearance; Dark and Light stay fixed.")
            }
        }
    }

    /// 界面上是 Blur Screen | Regular 两段；内部仍沿用 0=系统通知 / 1=全屏虚化
    private var notificationStyleBinding: Binding<Int> {
        Binding(get: { settings.usesBlurScreenNotification ? 0 : 1 },
                set: { settings.notificationStyle = ($0 == 0) ? 1 : 0 })
    }
}

/// 线稿 MacBook + 屏幕里的通知条，纯 Shape 绘制（不引入位图）
private struct LaptopIllustration: View {
    var body: some View {
        let line = Color.primary.opacity(0.28)
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(line, lineWidth: 1.2)
                .frame(width: 208, height: 112)
                .offset(y: -6)

            UnevenRoundedRectangle(bottomLeadingRadius: 3, bottomTrailingRadius: 3)
                .fill(line)
                .frame(width: 40, height: 6)
                .offset(y: -59)

            VStack(spacing: 5) {
                Capsule().fill(Color.primary.opacity(0.22)).frame(width: 62, height: 6)
                Capsule().fill(Color.primary.opacity(0.14)).frame(width: 44, height: 5)
                Capsule().fill(Color.primary.opacity(0.14)).frame(width: 30, height: 5)
            }
            .offset(y: 6)

            ZStack {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Color.primary.opacity(0.10))
                    .frame(width: 250, height: 7)
                Capsule()
                    .fill(Color.primary.opacity(0.18))
                    .frame(width: 34, height: 3)
            }
            .offset(y: 52)
        }
        .frame(height: 130)
    }
}