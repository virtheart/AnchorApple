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
                   verticalFade: verticalFade)
        return view
    }

    func updateNSView(_ view: GlassContainerView, context: Context) {
        view.apply(material: material,
                   blendingMode: blendingMode,
                   tintAlpha: tintAlpha,
                   overlayAlpha: overlayAlpha,
                   cornerRadius: cornerRadius,
                   verticalFade: verticalFade)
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
               verticalFade: [(CGFloat, CGFloat)]? = nil) {
        effectView.material = material
        effectView.blendingMode = blendingMode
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
