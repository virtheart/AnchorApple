import SwiftUI

/// 每个圆环在容器坐标系里的中心 x（悬停提示要按圆环位置摆尾巴 + 做边缘夹取）
struct RingCentersKey: PreferenceKey {
    static var defaultValue: [UUID: CGFloat] = [:]
    static func reduce(value: inout [UUID: CGFloat], nextValue: () -> [UUID: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

/// 对标提交（回车 / ↑）后的白色进度圆环：
/// 深色内圆 + 白色粗描边（剩余比例，顶部留缺口）+ 剩余分钟数。
/// hover 时右上角浮出小 × 可删除，同时由外层绘制「标题 · 剩余时间」气泡提示
/// （对标 `_hoveredTimerId` + `TooltipShape`，不是系统 tooltip）。
struct CountdownRing: View {
    let timer: TimerReminder
    let now: Date
    var onDelete: () -> Void
    /// 点圆环 = 暂停 / 继续（悬停右上角的 × 仍然只负责删除）
    var onTogglePause: () -> Void = {}
    var onHoverChange: (Bool) -> Void = { _ in }

    @State private var hovered = false

    private var remainingFraction: CGFloat {
        guard timer.duration > 0 else { return 0 }
        return CGFloat(min(1, max(0.02, timer.remaining(at: now) / timer.duration)))
    }
    private var minutes: Int { Int(ceil(timer.remaining(at: now) / 60)) }

    var body: some View {
        ZStack {
            Circle().fill(Color(white: 0.13))
            Circle().stroke(Color.white.opacity(0.22),
                           lineWidth: DMDesign.countdownRingLineWidth)
            Circle()
                .trim(from: 0, to: remainingFraction)
                .stroke(timer.state == .paused ? Color.white.opacity(0.45) : Color.white,
                        style: StrokeStyle(lineWidth: DMDesign.countdownRingLineWidth,
                                           lineCap: .round))
                .rotationEffect(.degrees(-90))
            if timer.state == .paused {
                Image(systemName: "pause.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
            } else {
                Text("\(minutes)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: DMDesign.countdownRingSize, height: DMDesign.countdownRingSize)
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
        .contentShape(Circle())
        .onTapGesture { onTogglePause() }
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: RingCentersKey.self,
                                       value: [timer.id: proxy.frame(in: .named("widgetSpace")).midX])
            }
        )
        .onHover { inside in
            hovered = inside
            onHoverChange(inside)
        }
        .overlay(alignment: .topTrailing) {
            if hovered {
                Button(action: onDelete) {
                    Image(systemName: "xmark")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 13, height: 13)
                        .background(Circle().fill(Color(white: 0.35)))
                }
                .buttonStyle(.plain)
                .offset(x: 4, y: -4)
            }
        }
    }
}
