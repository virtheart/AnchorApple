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
    /// 当前是否处于全屏空间（`hideInFullscreen` 的判据）
    private var isFullscreenSpace = false
    /// widget 窗口的右键菜单；菜单栏常驻状态项由 `menuBar` 单独管理，两个入口互不影响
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
        // 菜单栏状态项常驻（对标宣传页：菜单栏里显示图标 + 剩余分钟数 + 悬停提示）
        let menuBar = MenuBarController(timers: timers, settings: settings)
        menuBar.onOpenSettings = { [weak self] in self?.openSettings() }
        menuBar.onOpenHistory = { [weak self] in self?.openHistory() }
        menuBar.onToggleAlwaysOnDesktop = { [weak self] in
            self?.settings.alwaysOnDesktop.toggle()
        }
        menuBar.onQuit = { NSApp.terminate(nil) }
        menuBar.quotaText = {
            let e = Entitlements.shared
            return e.isPro
                ? L("PRO — unlimited reminders")
                : L("Free — %lld of %lld active", TimerManager.shared.activeCount, e.activeLimit ?? e.freeActiveLimit)
        }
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

        // 三个显隐条件（菜单栏模式 / 始终显示在桌面 / 全屏时隐藏）统一走一次重算
        settings.onVisibilityChange = { [weak self] in self?.syncWidgetVisibility() }

        // 全局快捷键：唤出 widget / 取消最近一条 / 4 条快速计时
        registerHotKeys()
        settings.onHotKeyChange = { [weak self] in self?.registerHotKeys() }

        widget?.show()
        // show() 之后按三个显隐条件统一重算一次；同时装好全屏空间监听
        installFullscreenObserver()
        syncFullscreenState(force: true)

        installWidgetContextMenu()
        timers.start()
        // 订阅「与 Apple 提醒事项同步」开关；初始值若为已开，会做一次静默对账
        RemindersSyncService.shared.start()
        // 套餐 / 每日创建额度：先装本地缓存，再向服务端核对
        Entitlements.shared.bootstrap()
        // 已登录则连上后端：拉取合并 + WebSocket 实时同步
        SyncService.shared.start()
        warmUp()

        // 创建被拦截时把设置窗口带到对应页面（TimerManager 不直接依赖 UI）
        NotificationCenter.default.addObserver(
            forName: .anchorRequireSignIn, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in self.openSettings(.account) }
        }
        NotificationCenter.default.addObserver(
            forName: .anchorRequireUpgrade, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                UserDefaults.standard.set(true, forKey: "showProPaywall")
                self.openSettings(.general)
            }
        }

        // 启动即要求登录：未登录直接把设置窗口停在账号页（已登录则保持原行为）
        if !AccountService.shared.isSignedIn {
            openSettings(.account)
        }
        // 调试开关：便于在设计校验时直接打开设置窗口截图
        // （`open -n App.app --args --show-settings`，也支持 ANCHOR_SHOW_SETTINGS=1 环境变量）
        let wantsSettings = ProcessInfo.processInfo.environment["ANCHOR_SHOW_SETTINGS"] == "1"
            || CommandLine.arguments.contains("--show-settings")
        if wantsSettings {
            openSettings()
        }
    }

    // MARK: 全局快捷键
    //
    // TODO(待完成): 快捷键**运行时实际触发尚未验证** —— 本机测试暂未触发。
    // 回调表接线已修正（register/unregister 直接维护 Carbon 回调读取的
    // sharedActions），但还需继续排查 Carbon 注册、事件回调与沙盒环境的实际链路。

    /// 统一注册所有热键。设置页改绑定后 `onHotKeyChange` 会再调一次，
    /// 未设置绑定的项先 unregister，避免旧组合键还占着。
    private func registerHotKeys() {
        hotKeys.register(id: GlobalHotKeyManager.openWidgetID,
                         binding: settings.openWidgetHotKey) { [weak self] in
            self?.toggleWidgetVisibility()
        }

        if let binding = settings.cancelLastReminderHotKey {
            hotKeys.register(id: GlobalHotKeyManager.cancelLastReminderID,
                             binding: binding) { [weak self] in
                self?.cancelLastReminder()
            }
        } else {
            hotKeys.unregister(id: GlobalHotKeyManager.cancelLastReminderID)
        }

        for (index, shortcut) in settings.fastShortcuts.enumerated() {
            let id = GlobalHotKeyManager.fastID(index)
            guard let binding = shortcut.binding else {
                hotKeys.unregister(id: id)
                continue
            }
            let minutes = shortcut.minutes
            hotKeys.register(id: id, binding: binding) { [weak self] in
                self?.createFastTimer(minutes: minutes)
            }
        }
    }

    /// 取消最近创建的一条已提交计时（对标 "Cancel Last Reminder"）
    private func cancelLastReminder() {
        let submitted = timers.active.filter { timers.submitted.contains($0.id) }
        guard let last = submitted.max(by: { $0.createdAt < $1.createdAt }) else { return }
        timers.delete(id: last.id)
    }

    /// 快速计时：先把 widget 唤出来，再按默认类型创建一条 N 分钟的计时
    private func createFastTimer(minutes: Int) {
        revealWidget()
        let mode: TimerMode = settings.defaultCreationType == 1 ? .task : .reminder
        _ = timers.create(title: "",
                          duration: TimeInterval(max(1, minutes) * 60),
                          mode: mode,
                          // 快捷键是「立刻开一个 N 分钟的计时」，不是留一张草稿等回车
                          startImmediately: true)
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
        let e = Entitlements.shared
        let quota = e.isPro
            ? L("PRO — unlimited reminders")
            : L("Free — %lld of %lld active", timers.activeCount, e.activeLimit ?? e.freeActiveLimit)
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

    /// 语言切换后，已打开的窗口标题要跟着改（AppKit 标题不参与 SwiftUI 重建）。
    /// 设置窗口不在此列：它的标题是当前页签名，由 SwiftUI 的 `.navigationTitle` 驱动。
    private func syncWindowTitles() {
        historyWindow?.title = L("History")
    }

    @objc private func toggleAlwaysOnDesktop() {
        settings.alwaysOnDesktop.toggle()
    }

    @objc private func openSettingsAction() { openSettings() }

    @objc private func openHistoryAction() { openHistory() }

    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: 菜单栏模式 / 全屏显隐

    /// 三个条件任意一个成立就藏起桌面 widget。集中在这里判断，避免设置页、
    /// 右键菜单、全屏空间监听各自调 show/hide 互相覆盖。
    private var shouldHideWidget: Bool {
        if settings.menuBarMode { return true }
        if !settings.alwaysOnDesktop { return true }
        if settings.hideInFullscreen && isFullscreenSpace { return true }
        return false
    }

    private func syncWidgetVisibility() {
        guard let widget else { return }
        if shouldHideWidget {
            widget.hide()
        } else {
            widget.show()
        }
    }

    /// 进入 / 退出全屏空间时系统会发 activeSpaceDidChangeNotification。
    /// 用 selector 形式注册，避免在 Swift 6 严格并发下把 self 捕获进 @Sendable 闭包。
    private func installFullscreenObserver() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(activeSpaceDidChange),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
    }

    @objc private func activeSpaceDidChange() {
        syncFullscreenState()
    }

    private func syncFullscreenState(force: Bool = false) {
        let newValue = Self.isFullscreenSpace()
        guard force || newValue != isFullscreenSpace else { return }
        isFullscreenSpace = newValue
        syncWidgetVisibility()
    }

    /// 全屏空间里菜单栏和 Dock 都被系统隐藏：visibleFrame 的顶边顶到 frame 顶边，
    /// 且高度几乎等于 frame 高度。两个条件同时成立才判定，单独自动隐藏 Dock
    /// 或单独自动隐藏菜单栏都不算，也不依赖屏幕录制权限。
    /// 已知边界：两者都自动隐藏时仍会误判，所以 hideInFullscreen 默认关闭、由用户 opt-in。
    private static func isFullscreenSpace() -> Bool {
        guard let screen = NSScreen.main else { return false }
        let frame = screen.frame
        let visible = screen.visibleFrame
        return abs(visible.maxY - frame.maxY) < 1.5
            && abs(visible.height - frame.height) < 1.5
    }

    /// 快捷键 / 菜单栏菜单唤出桌面 widget
    private func revealWidget() {
        guard let widget else { return }
        // 先改状态：alwaysOnDesktop 的 didSet 会重算一次显隐（可能把面板藏回去），
        // 所以必须放在 show() 之前，最后用 show() 表达用户的主动唤出意图。
        if !settings.alwaysOnDesktop {
            settings.alwaysOnDesktop = true
        }
        widget.show()
        widget.focus()
    }

    /// 快捷键：widget 可见就藏起来，不可见就唤出来（对标"随时需要就能打开"）
    private func toggleWidgetVisibility() {
        guard let widget else { return }
        if widget.isVisible {
            widget.hide()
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

    /// 设置窗口按 macOS 27 系统设置的形态建：标准不透明窗口 + `NSHostingController`。
    /// 不能走 `makeGlassWindow`：系统设置的侧栏是实底材质、右侧是白底灰卡片，
    /// 整窗玻璃会透出背后的窗口文字；而且工具栏要靠 hostingController 才能桥接成
    /// 真正的 NSToolbar（前进/后退胶囊 + 标题）。
    private func openSettings(_ tab: SettingsTab? = nil) {
        // SettingsRootView 的选中页存在 AppStorage("settingsTab")，写入即切页
        if let tab { UserDefaults.standard.set(tab.rawValue, forKey: "settingsTab") }
        if settingsWindow == nil {
            let size = DMDesign.settingsSize
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable,
                                              .fullSizeContentView],
                                  backing: .buffered,
                                  defer: false)
            window.titlebarSeparatorStyle = .none
            window.isReleasedWhenClosed = false
            // 侧栏 + 卡片两列，缩得太小会把控件挤出去
            window.minSize = NSSize(width: 660, height: 480)
            // 套一层 LocalizedRoot：切语言时整棵子树换 id 重建，文案与页签标题立即生效。
            // 先把 root 建成局部值再交给闭包，避免闭包捕获 self 形成 AppDelegate ↔ 窗口循环引用。
            let root = SettingsRootView().environmentObject(settings)
            window.contentViewController = NSHostingController(rootView: LocalizedRoot { root })
            window.setContentSize(size)
            window.center()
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
