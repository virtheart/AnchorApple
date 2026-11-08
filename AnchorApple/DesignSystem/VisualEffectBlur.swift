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

    func makeNSView(context: Context) -> GlassContainerView {
        let view = GlassContainerView()
        view.apply(material: material,
                   blendingMode: blendingMode,
                   tintAlpha: tintAlpha,
                   overlayAlpha: overlayAlpha,
                   cornerRadius: cornerRadius)
        return view
    }

    func updateNSView(_ view: GlassContainerView, context: Context) {
        view.apply(material: material,
                   blendingMode: blendingMode,
                   tintAlpha: tintAlpha,
                   overlayAlpha: overlayAlpha,
                   cornerRadius: cornerRadius)
    }
}

final class GlassContainerView: NSView {
    private let effectView = NSVisualEffectView()
    private let tintView = NSView()
    private let overlayView = NSView()
    private var currentRadius: CGFloat = 0
    private var currentTint: CGFloat = 0
    private var currentOverlay: CGFloat = 0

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
               cornerRadius: CGFloat) {
        effectView.material = material
        effectView.blendingMode = blendingMode
        currentTint = tintAlpha
        currentOverlay = overlayAlpha
        currentRadius = cornerRadius
        applyLayers()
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
    }
}
