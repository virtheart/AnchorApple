import AppKit
import SwiftUI
import Combine
import QuartzCore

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
    private static let trayAnimationKey = "anchor.tray.pulse"
    private var trayAnimating = false

    /// 菜单内容由 AppDelegate 提供（要读写 timers / settings）
    var onOpenSettings: (() -> Void)?
    var onOpenHistory: (() -> Void)?
    var onToggleAlwaysOnDesktop: (() -> Void)?
    var onQuit: (() -> Void)?
    /// 剩余额度说明文字（不可点的提示项）
    var quotaText: () -> String = { "" }
    /// 点菜单栏图标 = 等价于点桌面 widget 的「+」：新建一条提醒并展开输入
    var onCreateReminder: (() -> Void)?

    init(timers: TimerManager, settings: AppSettings) {
        self.timers = timers
        self.settings = settings
        super.init()
        // 每秒刷新一次菜单栏文本（剩余分钟数），顺带重算托盘动画状态
        timers.$now
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)
        // @Published 在 willSet 阶段发值，sink 里回读属性会拿到旧值；
        // 因此把订阅收到的新值直接传下去，不回读 settings.animateTray。
        settings.$animateTray
            .receive(on: RunLoop.main)
            .sink { [weak self] enabled in self?.updateTrayAnimation(enabled: enabled) }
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
                item.button?.layer?.removeAnimation(forKey: Self.trayAnimationKey)
                item.button?.layer?.opacity = 1
                NSStatusBar.system.removeStatusItem(item)
            }
            if let rightClickMonitor {
                NSEvent.removeMonitor(rightClickMonitor)
                self.rightClickMonitor = nil
            }
            statusItem = nil
            trayAnimating = false
        }
    }

    private func createStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.wantsLayer = true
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

    @objc private func openSettings() { onOpenSettings?() }
    @objc private func openHistory() { onOpenHistory?() }
    @objc private func toggleAlwaysOnDesktop() { onToggleAlwaysOnDesktop?() }
    @objc private func quit() { onQuit?() }

    // MARK: 文本刷新

    /// 菜单栏显示下一个计时的剩余分钟数；没有计时器时只留图标
    func refresh() {
        guard let button = statusItem?.button else { return }
        updateTrayAnimation()
        let next = timers.nextTimer
        if let next {
            let minutes = max(0, Int(ceil(next.remaining(at: timers.now) / 60)))
            button.title = L("%lld min", minutes)
            // 空标题只显示模式名，避免出现「提醒 · 新建提醒」这种重复预设文案
            button.toolTip = next.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? modeTitle(next.mode)
                : L("%@ · %@", modeTitle(next.mode), next.title)
        } else {
            button.title = ""
            button.toolTip = L("Anchor")
        }
    }

    /// Animate Tray：有已提交且正在跑的计时、且开关打开时，菜单栏图标做缓慢呼吸。
    /// 条件消失（计时结束 / 关开关 / 撤掉状态项）必须把动画和 opacity 一起复位，
    /// 否则图标会永久停在半透明状态。
    private func updateTrayAnimation(enabled: Bool? = nil) {
        guard let button = statusItem?.button, let layer = button.layer else { return }
        let on = enabled ?? settings.animateTray
        let hasRunning = timers.rings.contains { $0.state == .running }
        let shouldAnimate = on && hasRunning
        guard shouldAnimate != trayAnimating else { return }
        trayAnimating = shouldAnimate

        if shouldAnimate {
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1.0
            pulse.toValue = 0.45
            pulse.duration = 0.9
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(pulse, forKey: Self.trayAnimationKey)
        } else {
            layer.removeAnimation(forKey: Self.trayAnimationKey)
            layer.opacity = 1
        }
    }

    private func modeTitle(_ mode: TimerMode) -> String {
        mode == .task ? L("Task") : L("Reminder")
    }
}
