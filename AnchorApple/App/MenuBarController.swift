import AppKit
import SwiftUI
import Combine

/// 菜单栏模式（对标宣传页 "Menu bar Mode"）。
///
/// 开启后：桌面上的小组件隐藏，菜单栏出现一个状态项，显示图标 + 剩余分钟数，
/// 悬停提示是「类型 · 标题」（宣传图里的 "Reminder · Blog post"）。
/// 点状态项弹出与桌面 widget 右键一致的功能菜单；全局快捷键（默认 ⌥⌘A）随时把
/// 桌面 widget 唤回来。
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private let timers: TimerManager
    private let settings: AppSettings
    private var cancellables: Set<AnyCancellable> = []

    /// 菜单内容由 AppDelegate 提供（要读写 timers / settings）
    var onOpenSettings: (() -> Void)?
    var onOpenHistory: (() -> Void)?
    var onToggleAlwaysOnDesktop: (() -> Void)?
    var onQuit: (() -> Void)?
    /// 剩余额度说明文字（不可点的提示项）
    var quotaText: () -> String = { "" }
    /// 点菜单栏图标时是否要把桌面 widget 显示出来（菜单栏模式下桌面是藏着的）
    var onRevealWidget: (() -> Void)?
    /// 点菜单栏图标 = 等价于点桌面 widget 的「+」：新建一条提醒并展开输入
    var onCreateReminder: (() -> Void)?

    init(timers: TimerManager, settings: AppSettings) {
        self.timers = timers
        self.settings = settings
        super.init()
        // 每秒刷新一次菜单栏文本（剩余分钟数）
        timers.$now
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)
    }

    // MARK: 开关

    /// 与设置里的开关同步：开启才建状态项
    func applyEnabled(_ enabled: Bool) {
        if enabled {
            if statusItem == nil { createStatusItem() }
            refresh()
        } else {
            if let item = statusItem {
                NSStatusBar.system.removeStatusItem(item)
            }
            statusItem = nil
        }
    }

    private func createStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = Self.icon()
        item.button?.imagePosition = .imageLeading
        item.button?.font = .systemFont(ofSize: 12)
        item.button?.toolTip = L("Anchor")
        // 不给 item.menu —— 一挂上系统就吞掉左键。
        // 自己接管：左键唤出小组件、右键弹功能菜单。
        // 注意不要设 sendAction(on:)：NSStatusBarButton 默认在 mouseUp 发 action，
        // 改了就收不到点击。
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        statusItem = item
        menu = buildMenu()
        installRightClickMonitor()
    }

    /// 状态项的右键菜单
    private(set) var menu: NSMenu?

    /// 右键判定：local monitor 只在自己 App 激活时收到事件，
    /// 状态项按钮就在自己进程里，所以按窗口匹配最准。
    private var rightClickMonitor: Any?

    private func installRightClickMonitor() {
        rightClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            guard let button = self.statusItem?.button,
                  button.window != nil,
                  event.window === button.window else { return event }
            guard let menu = self.menu else { return event }
            NSMenu.popUpContextMenu(menu, with: event, for: button)
            return nil
        }
    }

    /// 宣传图里是绿色圆底 + 白色三角（跟桌面 widget 的「▶」一致）
    private static func icon() -> NSImage {
        let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        let image = NSImage(systemSymbolName: "play.circle.fill", accessibilityDescription: "Anchor")?
            .withSymbolConfiguration(cfg) ?? NSImage()
        image.isTemplate = true
        return image
    }

    /// 菜单栏里的功能菜单：与桌面 widget 右键一致
    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        addItem(menu, L("Settings"), #selector(openSettings))
        addItem(menu, L("History"), #selector(openHistory))

        // 剩余额度是说明性文字，不可点（对标 "You have 0 reminders left"）
        let quota = NSMenuItem(title: quotaText(), action: nil, keyEquivalent: "")
        quota.isEnabled = false
        menu.addItem(quota)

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

    private func addItem(_ menu: NSMenu, _ title: String,
                         _ action: Selector, _ key: String = "") {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
    }

    @objc private func statusItemClicked() {
        // 左键 = 等价于点桌面 widget 的「+」：新建一条提醒并展开输入框。
        // 桌面 widget 藏着时先把它显示出来，否则用户看不到输入。
        onCreateReminder?()
    }

    @objc private func createReminder() { onCreateReminder?() }
    @objc private func openSettings() { onOpenSettings?() }
    @objc private func openHistory() { onOpenHistory?() }
    @objc private func toggleAlwaysOnDesktop() { onToggleAlwaysOnDesktop?() }
    @objc private func quit() { onQuit?() }

    // MARK: 文本刷新

    /// 菜单栏显示下一个计时的剩余分钟数；没有计时器时只留图标
    func refresh() {
        guard let button = statusItem?.button else { return }
        let next = timers.nextTimer
        if let next {
            let minutes = max(0, Int(ceil(next.remaining(at: timers.now) / 60)))
            button.title = L("%lld min", minutes)
            button.toolTip = L("%@ · %@", modeTitle(next.mode), next.title)
        } else {
            button.title = ""
            button.toolTip = L("Anchor")
        }
    }

    private func modeTitle(_ mode: TimerMode) -> String {
        mode == .task ? L("Task") : L("Reminder")
    }
}
