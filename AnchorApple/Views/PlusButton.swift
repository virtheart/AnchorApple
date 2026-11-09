import SwiftUI

/// 1:1 对标 DeskMinder 收起态按钮。
/// 实测：42x36pt 连续圆角 16、RGB #0D0D0D 完全不透明、白色细线「+」、柔和外阴影。
/// 不使用 glassEffect / 深色半透明膜 / 白色描边高光——那些是之前颜色偏灰的原因。
struct PlusButton: View {
    /// VoiceOver 标签：跟随设置里的「默认创建类型」，不再固定说 New Reminder
    var accessibilityTitle: LocalizedStringKey = "New Reminder"
    let action: () -> Void

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: DMDesign.widgetCornerRadius, style: .continuous)
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                shape.fill(DMDesign.widgetFill)
                Image(systemName: "plus")
                    .font(.system(size: DMDesign.plusSize, weight: DMDesign.plusWeight))
                    .foregroundStyle(.white)
            }
            .frame(width: DMDesign.widgetSize.width, height: DMDesign.widgetSize.height)
            .shadow(color: DMDesign.shadowColor,
                    radius: DMDesign.shadowRadius,
                    x: 0,
                    y: DMDesign.shadowY)
            .contentShape(shape)
        }
        .buttonStyle(WidgetButtonStyle())
        .accessibilityLabel(accessibilityTitle)
    }
}

private struct WidgetButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? DMDesign.pressScale : 1)
            .animation(DMDesign.collapseAnimation, value: configuration.isPressed)
    }
}
