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
    /// 菜单栏模式的状态项（对标宣传页 "Menu bar Mode"）
    private var menuBar: MenuBarController?
    /// 全局热键管理器（唤出 widget）
    private let hotKeys = GlobalHotKeyManager()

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

        // 菜单栏状态项常驻（对标宣传页：菜单栏里显示图标 + 剩余分钟数 + 悬停提示）
        let menuBar = MenuBarController(timers: timers, settings: settings)
        menuBar.onOpenSettings = { [weak self] in self?.openSettings() }
        menuBar.onOpenHistory = { [weak self] in self?.openHistory() }
        menuBar.onToggleAlwaysOnDesktop = { [weak self] in
            guard let self else { return }
            self.settings.alwaysOnDesktop.toggle()
            self.syncWidgetVisibility()
        }
        menuBar.onQuit = { NSApp.terminate(nil) }
        menuBar.quotaText = { [weak self] in
            guard let self else { return "" }
            return self.settings.isPro
                ? L("PRO — unlimited reminders")
                : L("You have %lld reminders left",
                     max(0, DMDesign.freeTimerLimit - self.timers.active.count))
        }
        menuBar.onRevealWidget = { [weak self] in self?.toggleWidgetVisibility() }
        // 点菜单栏图标 = 等价于点桌面 widget 的「+ / ×」按钮：
        // 没有草稿 → 新建一条并展开输入框；已有草稿 → 取消它（与 widget 的按钮语义一致）。
        menuBar.onCreateReminder = { [weak self] in
            guard let self else { return }
            if let draft = self.timers.draft {
                self.timers.delete(id: draft.id)
                return
            }
            self.revealWidget()
            self.timers.createDefault()
        }
        self.menuBar = menuBar
        menuBar.applyEnabled(true)

        // 「菜单栏模式」只控制桌面 widget 的显隐：开启后桌面干净，靠菜单栏 + 快捷键唤出
        settings.onMenuBarModeChange = { [weak self] in self?.syncWidgetVisibility() }

        // 全局快捷键唤出 widget（菜单栏模式下桌面是藏着的，快捷键是主入口）
        hotKeys.register(id: GlobalHotKeyManager.openWidgetID,
                         binding: settings.openWidgetHotKey) { [weak self] in
            self?.toggleWidgetVisibility()
        }
        settings.onHotKeyChange = { [weak self] in
            guard let self else { return }
            self.hotKeys.register(id: GlobalHotKeyManager.openWidgetID,
                                  binding: self.settings.openWidgetHotKey) { [weak self] in
                self?.toggleWidgetVisibility()
            }
        }

        widget?.show()
        // show() 之后按设置统一一次显隐（菜单栏模式 / alwaysOnDesktop 关时仍要藏起来）
        syncWidgetVisibility()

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
        syncWidgetVisibility()
    }

    @objc private func openSettingsAction() { openSettings() }

    @objc private func openHistoryAction() { openHistory() }

    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: 菜单栏模式

    /// 桌面 widget 是否应该可见：
    /// - 菜单栏模式开 → 桌面藏起来，只用菜单栏图标 / 快捷键（对标宣传页）
    /// - 关 → 按 alwaysOnDesktop 决定（右键菜单里的「始终显示在桌面」）
    private func syncWidgetVisibility() {
        guard let widget else { return }
        if settings.menuBarMode || !settings.alwaysOnDesktop {
            widget.panel.orderOut(nil)
        } else {
            widget.show()
        }
    }

    /// 快捷键 / 菜单栏菜单唤出桌面 widget
    private func revealWidget() {
        guard let widget else { return }
        widget.show()
        widget.focus()
        // 唤出后要让 alwaysOnDesktop 也保持一致，否则下次 sync 又把它藏回去
        if !settings.alwaysOnDesktop {
            settings.alwaysOnDesktop = true
        }
    }

    /// 快捷键：widget 可见就藏起来，不可见就唤出来（对标"随时需要就能打开"）
    private func toggleWidgetVisibility() {
        guard let widget else { return }
        if widget.panel.isVisible {
            widget.panel.orderOut(nil)
        } else {
            revealWidget()
        }
    }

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
