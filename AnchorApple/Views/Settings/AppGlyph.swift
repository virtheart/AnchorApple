import SwiftUI

/// 独立绘制的应用图形（绿色渐变圆角方 + 白色计时环 + 指针）。
/// 侧栏标识、关于页、会员弹窗共用同一份，避免三处各画一个。
struct AppGlyph: View {
    var size: CGFloat = 92

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.36, green: 0.72, blue: 0.34),
                                              Color(red: 0.16, green: 0.50, blue: 0.24)],
                                     startPoint: .top, endPoint: .bottom))
            Circle()
                .stroke(Color.white.opacity(0.92), lineWidth: size * 0.075)
                .frame(width: size * 0.60, height: size * 0.60)
            Capsule()
                .fill(Color.white.opacity(0.94))
                .frame(width: size * 0.20, height: size * 0.075)
                .rotationEffect(.degrees(-28))
                .offset(x: size * 0.03, y: size * 0.02)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.18), radius: size * 0.06, y: size * 0.03)
    }
}