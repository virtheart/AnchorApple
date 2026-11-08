import SwiftUI

/// 对标提交（回车 / ↑）后的白色进度圆环：
/// 深色内圆 + 白色粗描边（剩余比例，顶部留缺口）+ 剩余分钟数。
/// hover 显示「标题 · 剩余时间」tooltip，右上角出现小 × 可删除。
struct CountdownRing: View {
    let timer: TimerReminder
    let now: Date
    var onDelete: () -> Void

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
                .stroke(Color.white,
                        style: StrokeStyle(lineWidth: DMDesign.countdownRingLineWidth,
                                           lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(minutes)")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
        }
        .frame(width: DMDesign.countdownRingSize, height: DMDesign.countdownRingSize)
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
        .onHover { hovered = $0 }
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
        .help("\(timer.title) · \(TimerReminder.mmss(timer.remaining(at: now)))")
    }
}
