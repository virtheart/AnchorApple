import SwiftUI

/// 应用标识图形：与 Windows 端共用同一枚 logo（蓝色渐变卡片 + 白色对勾 + 右下角时钟徽章）。
/// 侧栏标识、关于页、会员弹窗共用同一份，避免三处各画一个。
struct AppGlyph: View {
    var size: CGFloat = 92

    var body: some View {
        Image("BrandLogo")
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.18), radius: size * 0.06, y: size * 0.03)
    }
}
