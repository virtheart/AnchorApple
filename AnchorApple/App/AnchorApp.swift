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
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let timers = TimerManager.shared
    private let settings = AppSettings.shared
    private let bridge = WidgetBridge()
    private var widget: WidgetWindowController?
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var historyWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        widget = WidgetWindowController(timers: timers, settings: settings, bridge: bridge)
        bridge.openSettings = { [weak self] in self?.openSettings() }
        bridge.openHistory = { [weak self] in self?.openHistory() }
        widget?.show()

        setupStatusItem()
        timers.start()
        warmUp()
        // 调试开关：便于在设计校验时直接打开设置窗口截图
        if ProcessInfo.processInfo.environment["ANCHOR_SHOW_SETTINGS"] == "1" {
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

    // MARK: 菜单栏（对标 DeskMinderStatusItem / ToggleWidgetFromMenuBar）

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem?.button?.image = NSImage(systemSymbolName: "timer.circle.fill",
                                             accessibilityDescription: "Anchor")
        statusItem?.button?.toolTip = "Anchor"

        let menu = NSMenu()
        addItem(menu, "Show / Hide Widget", #selector(toggleWidget), "t")
        addItem(menu, "New Reminder", #selector(newReminder), "n")
        menu.addItem(.separator())
        addItem(menu, "Settings…", #selector(openSettingsAction), ",")
        addItem(menu, "All History", #selector(openHistoryAction), "h")
        menu.addItem(.separator())
        addItem(menu, "Quit Anchor", #selector(quit), "q")
        statusItem?.menu = menu
    }

    private func addItem(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
    }

    @objc private func toggleWidget() { widget?.toggle() }

    @objc private func newReminder() {
        widget?.show()
        timers.createDefault()
    }

    @objc private func openSettingsAction() { openSettings() }

    @objc private func openHistoryAction() { openHistory() }

    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: 独立窗口

    private func openSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0,
                                                      width: DMDesign.settingsSize.width,
                                                      height: DMDesign.settingsSize.height),
                                  styleMask: [.titled, .closable, .fullSizeContentView],
                                  backing: .buffered,
                                  defer: false)
            window.title = "Settings"
            window.isReleasedWhenClosed = false
            window.center()
            window.contentView = NSHostingView(
                rootView: SettingsRootView()
                    .environmentObject(timers)
                    .environmentObject(settings)
            )
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func openHistory() {
        if historyWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 360),
                                  styleMask: [.titled, .closable, .fullSizeContentView],
                                  backing: .buffered,
                                  defer: false)
            window.title = "All History"
            window.isReleasedWhenClosed = false
            window.center()
            window.contentView = NSHostingView(
                rootView: HistoryWindowView()
                    .environmentObject(timers)
                    .environmentObject(settings)
            )
            historyWindow = window
        }
        historyWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
