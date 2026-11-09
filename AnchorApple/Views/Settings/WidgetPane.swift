import SwiftUI
import AppKit

/// 小组件页：显隐 / 布局 / 声触反馈。
struct WidgetPane: View {
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Hide in Fullscreen", isOn: $settings.hideInFullscreen)
                Toggle("Always on Desktop", isOn: $settings.alwaysOnDesktop)
                Toggle("Animate Tray", isOn: $settings.animateTray)
            } header: {
                Text("Widget")
            }

            Section {
                LabeledContent("Default Type") {
                    Picker("", selection: $settings.defaultCreationType) {
                        Text("Reminder").tag(0)
                        Text("Task").tag(1)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 160)
                }
                LabeledContent("Widget Effect") {
                    Picker("", selection: $settings.widgetEffect) {
                        ForEach(WidgetEffect.allCases) { effect in
                            Text(effect.title).tag(effect)
                        }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 190)
                }
                LabeledContent("Monitor") {
                    Picker("", selection: monitorBinding) {
                        ForEach(Self.screenNames, id: \.self) { name in
                            Text(verbatim: name).tag(name)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .frame(width: 190)
                }
                LabeledContent("Position") {
                    Picker("", selection: $settings.widgetPosition) {
                        ForEach(WidgetPosition.allCases) { position in
                            Text(position.title).tag(position)
                        }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 190)
                }
                SizeSlider(value: $settings.widgetSize)
            } header: {
                Text("Layout")
            }

            Section {
                Toggle(isOn: audioHapticsBinding) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Audio-Haptic Experiences")
                        Text("Adds tactile feedback on newer MacBook trackpads and sound while stretching the widget.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }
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
}

/// 尺寸滑杆：标题在上、滑杆撑满、两端标注在下 —— 与系统设置「程序坞大小」一致。
/// `labelsHidden()` 是必须的，否则 Form 会给 Slider 留出左侧标签列，滑杆被挤到右半边。
private struct SizeSlider: View {
    @Binding var value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Size")
            Slider(value: $value, in: 0.8...1.2).labelsHidden()
            HStack {
                Text("Small")
                Spacer()
                Text("Large")
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
    }
}