import SwiftUI

// MARK: - 设置页通用排版
//
// 按对标截图还原，实际取值以本文件与 DMDesign 为准：
// 窗口基准 550x532pt（DMDesign.settingsSize）、左右边距 32.5pt、行高 48pt、
// 分隔线 1px@10%、页面大标题 26pt。

enum SettingsMetrics {
    static let hPadding: CGFloat = 32.5
    static let rowHeight: CGFloat = 48
    static let pageTitleSize: CGFloat = 26
    static let subtitleSize: CGFloat = 15
    static let rowLabelSize: CGFloat = 15
    static let sectionTitleSize: CGFloat = 17
    static let cardHeight: CGFloat = 81
    static let cardRadius: CGFloat = 12
}

/// 分隔线：比 Divider() 更淡，和截图一致
struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.10))
            .frame(height: 1)
    }
}

/// 页面级标题 + 说明（Focus Mode / Works great for ADHD…）
struct PaneHeader: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: SettingsMetrics.pageTitleSize, weight: .bold))
            Text(subtitle)
                .font(.system(size: SettingsMetrics.subtitleSize))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 一行「标签 + 右侧控件」，行高对齐截图
struct SettingsRow<Accessory: View>: View {
    let label: LocalizedStringKey
    var showsDivider = true
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(label).font(.system(size: SettingsMetrics.rowLabelSize))
                Spacer(minLength: 12)
                accessory()
            }
            .frame(height: SettingsMetrics.rowHeight)
            if showsDivider { SettingsDivider() }
        }
    }
}

/// 行内的灰色副标签（Animate Tray / (only for Tasks) 这类）
struct MutedLabel: View {
    let text: LocalizedStringKey
    var body: some View {
        Text(text)
            .font(.system(size: SettingsMetrics.rowLabelSize))
            .foregroundStyle(.secondary)
    }
}

/// 行下方的说明文字（Sync with Apple Reminders 这类）
struct RowHint: View {
    let text: LocalizedStringKey
    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 12)
    }
}

// MARK: - 开关 / 勾选框
//
// 自己画而不是用系统 Toggle：SDK 27 起的系统开关变成了「液态玻璃小方块」，
// 对标（旧 SDK 编译的 DeskMinder）是经典胶囊 + 白色圆钮，这里按截图 1:1 还原。

struct SettingsSwitch: View {
    @Binding var isOn: Bool

    private let trackWidth: CGFloat = 52
    private let trackHeight: CGFloat = 26
    private let knob: CGFloat = 22

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) { isOn.toggle() }
        } label: {
            Capsule(style: .continuous)
                .fill(isOn ? Color.accentColor : Color.primary.opacity(0.20))
                .frame(width: trackWidth, height: trackHeight)
                .overlay(
                    Circle()
                        .fill(Color.white)
                        .shadow(color: .black.opacity(0.18), radius: 1, y: 0.5)
                        .frame(width: knob, height: knob)
                        .offset(x: isOn ? (trackWidth - trackHeight) / 2 : -(trackWidth - trackHeight) / 2)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}

struct SettingsCheckbox: View {
    @Binding var isOn: Bool

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.12)) { isOn.toggle() }
        } label: {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isOn ? Color.accentColor : Color.clear)
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(isOn ? Color.clear : Color.primary.opacity(0.35), lineWidth: 1.2)
                )
                .overlay(
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .opacity(isOn ? 1 : 0)
                )
                .frame(width: 22, height: 22)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Focus 音效卡片

struct FocusSoundCard: View {
    let sound: FocusSound
    let isSelected: Bool
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: sound.symbol)
                    .font(.system(size: 19, weight: .regular))
                Text(sound.title)
                    .font(.system(size: 13, weight: .regular))
            }
            .frame(maxWidth: .infinity)
            .frame(height: SettingsMetrics.cardHeight)
            .foregroundStyle(isSelected && isEnabled ? Color.primary : Color.secondary)
            .background(
                RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous)
                    .fill(isSelected && isEnabled ? Color.primary.opacity(0.06) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous)
                    .stroke(isSelected && isEnabled ? Color.accentColor.opacity(0.65)
                                                    : Color.primary.opacity(0.12),
                            lineWidth: 1)
            )
            .opacity(isEnabled ? 1 : 0.55)
            .contentShape(RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }
}

// MARK: - Notifications 页的笔记本插图

/// 对标截图里的线稿 MacBook + 屏幕里的通知条，纯 Shape 绘制（不引入位图）
struct LaptopIllustration: View {
    var body: some View {
        let line = Color.primary.opacity(0.28)
        ZStack {
            // 屏幕
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(line, lineWidth: 1.2)
                .frame(width: 208, height: 112)
                .offset(y: -6)

            // 刘海
            UnevenRoundedRectangle(bottomLeadingRadius: 3, bottomTrailingRadius: 3)
                .fill(line)
                .frame(width: 40, height: 6)
                .offset(y: -59)

            // 屏幕里的通知条
            VStack(spacing: 5) {
                Capsule().fill(Color.primary.opacity(0.22)).frame(width: 62, height: 6)
                Capsule().fill(Color.primary.opacity(0.14)).frame(width: 44, height: 5)
                Capsule().fill(Color.primary.opacity(0.14)).frame(width: 30, height: 5)
            }
            .offset(y: 6)

            // 底座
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
        .frame(height: 140)
    }
}

// MARK: - Focus 页底部的 widget 预览

/// 截图中把真实 widget 的样子嵌在设置页里：圆形「+」+ 一条带分钟数徽标的胶囊
struct WidgetPreviewStrip: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.05))
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(Color.black)
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .regular))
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

// MARK: - 带 Small / Large 标注的尺寸滑杆

struct LabelledSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = 0.8...1.2

    var body: some View {
        HStack(spacing: 8) {
            Text("Small")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            Slider(value: $value, in: range)
                .controlSize(.small)
                .frame(width: 150)
            Text("Large")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
    }
}
