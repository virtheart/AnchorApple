import SwiftUI

/// 已有圆环被新草稿挤向左侧时，中途先上凸再落回的抛物线让位。
///
/// 引导视频 1/60s 逐帧实测（已有 36 圆环时点 + 新建草稿）：
///   圆环 y: 265 → 261 → 259 → 257 → 257 → 259 → 261 → 263 → 265
///   圆环 x: 694 → 630 → 540 → 494 → 484 → 486 → 492 → 504（左移 210px，回弹 20px）
/// 峰值上凸 8px，约为圆环直径 84px 的 9.5%，形状是 4u(1-u)。
///
/// 关键实现点：SwiftUI 的 `withAnimation` 只插值「起终值」。
/// 若在 View 里写 `offset(y: -A * 4*u*(1-u))` 并让 u 从 0 动画到 1，
/// 起终都是 0，中间永远为 0，弧线画不出来。
/// 必须把 u 作为 `animatableData`，在每帧的 `effectValue` 里现算 4u(1-u)。
struct ArcLiftEffect: GeometryEffect {
    var progress: CGFloat
    var amplitude: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let u = max(0, min(1, progress))
        let lift = -amplitude * 4 * u * (1 - u)
        return ProjectionTransform(CGAffineTransform(translationX: 0, y: lift))
    }
}
