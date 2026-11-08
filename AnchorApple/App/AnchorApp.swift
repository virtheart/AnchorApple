import SwiftUI
import AppKit

@main
struct AnchorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        // 主窗口由 AppKit NSPanel 管理（对标 DeskMinder.FocusablePanel），
        // 这里保留一个空 Settings scene 让 SwiftUI 生命周期完整。
        Settings { EmptyView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let timers = TimerManager.shared
    private let settings = AppSettings.shared
    private let bridge = WidgetBridge()
    private var widget: WidgetWindowController?
    private var settingsWindow: NSWindow?
    private var historyWindow: NSWindow?
    /// 右键菜单挂在 widget 窗口上（不再用菜单栏图标入口）
    private var widgetMenu: NSMenu?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        // 先把语言查找层装好，再建任何窗口/菜单
        LanguageManager.shared.bootstrap()
        LanguageManager.shared.onChange = { [weak self] in self?.syncWindowTitles() }

        widget = WidgetWindowController(timers: timers, settings: settings, bridge: bridge)
        // Widget 页改了 Monitor / Position 就重新摆一次
        settings.onLayoutChange = { [weak widget] in widget?.applyLayout() }
        bridge.openSettings = { [weak self] in self?.openSettings() }
        bridge.openHistory = { [weak self] in self?.openHistory() }
        widget?.show()

        installWidgetContextMenu()
        timers.start()
        warmUp()
        // 调试开关：便于在设计校验时直接打开设置窗口截图
        // （`open -n App.app --args --show-settings`，也支持 ANCHOR_SHOW_SETTINGS=1 环境变量）
        let wantsSettings = ProcessInfo.processInfo.environment["ANCHOR_SHOW_SETTINGS"] == "1"
            || CommandLine.arguments.contains("--show-settings")
        if wantsSettings {
            openSettings()
        }
    }

    /// 预热：把首次点击的冷启动开销（SF Symbols / 音频解码）从动画首帧前移。
    /// 实测未预热首次点击响应 ~137ms，预热后 ~48ms，与对标 47ms 一致。
    private func warmUp() {
        for name in ["plus", "xmark", "clock", "pause.fill", "trash"] {
            _ = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        }
        SoundManager.shared.warmUp()
    }

    func applicationWillTerminate(_ notification: Notification) {
        timers.stop()
    }

    // MARK: 右键菜单（对标 DeskMinder 的右键入口，取代菜单栏图标）

    /// 菜单挂在 widget 窗口上，右键即弹出。
    /// 用系统 NSMenu —— macOS 26 起系统菜单本身就是 Liquid Glass 材质，
    /// 自绘反而会退化成旧样式。
    private func installWidgetContextMenu() {
        guard let widget else { return }
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        widgetMenu = menu
        widget.panel.contentView?.menu = menu
        widget.contextMenu = { [weak self] in self?.widgetMenu }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        addItem(menu, L("Settings"), #selector(openSettingsAction), "")
        addItem(menu, L("History"), #selector(openHistoryAction), "")

        // 剩余额度是说明性文字，不可点（对标 "You have 0 reminders left"）
        let quota = settings.isPro
            ? L("PRO — unlimited reminders")
            : L("You have %lld reminders left", max(0, DMDesign.freeTimerLimit - timers.active.count))
        let quotaItem = NSMenuItem(title: quota, action: nil, keyEquivalent: "")
        quotaItem.isEnabled = false
        menu.addItem(quotaItem)

        menu.addItem(.separator())

        let onDesktop = NSMenuItem(title: L("Always on Desktop"),
                                   action: #selector(toggleAlwaysOnDesktop),
                                   keyEquivalent: "")
        onDesktop.target = self
        onDesktop.state = settings.alwaysOnDesktop ? .on : .off
        menu.addItem(onDesktop)

        menu.addItem(.separator())
        addItem(menu, L("Quit"), #selector(quit), "q")
    }

    private func addItem(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
    }

    /// 语言切换后，已打开的窗口标题要跟着改（AppKit 标题不参与 SwiftUI 重建）
    private func syncWindowTitles() {
        settingsWindow?.title = L("Settings")
        historyWindow?.title = L("History")
    }

    @objc private func toggleAlwaysOnDesktop() {
        settings.alwaysOnDesktop.toggle()
    }

    @objc private func openSettingsAction() { openSettings() }

    @objc private func openHistoryAction() { openHistory() }

    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: 独立窗口

    /// Liquid Glass 窗口：`NSGlassEffectView` 作为窗口内容根，标题栏透明、
    /// 窗口自身不绘制背景——完全交给系统的玻璃材质（macOS 26 起的官方外观）。
    private func makeGlassWindow(size: NSSize) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable,
                                          .fullSizeContentView],
                              backing: .buffered,
                              defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.center()

        let glass = NSGlassEffectView()
        glass.style = .regular
        glass.cornerRadius = 0            // 圆角交给窗口自身的遮罩
        // 玻璃本身很透，背后如果是花哨的窗口内容会顶上文字；
        // 用一层低透明度的窗口背景色「压底」，这是系统玻璃面板的常见做法。
        glass.tintColor = NSColor.windowBackgroundColor.withAlphaComponent(0.10)
        glass.autoresizingMask = [.width, .height]
        window.contentView = glass
        return window
    }

    /// 把 SwiftUI 内容放进玻璃窗口的 contentView 区域
    private func host<V: View>(_ view: V, in window: NSWindow, size: NSSize) {
        guard let glass = window.contentView as? NSGlassEffectView else { return }
        // 套一层 LocalizedRoot：切语言时整棵子树换 id 重建，文案立即生效
        let hosting = NSHostingView(rootView: LocalizedRoot { view })
        // 全尺寸内容视图：填满玻璃（含标题栏区域），SwiftUI 内部自己留标题栏高度
        hosting.frame = glass.bounds
        hosting.autoresizingMask = [.width, .height]
        // 内容自身要透明，否则会把玻璃盖住
        hosting.wantsLayer = true
        glass.contentView = hosting
    }

    private func openSettings() {
        if settingsWindow == nil {
            let size = DMDesign.settingsSize
            let window = makeGlassWindow(size: size)
            window.title = L("Settings")
            // 对标截图里每个页签的窗口高度不同，切页时连窗口一起调整
            let root = SettingsRootView(onPaneHeightChange: { [weak window] height in
                guard let window else { return }
                // 等这一帧的 SwiftUI 布局结束再改窗口尺寸，否则承载视图会按旧高度重新居中
                DispatchQueue.main.async {
                    var frame = window.frame
                    let top = frame.maxY
                    frame.size.height = height
                    frame.origin.y = top - height
                    window.setFrame(frame, display: true, animate: false)
                }
            })
            .environmentObject(timers)
            .environmentObject(settings)
            host(root, in: window, size: size)
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func openHistory() {
        if historyWindow == nil {
            let size = CGSize(width: 560, height: 460)
            let window = makeGlassWindow(size: size)
            window.title = L("History")
            host(HistoryWindowView()
                    .environmentObject(timers)
                    .environmentObject(settings),
                 in: window, size: size)
            historyWindow = window
        }
        historyWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
