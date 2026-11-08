import SwiftUI
import AppKit

/// 对标 DeskMinder 的 `TooltipShape`（二进制类型名实证）+ `ArrowDirection`。
/// 圆角矩形 + 一个三角形尾巴，尾巴贴在顶边（气泡在元素下方）或底边（气泡在上方）。
///
/// 尾巴不是居中固定死，而是按被指向元素的中心 x 摆放（对标截图里气泡偏在
/// 圆环左侧、尾巴落在圆环正下方），并用 `tailInset` 夹在本体范围内，避免
/// 尾巴跑到圆角外面。
struct TooltipShape: Shape {
    enum Arrow { case up, down }

    var arrow: Arrow = .up
    var radius: CGFloat = DMDesign.tooltipRadius
    var tailWidth: CGFloat = DMDesign.tooltipTailWidth
    var tailHeight: CGFloat = DMDesign.tooltipTailHeight
    /// 尾尖相对本形左边的 x（本形坐标系）
    var tailX: CGFloat?

    func path(in rect: CGRect) -> Path {
        let tailH = tailHeight
        let body = arrow == .up
            ? CGRect(x: rect.minX, y: rect.minY + tailH, width: rect.width, height: rect.height - tailH)
            : CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - tailH)

        var path = Path(roundedRect: body, cornerRadius: radius, style: .continuous)

        let clamped = min(max(tailX ?? body.midX, body.minX + radius + tailWidth / 2),
                          body.maxX - radius - tailWidth / 2)
        let half = tailWidth / 2
        var tail = Path()
        if arrow == .up {
            tail.move(to: CGPoint(x: clamped - half, y: body.minY + 0.5))
            tail.addLine(to: CGPoint(x: clamped, y: rect.minY))
            tail.addLine(to: CGPoint(x: clamped + half, y: body.minY + 0.5))
        } else {
            tail.move(to: CGPoint(x: clamped - half, y: body.maxY - 0.5))
            tail.addLine(to: CGPoint(x: clamped, y: rect.maxY))
            tail.addLine(to: CGPoint(x: clamped + half, y: body.maxY - 0.5))
        }
        tail.closeSubpath()
        path.addPath(tail)
        return path
    }
}

/// 悬停圆环时的「标题 · 剩余时间」提示（对标截图：深色玻璃气泡 + 白字 + 细分隔点）。
struct RingTooltip: View {
    let title: String
    let time: String
    var arrow: TooltipShape.Arrow = .up

    private var textWidth: CGFloat {
        let font = NSFont.systemFont(ofSize: DMDesign.tooltipFontSize, weight: .medium)
        let body = "\(title)  ·  \(time)" as NSString
        return ceil(body.size(withAttributes: [.font: font]).width)
    }
    /// 气泡宽度按内容算（供外层做边缘夹取）
    var width: CGFloat {
        min(DMDesign.tooltipMaxWidth, textWidth + 20)
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: DMDesign.tooltipFontSize, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
            Text("·")
                .font(.system(size: DMDesign.tooltipFontSize, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
            Text(time)
                .font(.system(size: DMDesign.tooltipFontSize, weight: .medium))
                .foregroundStyle(.white.opacity(0.88))
                .monospacedDigit()
        }
        .padding(.horizontal, 10)
        .frame(height: DMDesign.tooltipHeight + DMDesign.tooltipTailHeight)
        .frame(maxWidth: DMDesign.tooltipMaxWidth)
        .background(
            VisualEffectBlur(material: .hudWindow,
                             blendingMode: .behindWindow,
                             tintAlpha: DMDesign.glassTintAlpha,
                             overlayAlpha: DMDesign.glassOverlayAlpha,
                             cornerRadius: 0)
            .clipShape(TooltipShape(arrow: arrow))
        )
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
        .allowsHitTesting(false)
    }
}

/// 手动输入时间时，胶囊上方浮出的到期时刻预览（对标截图 "20:46"）。
/// 实测是**没有尾巴**的纯圆角矩形（不同于悬停提示的 TooltipShape）。
struct TimePreviewBubble: View {
    let date: Date

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    var body: some View {
        Text(Self.formatter.string(from: date))
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .monospacedDigit()
            .frame(width: DMDesign.timePreviewSize.width,
                   height: DMDesign.timePreviewSize.height)
            .background(
                VisualEffectBlur(material: .hudWindow,
                                 blendingMode: .behindWindow,
                                 tintAlpha: DMDesign.glassTintAlpha,
                                 overlayAlpha: DMDesign.glassOverlayAlpha,
                                 cornerRadius: 0)
                .clipShape(RoundedRectangle(cornerRadius: DMDesign.timePreviewRadius,
                                            style: .continuous))
            )
            .shadow(color: .black.opacity(0.28), radius: 5, y: 2)
            .allowsHitTesting(false)
    }
}
