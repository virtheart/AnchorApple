import AppKit
import SwiftUI
import Combine

/// 视图与窗口控制器之间的桥。
/// 实测对标：容器窗口恒为 800x106，胶囊展开不改变窗口尺寸。
@MainActor
final class WidgetBridge: ObservableObject {
    weak var controller: WidgetWindowController?
    /// 胶囊内标题输入框激活（失焦自动收起，对标 CollapseWidgetOnFocusLoss）
    @Published var isEditing = false
    /// 正在拉伸手柄调整时长，此时抑制窗口拖拽
    @Published var isStretching = false
    /// 光标在拉伸手柄热区内。AppKit 的 local monitor 早于 SwiftUI DragGesture 收到
    /// mouseDown，必须此刻就禁止窗口拖拽，否则窗口被拖走会让 translation 错乱。
    var hoveringStretchHandle = false

    /// 对标 `_isWindowInUpperHalf`：决定悬停提示气泡朝下还是朝上。
    var isWindowInUpperHalf: Bool {
        guard let panel = controller?.panel,
              let screen = panel.screen ?? NSScreen.main else { return true }
        return panel.frame.midY > screen.frame.midY
    }
}

/// 对标 DeskMinder.FocusablePanel：无边框、透明、可成为 key 的 NSPanel。
@MainActor
final class WidgetPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: NSRect(origin: .zero, size: DMDesign.containerSize),
                   styleMask: [.borderless, .fullSizeContentView],
                   backing: .buffered,
                   defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false                       // 阴影由 SwiftUI 视图绘制，实测更柔和
        level = DMDesign.windowLevel            // CGWindowLayer = 8，不是 screenSaver(1000)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isMovableByWindowBackground = false     // 用自定义拖拽，系统拖拽会被菜单栏限制
        isRestorable = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
    }
}

@MainActor
final class WidgetWindowController {
    let panel = WidgetPanel()
    private let bridge: WidgetBridge
    private let settings: AppSettings
    private var dragMonitor: Any?
    private var rightClickMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var dragStart: (mouse: NSPoint, origin: NSPoint)?
    private var didDrag = false
    /// 右键菜单内容由 AppDelegate 提供（要读写 TimerManager / AppSettings）
    var contextMenu: (() -> NSMenu?)?

    /// 容器高度 106、按钮高度 36，按钮垂直居中，顶部透明留白 35pt
    private var buttonInset: CGFloat {
        (DMDesign.containerSize.height - DMDesign.widgetSize.height) / 2
    }

    init(timers: TimerManager, settings: AppSettings, bridge: WidgetBridge) {
        self.settings = settings
        self.bridge = bridge
        let root = LocalizedRoot(rebuildOnChange: false) {
            WidgetScaleRoot(settings: settings) {
                WidgetRootView(bridge: bridge)
                    .environmentObject(timers)
                    .environmentObject(settings)
            }
        }
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: DMDesign.containerSize)
        panel.contentView = hosting
        // 预热 NSVisualEffectView：材质首次实例化约 40ms，会推迟展开动画首帧。
        // 放一个几乎不可见的实例，让 CoreUI 在启动期完成初始化。
        let warmGlass = GlassContainerView(frame: NSRect(x: 0, y: 0, width: 2, height: 2))
        warmGlass.apply(material: .hudWindow,
                        blendingMode: .behindWindow,
                        tintAlpha: DMDesign.glassTintAlpha,
                        overlayAlpha: DMDesign.glassOverlayAlpha,
                        cornerRadius: 1)
        warmGlass.alphaValue = 0.001
        hosting.addSubview(warmGlass)
        positionAtLaunch()
        installDragMonitor()
        installRightClickMonitor()
        installFocusObserver()
        bridge.controller = self
    }

    deinit {
        if let dragMonitor { NSEvent.removeMonitor(dragMonitor) }
        if let rightClickMonitor { NSEvent.removeMonitor(rightClickMonitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
    }

    func show() { panel.orderFrontRegardless() }
    func hide() { panel.orderOut(nil) }
    /// 桌面 widget 的显隐统一由 controller 管，AnchorApp 不再直接碰 panel
    var isVisible: Bool { panel.isVisible }

    /// 只让面板成为 key window，保证标题输入框能拿到键盘焦点；不改变 frame
    func focus() {
        panel.makeKey()
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 启动落点：按钮顶边距可视区顶边 launchTopGap(49pt)
    private func positionAtLaunch() {
        let size = DMDesign.containerSize
        #if DEBUG
        // 视觉对标调试：把 widget 放到与对标相同的屏幕位置，保证玻璃后方内容一致。
        // ANCHOR_WIDGET_TOPLEFT="505,631" 使用 CGWindow bounds 的左上原点坐标。
        // 仅 DEBUG 生效，Release 不会因为环境变量被挪走。
        if let spec = ProcessInfo.processInfo.environment["ANCHOR_WIDGET_TOPLEFT"],
           let comma = spec.firstIndex(of: ","),
           let x = Double(spec[..<comma]),
           let topY = Double(spec[spec.index(after: comma)...]) {
            let screenH = NSScreen.main?.frame.maxY ?? 1112
            panel.setFrameOrigin(NSPoint(x: x, y: screenH - topY - size.height))
            return
        }
        #endif
        if settings.widgetPosition != .custom {
            applyLayout()
            return
        }
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1512, height: 950)
        let origin = NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.maxY - DMDesign.launchTopGap - size.height + buttonInset
        )
        panel.setFrameOrigin(origin)
    }

    /// 按设置页的 Monitor / Position 重新摆放（换屏 + 贴顶/贴底；Custom 只处理换屏）
    func applyLayout() {
        let size = DMDesign.containerSize
        let screen = NSScreen.screens.first { $0.localizedName == settings.monitorName }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen else { return }
        let visible = screen.visibleFrame

        switch settings.widgetPosition {
        case .top:
            panel.setFrameOrigin(NSPoint(
                x: visible.midX - size.width / 2,
                y: visible.maxY - DMDesign.launchTopGap - size.height + buttonInset
            ))
        case .bottom:
            panel.setFrameOrigin(NSPoint(
                x: visible.midX - size.width / 2,
                y: visible.minY + DMDesign.launchTopGap - buttonInset
            ))
        case .custom:
            // 换了屏幕就把窗口挪到目标屏顶部，否则保持用户拖到的位置
            if panel.screen !== screen {
                panel.setFrameOrigin(NSPoint(
                    x: visible.midX - size.width / 2,
                    y: visible.maxY - DMDesign.launchTopGap - size.height + buttonInset
                ))
            }
        }
    }

    // MARK: 拖拽

    private func installDragMonitor() {
        dragMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            self?.trackDrag(event)
            return event
        }
    }

    private func trackDrag(_ event: NSEvent) {
        guard !bridge.isStretching else { dragStart = nil; return }
        guard event.window === panel else { return }

        switch event.type {
        case .leftMouseDown:
            // 胶囊右侧「|||」热区（窗口内点坐标；容器 800x106，手柄中心 ~476pt）
            let loc = event.locationInWindow
            let inHandle = loc.x > 452 && loc.x < 500 && loc.y > 28 && loc.y < 78
            if inHandle || bridge.hoveringStretchHandle || bridge.isStretching {
                dragStart = nil
                return
            }
            dragStart = (NSEvent.mouseLocation, panel.frame.origin)
            didDrag = false

        case .leftMouseDragged:
            guard let start = dragStart else { return }
            let mouse = NSEvent.mouseLocation
            let dx = mouse.x - start.mouse.x
            let dy = mouse.y - start.mouse.y
            if !didDrag && hypot(dx, dy) < 4 { return }
            didDrag = true

            var origin = NSPoint(x: start.origin.x + dx, y: start.origin.y + dy)
            if let screen = panel.screen ?? NSScreen.main {
                let visible = screen.visibleFrame
                // 上下照旧贴边限制：顶部留 dragTopGap，底部不越过可视区
                let maxWindowTop = visible.maxY - DMDesign.dragTopGap + buttonInset
                origin.y = min(origin.y, maxWindowTop - panel.frame.height)
                origin.y = max(origin.y, visible.minY)
                // 左右不再按「窗口边界」裁：面板是 800pt 宽的透明容器，
                // 窗口整块留在屏内会让小widget 在离边缘近 400pt 的地方就停住。
                // 现在只保证「widget 中心不出屏」——左右可以一路拖到贴边，
                // 又不至于整条拖丢到屏幕外找不回来。
                let half = panel.frame.width / 2
                let centerX = origin.x + half
                if centerX < visible.minX { origin.x = visible.minX - half }
                if centerX > visible.maxX { origin.x = visible.maxX - half }
            }
            panel.setFrameOrigin(origin)

        default:
            dragStart = nil
        }
    }

    // MARK: 右键菜单

    /// `NSView.menu` 在 SwiftUI 承载视图里会被吞掉（SwiftUI 自己处理右键），
    /// 所以用本地事件监视器兜底：只在 widget 窗口内、且提供了菜单时才接管。
    private func installRightClickMonitor() {
        rightClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown]) { [weak self] event in
            guard let self,
                  event.window === self.panel,
                  let view = self.panel.contentView,
                  let menu = self.contextMenu?() else { return event }
            NSMenu.popUpContextMenu(menu, with: event, for: view)
            return nil
        }
    }

    // MARK: 失焦收起（对标 CollapseWidgetOnFocusLoss）

    private func installFocusObserver() {
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            // 把 weak 放进 Task 的捕获列表，避免在并发闭包里引用可变 self
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.settings.collapseOnFocusLoss, self.bridge.isEditing else { return }
                self.bridge.isEditing = false
            }
        }
    }
}

/// Widget 页的 Size 滑杆：整体缩放内容。
/// 锚点居中、只影响绘制与命中测试的变换，容器坐标系（800x106）与拖拽/拉伸逻辑不变。
struct WidgetScaleRoot<Content: View>: View {
    @ObservedObject var settings: AppSettings
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .scaleEffect(settings.widgetSize, anchor: .center)
    }
}
