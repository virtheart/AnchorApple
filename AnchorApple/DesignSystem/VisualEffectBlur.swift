import SwiftUI
import AppKit

/// 对标 DeskMinder 二进制里的 VisualEffectBlur / MaskedVisualEffectBlur / tintView：
/// 它并没有用 SwiftUI 的 glassEffect，而是自封装 NSVisualEffectView，
/// 再叠一层 tintView 把材质压暗成深灰玻璃（onboarding 视频里可透出壁纸纹理）。
struct VisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var tintAlpha: CGFloat = DMGlass.baseGlassTintAlpha
    var overlayAlpha: CGFloat = DMGlass.baseGlassOverlayAlpha
    var cornerRadius: CGFloat = 0
    /// Frozen Blur：把 NSVisualEffectView 置为 .inactive，材质停止跟随背景实时更新。
    /// 默认 false，只有 widgetGlass 会按「小组件效果」设置打开它；
    /// 全屏提醒的 .underWindowBackground + 纵向蒙版刻意不受这个开关影响。
    var frozen: Bool = false
    /// 纵向 alpha 蒙版：[(alpha, location)]，location 0 = 底部、1 = 顶部。
    /// 对标全屏提醒的 `MaskedVisualEffectBlur` + `maskImageName` —— 模糊不是整屏均匀，
    /// 而是底部实、往上渐隐到透明。传 nil 就是均匀材质。
    var verticalFade: [(CGFloat, CGFloat)]? = nil

    func makeNSView(context: Context) -> GlassContainerView {
        let view = GlassContainerView()
        view.apply(material: material,
                   blendingMode: blendingMode,
                   tintAlpha: tintAlpha,
                   overlayAlpha: overlayAlpha,
                   cornerRadius: cornerRadius,
                   verticalFade: verticalFade,
                   frozen: frozen)
        return view
    }

    func updateNSView(_ view: GlassContainerView, context: Context) {
        view.apply(material: material,
                   blendingMode: blendingMode,
                   tintAlpha: tintAlpha,
                   overlayAlpha: overlayAlpha,
                   cornerRadius: cornerRadius,
                   verticalFade: verticalFade,
                   frozen: frozen)
    }
}

final class GlassContainerView: NSView {
    private let effectView = NSVisualEffectView()
    private let tintView = NSView()
    private let overlayView = NSView()
    private var currentRadius: CGFloat = 0
    private var currentTint: CGFloat = 0
    private var currentOverlay: CGFloat = 0
    private var fade: [(CGFloat, CGFloat)]?
    private var fadeSignature: [CGFloat] = []
    private var maskCacheSize: NSSize = .zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        effectView.state = .active
        for sub in [effectView, tintView, overlayView] {
            sub.wantsLayer = true
            sub.autoresizingMask = [.width, .height]
            addSubview(sub)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(material: NSVisualEffectView.Material,
               blendingMode: NSVisualEffectView.BlendingMode,
               tintAlpha: CGFloat,
               overlayAlpha: CGFloat,
               cornerRadius: CGFloat,
               verticalFade: [(CGFloat, CGFloat)]? = nil,
               frozen: Bool = false) {
        effectView.material = material
        effectView.blendingMode = blendingMode
        effectView.state = frozen ? .inactive : .active
        currentTint = tintAlpha
        currentOverlay = overlayAlpha
        currentRadius = cornerRadius
        let newSignature = (verticalFade ?? []).flatMap { [$0.0, $0.1] }
        if newSignature != fadeSignature {
            fadeSignature = newSignature
            maskCacheSize = .zero          // 蒙版内容变了，必须重画
        }
        fade = verticalFade
        applyLayers()
        updateMask()
    }

    /// layer 背景色必须在 wantsLayer 已生效后设置，否则整层 tint 会静默丢失，
    /// 材质就退化成亮灰——这是第一版胶囊颜色偏白的根因。
    private func applyLayers() {
        for sub in [effectView, tintView, overlayView] {
            sub.wantsLayer = true
            sub.layer?.cornerRadius = currentRadius
            sub.layer?.masksToBounds = true
        }
        tintView.layer?.backgroundColor = NSColor(calibratedWhite: 0.03, alpha: currentTint).cgColor
        overlayView.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: currentOverlay).cgColor
        layer?.cornerRadius = currentRadius
        layer?.masksToBounds = true
    }

    override func layout() {
        super.layout()
        for sub in [effectView, tintView, overlayView] { sub.frame = bounds }
        applyLayers()
        updateMask()
    }

    /// 生成一张竖直渐变图作为 `NSVisualEffectView.maskImage`。
    /// 用 AppKit 自己的 mask 而不是 SwiftUI 的 `.mask()`：behindWindow 材质一旦被
    /// 丢进 SwiftUI 的离屏合成就取不到后方内容（会退化成死灰），而 maskImage 是
    /// 材质自身支持的能力，模糊照常、只是被裁掉的部分露出清晰桌面。
    private func updateMask() {
        guard let fade, bounds.width > 2, bounds.height > 2 else {
            effectView.maskImage = nil
            maskCacheSize = .zero
            return
        }
        if maskCacheSize == bounds.size, effectView.maskImage != nil { return }

        let size = bounds.size
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil,
                                  width: Int(size.width),
                                  height: Int(size.height),
                                  bitsPerComponent: 8,
                                  bytesPerRow: 0,
                                  space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return }
        ctx.clear(CGRect(origin: .zero, size: size))
        // CGContext 原点在左下：start = 底部，end = 顶部
        let colors = fade.map { NSColor.white.withAlphaComponent($0.0).cgColor } as CFArray
        let locations = fade.map { $0.1 }
        guard let gradient = CGGradient(colorsSpace: cs, colors: colors, locations: locations) else { return }
        ctx.drawLinearGradient(gradient,
                               start: .zero,
                               end: CGPoint(x: 0, y: size.height),
                               options: [])
        guard let cg = ctx.makeImage() else { return }
        effectView.maskImage = NSImage(cgImage: cg, size: size)
        maskCacheSize = size
    }
}

// MARK: - 统一玻璃表面（冗余清理 B 档）

extension VisualEffectBlur {
    /// widget 深色玻璃的唯一参数入口。材质 / 混合模式 / tint / overlay 的取值是
    /// 逐点像素标定出来的（见 DESIGN_SPEC §6），原先在 4 个 SwiftUI 视图里各写一遍，
    /// 改一处漏一处就会颜色漂移，故收归到这里。
    /// 注意：全屏提醒用 `.underWindowBackground` + 纵向蒙版，刻意不走这里。
    /// `WidgetEffect` 的真实接线点：Liquid Glass 用标定的动态 .hudWindow；
    /// Frozen Blur 把材质定格（.inactive）并稍微压暗 tint。
    /// WidgetScaleRoot 已 @ObservedObject 订阅 AppSettings，所以设置一改，
    /// 整棵 widget 视图树重算，这里会带着新的 frozen 值重新构造。
    static func widgetGlass(cornerRadius: CGFloat) -> VisualEffectBlur {
        let frozen = AppSettings.shared.widgetEffect == .frozenBlur
        return VisualEffectBlur(material: .hudWindow,
                                blendingMode: .behindWindow,
                                tintAlpha: DMDesign.glassTintAlpha
                                    + (frozen ? DMDesign.frozenGlassTintBoost : 0),
                                overlayAlpha: DMDesign.glassOverlayAlpha,
                                cornerRadius: cornerRadius,
                                frozen: frozen)
    }
}

/// 胶囊 / 按钮形态：背景 → 裁剪 → 1pt 描边，三段顺序固定。
/// **阴影刻意不放在这里**：GlassPill 的到期时刻预览气泡必须挂在裁剪之后、
/// 阴影之前，让外层投影连气泡一起罩住；调用方按原顺序自行追加 `.shadow`。
struct GlassCapsule<S: Shape>: ViewModifier {
    let shape: S
    let blurCornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .background(VisualEffectBlur.widgetGlass(cornerRadius: blurCornerRadius))
            .clipShape(shape)
            .overlay(shape.stroke(DMDesign.pillStroke, lineWidth: 1))
    }
}

/// 气泡形态：裁剪只作用于玻璃背景，内容不被裁，也没有描边；blur 圆角恒为 0。
/// 圆角 / 尾巴形状由调用方给，与胶囊形态的「整块内容一起裁」不同。
struct GlassBubble<S: Shape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        content.background(
            VisualEffectBlur.widgetGlass(cornerRadius: 0)
                .clipShape(shape)
        )
    }
}

extension View {
    func glassCapsule<S: Shape>(shape: S, blurCornerRadius: CGFloat) -> some View {
        modifier(GlassCapsule(shape: shape, blurCornerRadius: blurCornerRadius))
    }

    func glassBubble<S: Shape>(shape: S) -> some View {
        modifier(GlassBubble(shape: shape))
    }
}
