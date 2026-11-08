import SwiftUI
import AppKit

/// 对标 DeskMinder 的 RubberShape / RubberTimerBlock：
/// 拉伸时胶囊两端保持 36pt 全高，中间平滑收窄，形成「骨头 / 橡皮糖」形。
///
/// 逐帧实测（CGWindowListCreateImage + 中线垂直扫描，窗口 2x 像素）：
///   dx=0    中间高 72px(36pt)  -> 平直胶囊
///   dx=+75  中间高 67px
///   dx=+205 中间高 58px
///   dx=+350 中间高 50px(25pt) -> 每侧收窄 5.5pt = 0.306 * r，随后饱和
/// 故 pinch = min(0.31, dx/1100)，中间每侧内收 pinch*r。
struct RubberShape: Shape {
    var pinch: CGFloat = 0

    var animatableData: CGFloat {
        get { pinch }
        set { pinch = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height, r = h / 2
        guard w > 2 * r, h > 0 else { return Capsule().path(in: rect) }

        let span = w - 2 * r
        let k: CGFloat = 0.5523                 // 三次贝塞尔近似四分之一圆
        // 贝塞尔中点位移 = 0.75 * dip，故反推控制点偏移
        let dip = 1.333 * min(max(pinch, 0), 1) * r
        let c = span * 0.28

        var p = Path()
        p.move(to: CGPoint(x: r, y: 0))
        // 上边界：两端全高，中间内收
        p.addCurve(to: CGPoint(x: w - r, y: 0),
                   control1: CGPoint(x: r + c, y: dip),
                   control2: CGPoint(x: w - r - c, y: dip))
        // 右端半圆
        p.addCurve(to: CGPoint(x: w, y: r),
                   control1: CGPoint(x: w - r + r * k, y: 0),
                   control2: CGPoint(x: w, y: r - r * k))
        p.addCurve(to: CGPoint(x: w - r, y: h),
                   control1: CGPoint(x: w, y: r + r * k),
                   control2: CGPoint(x: w - r + r * k, y: h))
        // 下边界
        p.addCurve(to: CGPoint(x: r, y: h),
                   control1: CGPoint(x: w - r - c, y: h - dip),
                   control2: CGPoint(x: r + c, y: h - dip))
        // 左端半圆
        p.addCurve(to: CGPoint(x: 0, y: r),
                   control1: CGPoint(x: r - r * k, y: h),
                   control2: CGPoint(x: 0, y: r + r * k))
        p.addCurve(to: CGPoint(x: r, y: 0),
                   control1: CGPoint(x: 0, y: r - r * k),
                   control2: CGPoint(x: r - r * k, y: 0))
        p.closeSubpath()
        return p
    }
}

/// 拉伸手柄的光标状态机（对标：hover 小手 / 按下捏住 / 离开还原）。
/// 用 NSCursor.set() 而不是 cursor rect：widget 是 layer 8 的非激活 NSPanel，
/// cursor rect 在这种窗口上不会稳定触发。
enum StretchCursor {
    static func hover() { NSCursor.openHand.set() }
    static func grabbing() { NSCursor.closedHand.set() }
    static func reset() { NSCursor.arrow.set() }
}
