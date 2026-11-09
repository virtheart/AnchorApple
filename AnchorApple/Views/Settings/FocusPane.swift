import SwiftUI

/// 专注页：背景音 / 小组件文本显示。
struct FocusPane: View {
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Sounds", isOn: $settings.playFocusSound)
                HStack(spacing: 10) {
                    ForEach(FocusSound.allCases) { sound in
                        FocusSoundCard(sound: sound,
                                       isSelected: settings.soundIndex == sound.rawValue,
                                       isEnabled: settings.playFocusSound) {
                            settings.soundIndex = sound.rawValue
                            SoundManager.shared.play(sound.asset)
                        }
                    }
                }
            } header: {
                Text("Focus Mode")
            } footer: {
                Text("Works great for ADHD to boost productivity. Choose the noise or rhythm that helps you enter the flow state.")
            }

            Section {
                Toggle("Display full text in the widget", isOn: $settings.displayFullText)
                WidgetPreviewStrip()
            } header: {
                Text("Widget")
            }
        }
    }
}

/// 四张音效卡片（对标系统设置「外观」页的缩略图选择格）
private struct FocusSoundCard: View {
    let sound: FocusSound
    let isSelected: Bool
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: sound.symbol)
                    .font(.system(size: 18))
                Text(sound.title)
                    .font(.system(size: 12))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 72)
            .foregroundStyle(isSelected && isEnabled ? Color.primary : Color.secondary)
            .background(
                RoundedRectangle(cornerRadius: DMDesign.settingsCardRadius, style: .continuous)
                    .fill(isSelected && isEnabled ? Color.accentColor.opacity(0.12)
                                                  : Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DMDesign.settingsCardRadius, style: .continuous)
                    .stroke(isSelected && isEnabled ? Color.accentColor.opacity(0.65)
                                                    : Color.primary.opacity(0.10),
                            lineWidth: 1)
            )
            .opacity(isEnabled ? 1 : 0.55)
            .contentShape(RoundedRectangle(cornerRadius: DMDesign.settingsCardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }
}

/// 把真实 widget 的样子嵌在设置页里：圆形「+」+ 一条带分钟数徽标的胶囊
private struct WidgetPreviewStrip: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.05))
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(DMDesign.widgetFill)
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .light))
                        .foregroundStyle(.white)
                }
                .frame(width: 42, height: 42)

                HStack(spacing: 8) {
                    Text("Write blog post")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                    Text("25 min")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.white.opacity(0.18)))
                }
                .padding(.leading, 14)
                .padding(.trailing, 10)
                .frame(height: 44)
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color.black.opacity(0.55))
                        .overlay(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .stroke(Color.white.opacity(0.10), lineWidth: 1)
                        )
                )
            }
        }
        .frame(height: 72)
    }
}