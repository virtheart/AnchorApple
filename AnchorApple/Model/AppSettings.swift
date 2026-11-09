import SwiftUI
import AppKit
import Combine
import ServiceManagement

/// 对标 DeskMinder 设置页里的开关（ShowAlwaysOnDesktopChanged / HideInFullscreenChanged /
/// CollapseWidgetOnFocusLoss / DisplayFullTaskTextChanged / SyncWithRemindersChanged 等）。
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    /// 桌面 widget 三大显隐条件都走同一个回调，避免设置页 / 右键菜单 / 全屏监听
    /// 各自维护一份判断而互相覆盖。
    @Published var alwaysOnDesktop: Bool {
        didSet { save(alwaysOnDesktop, "alwaysOnDesktop"); onVisibilityChange?() }
    }
    @Published var hideInFullscreen: Bool {
        didSet { save(hideInFullscreen, "hideInFullscreen"); onVisibilityChange?() }
    }
    @Published var collapseOnFocusLoss: Bool { didSet { save(collapseOnFocusLoss, "collapseOnFocusLoss") } }
    @Published var displayFullText: Bool { didSet { save(displayFullText, "displayFullText") } }
    @Published var syncWithReminders: Bool { didSet { save(syncWithReminders, "syncWithReminders") } }
    @Published var playNotificationSound: Bool { didSet { save(playNotificationSound, "playNotificationSound") } }
    /// Focus 页的「Sounds」总开关：关掉时四张音效卡片整体置灰不可点
    @Published var playFocusSound: Bool { didSet { save(playFocusSound, "playFocusSound") } }
    /// 拉伸滴声 / Audio-Haptic Experiences
    @Published var playDragSound: Bool { didSet { save(playDragSound, "playDragSound") } }
    @Published var hapticFeedback: Bool { didSet { save(hapticFeedback, "hapticFeedback") } }
    @Published var soundIndex: Int { didSet { save(soundIndex, "soundIndex") } }
    @Published var isPro: Bool { didSet { save(isPro, "isPro") } }
    /// 对标设置页 "Notifications style"：0 = Standard macOS notification，
    /// 1 = Blur screen notification（铺满一屏的虚化提醒）。默认取 1，
    /// 因为对标宣传的就是 "Full Screen Reminders"。
    @Published var notificationStyle: Int { didSet { save(notificationStyle, "notificationStyle") } }
    /// 全屏提醒自动关闭（对标 "Auto-close after 10 sec"）。
    /// 默认关闭：提醒应当一直留在屏幕上，只有用户主动打开这个开关才自动收掉。
    @Published var autoCloseNotification: Bool { didSet { save(autoCloseNotification, "autoCloseNotification") } }
    /// 全屏提醒的外观：跟随系统 / 固定深色 / 固定浅色。默认固定深色 ——
    /// 虚化材质跟随系统时，浅色外观下会变成灰白，白字会看不清。
    @Published var fullScreenAppearance: FullScreenAppearance {
        didSet { save(fullScreenAppearance.rawValue, "fullScreenAppearance") }
    }
    /// 全屏提醒铺在哪块屏：所有屏幕（默认）/ 活动屏 / 鼠标所在屏
    @Published var screenTarget: ScreenTarget {
        didSet { save(screenTarget.rawValue, "screenTarget") }
    }
    /// 登录时启动（ServiceManagement，非 App Store 分发时可能注册失败，只记录状态）
    @Published var launchAtLogin: Bool { didSet { save(launchAtLogin, "launchAtLogin"); applyLaunchAtLogin() } }
    /// Widget 页：效果样式 / 摆放位置 / 尺寸 / 所在屏幕 / 托盘动画
    @Published var widgetEffect: WidgetEffect { didSet { save(widgetEffect.rawValue, "widgetEffect") } }
    @Published var widgetPosition: WidgetPosition { didSet { save(widgetPosition.rawValue, "widgetPosition"); onLayoutChange?() } }
    @Published var widgetSize: Double { didSet { save(widgetSize, "widgetSize") } }
    @Published var monitorName: String { didSet { save(monitorName, "monitorName"); onLayoutChange?() } }
    /// Widget 页「Default creation type」：0 = Reminder，1 = Task（+ 新建的默认模式）
    @Published var defaultCreationType: Int { didSet { save(defaultCreationType, "defaultCreationType") } }
    /// 菜单栏模式（对标宣传页 "Menu bar Mode"）：把桌面 widget 藏起来，
    /// 改用菜单栏图标 + 全局快捷键唤出。
    @Published var menuBarMode: Bool {
        didSet { save(menuBarMode, "menuBarMode"); onVisibilityChange?() }
    }
    /// 唤出 widget 的全局快捷键（默认 ⌥⌘A），改动后要重新注册热键
    @Published var openWidgetHotKey: HotKeyBinding {
        didSet {
            if let data = try? JSONEncoder().encode(openWidgetHotKey) {
                defaults.set(data, forKey: "openWidgetHotKey")
            }
            onHotKeyChange?()
        }
    }
    /// 取消最近一条提醒的全局快捷键（默认未设置）
    @Published var cancelLastReminderHotKey: HotKeyBinding? {
        didSet {
            saveCodable(cancelLastReminderHotKey, "cancelLastReminderHotKey")
            onHotKeyChange?()
        }
    }
    /// Shortcuts 页的 4 条快速计时：分钟数 + 可选热键。
    /// 注意：改分钟数不需要重注册热键，所以 didSet 只持久化；
    /// 绑定变化由 `ShortcutRecorder.finishRecording` 手动触发 onHotKeyChange。
    @Published var fastShortcuts: [FastShortcut] {
        didSet { saveCodable(fastShortcuts, "fastShortcuts") }
    }
    @Published var animateTray: Bool { didSet { save(animateTray, "animateTray") } }

    /// Widget 需要按新位置/新屏幕重新摆放时触发
    var onLayoutChange: (() -> Void)?
    /// alwaysOnDesktop / hideInFullscreen / menuBarMode 任一变化都要重算一次显隐
    var onVisibilityChange: (() -> Void)?
    /// 快捷键变化时触发（重新注册全局热键）
    var onHotKeyChange: (() -> Void)?

    private let defaults = UserDefaults.standard

    private init() {
        alwaysOnDesktop = AppSettings.bool("alwaysOnDesktop", default: true)
        // 真接线后默认关闭：全屏空间检测依赖菜单栏/Dock 的隐藏信号，系统若开了
        // 「自动隐藏菜单栏」可能误判。让用户主动打开，避免升级后 widget 无故消失。
        hideInFullscreen = AppSettings.bool("hideInFullscreen", default: false)
        collapseOnFocusLoss = AppSettings.bool("collapseOnFocusLoss", default: true)
        displayFullText = AppSettings.bool("displayFullText", default: false)
        syncWithReminders = AppSettings.bool("syncWithReminders", default: false)
        playNotificationSound = AppSettings.bool("playNotificationSound", default: true)
        playFocusSound = AppSettings.bool("playFocusSound", default: false)
        playDragSound = AppSettings.bool("playDragSound", default: true)
        hapticFeedback = AppSettings.bool("hapticFeedback", default: true)
        soundIndex = UserDefaults.standard.object(forKey: "soundIndex") as? Int ?? 0
        notificationStyle = UserDefaults.standard.object(forKey: "notificationStyle") as? Int ?? 1
        isPro = AppSettings.bool("isPro", default: false)
        // 默认关闭，用户需要时自己在 Notifications 页打开
        autoCloseNotification = AppSettings.bool("autoCloseNotification", default: false)
        // 默认固定深色（opt-out 而非 opt-in）：浅色系统外观下虚化材质变灰白，
        // 白字会糊在背景里，所以不跟随系统，除非用户主动选 Auto / Light。
        fullScreenAppearance = FullScreenAppearance(
            rawValue: UserDefaults.standard.object(forKey: "fullScreenAppearance") as? Int
                ?? FullScreenAppearance.dark.rawValue) ?? .dark
        // 默认所有屏幕：多屏用户在任何一块屏上都能看到提醒，不会漏
        screenTarget = ScreenTarget(
            rawValue: UserDefaults.standard.object(forKey: "screenTarget") as? Int
                ?? ScreenTarget.allScreens.rawValue) ?? .allScreens
        launchAtLogin = SMAppService.mainApp.status == .enabled
        widgetEffect = WidgetEffect(rawValue: UserDefaults.standard.object(forKey: "widgetEffect") as? Int ?? 1) ?? .liquidGlass
        widgetPosition = WidgetPosition(rawValue: UserDefaults.standard.object(forKey: "widgetPosition") as? Int ?? 2) ?? .custom
        widgetSize = UserDefaults.standard.object(forKey: "widgetSize") as? Double ?? 1.0
        monitorName = UserDefaults.standard.string(forKey: "monitorName") ?? ""
        defaultCreationType = UserDefaults.standard.object(forKey: "defaultCreationType") as? Int ?? 0
        menuBarMode = AppSettings.bool("menuBarMode", default: false)
        if let data = UserDefaults.standard.data(forKey: "openWidgetHotKey"),
           let binding = try? JSONDecoder().decode(HotKeyBinding.self, from: data) {
            openWidgetHotKey = binding
        } else {
            openWidgetHotKey = GlobalHotKeyManager.defaultOpenWidget
        }
        cancelLastReminderHotKey = AppSettings.decode(HotKeyBinding.self, "cancelLastReminderHotKey")
        fastShortcuts = AppSettings.decode([FastShortcut].self, "fastShortcuts") ?? FastShortcut.defaults
        animateTray = AppSettings.bool("animateTray", default: true)
    }

    var usesBlurScreenNotification: Bool { notificationStyle == 1 }

    /// Audio-Haptic Experiences 是「声音 + 触觉」一个开关，两边同步。
    /// get 用 && 而不是 ||：只要用户单独关掉了其中一个（比如 Focus 页关了声音），
    /// 这个总开关就应该显示为关，否则会出现「总开关显示开、实际只响一半」的错觉。
    var audioHapticsEnabled: Bool {
        get { playDragSound && hapticFeedback }
        set { playDragSound = newValue; hapticFeedback = newValue }
    }

    private static func bool(_ key: String, default fallback: Bool) -> Bool {
        guard UserDefaults.standard.object(forKey: key) != nil else { return fallback }
        return UserDefaults.standard.bool(forKey: key)
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
    }

    /// Optional / 数组这类要 JSON 编码的字段：nil 时删 key，避免旧值残留
    private func saveCodable<T: Encodable>(_ value: T?, _ key: String) {
        guard let value, let data = try? JSONEncoder().encode(value) else {
            defaults.removeObject(forKey: key)
            return
        }
        defaults.set(data, forKey: key)
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func applyLaunchAtLogin() {
        do {
            if launchAtLogin {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // 未签名 / 不在 /Applications 时注册会失败；这里不打断设置流程，
            // 下次启动会以系统真实状态为准（init 里读 SMAppService.status）
        }
    }
}

// MARK: - 快速计时

/// Shortcuts 页的 4 条快速计时。分钟数持久化，热键可选（未设置就不注册）。
struct FastShortcut: Codable, Equatable, Identifiable {
    var id: Int
    var minutes: Int
    var binding: HotKeyBinding?

    static let defaults: [FastShortcut] = [
        FastShortcut(id: 0, minutes: 5, binding: nil),
        FastShortcut(id: 1, minutes: 10, binding: nil),
        FastShortcut(id: 2, minutes: 15, binding: nil),
        FastShortcut(id: 3, minutes: 25, binding: nil),
    ]
}

// MARK: - 会员套餐（账号 / 支付上线前先做占位）

/// 四档会员。价格是人民币，最终以后端 / 网站结算页为准。
enum MembershipPlan: Int, CaseIterable, Identifiable {
    case monthly = 0
    case yearly = 1
    case lifetimeBasic = 2
    case lifetimePro = 3

    var id: Int { rawValue }

    var price: String {
        switch self {
        case .monthly: return "¥5.9"
        case .yearly: return "¥19.9"
        case .lifetimeBasic: return "¥29.9"
        case .lifetimePro: return "¥59.9"
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .monthly: return "Monthly"
        case .yearly: return "Yearly"
        case .lifetimeBasic: return "Lifetime Basic"
        case .lifetimePro: return "Lifetime Pro"
        }
    }

    var subtitle: LocalizedStringKey {
        switch self {
        case .monthly: return "Billed every month"
        case .yearly: return "Best for trying it out"
        case .lifetimeBasic: return "Core features, one-time payment"
        case .lifetimePro: return "Every advanced feature, forever"
        }
    }

    var badge: LocalizedStringKey? {
        switch self {
        case .yearly: return "Save 72%"
        case .lifetimePro: return "Best value"
        default: return nil
        }
    }
}

// MARK: - 外部链接

enum AppLinks {
    /// 会员与账号系统上线前先用网站承接
    static let website = URL(string: "https://anchor.virtheart.com")!
    static let supportEmail = "support@virtheart.com"

    static var supportMail: URL {
        URL(string: "mailto:\(supportEmail)")!
    }
}

// MARK: - 全屏提醒的屏幕策略

enum ScreenTarget: Int, CaseIterable, Identifiable {
    case allScreens = 0
    case activeScreen = 1
    case screenUnderMouse = 2

    var id: Int { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .allScreens: return "All Screens"
        case .activeScreen: return "Active Screen"
        case .screenUnderMouse: return "Screen Under Mouse"
        }
    }
}

// MARK: - 全屏提醒外观

enum FullScreenAppearance: Int, CaseIterable, Identifiable {
    case auto = 0
    case dark = 1
    case light = 2

    var id: Int { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .auto: return "Auto"
        case .dark: return "Dark"
        case .light: return "Light"
        }
    }

    /// 施加到通知窗口的 NSAppearance；auto 返回 nil 让它继承系统外观。
    /// NSVisualEffectView 的材质是按 effectiveAppearance 渲染的，所以
    /// 「固定深色」必须落在 window 上，只改 SwiftUI 文字颜色不够。
    var windowAppearance: NSAppearance? {
        switch self {
        case .auto: return nil
        case .dark: return NSAppearance(named: .darkAqua)
        case .light: return NSAppearance(named: .aqua)
        }
    }
}

// MARK: - Widget 页选项

enum WidgetEffect: Int, CaseIterable, Identifiable {
    case frozenBlur
    case liquidGlass

    var id: Int { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .frozenBlur: return "Frozen Blur"
        case .liquidGlass: return "Liquid Glass"
        }
    }
}

enum WidgetPosition: Int, CaseIterable, Identifiable {
    case top
    case bottom
    case custom

    var id: Int { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .top: return "Top"
        case .bottom: return "Bottom"
        case .custom: return "Custom"
        }
    }
}

/// Focus 页的四张音效卡片（对标截图：Ticking / Heart Beat / Binaural / Relax Beat）
enum FocusSound: Int, CaseIterable, Identifiable {
    case ticking
    case heartBeat
    case binaural
    case relaxBeat

    var id: Int { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .ticking: return "Ticking"
        case .heartBeat: return "Heart Beat"
        case .binaural: return "Binaural"
        case .relaxBeat: return "Relax Beat"
        }
    }

    var symbol: String {
        switch self {
        case .ticking: return "clock"
        case .heartBeat: return "heart"
        case .binaural: return "circle.dashed"
        case .relaxBeat: return "waveform"
        }
    }

    /// bundle 里只有三段素材，先按最接近的映射（详见 DESIGN_SPEC 的诚实边界）
    var asset: SoundManager.Sound {
        switch self {
        case .ticking: return .drag
        case .heartBeat: return .pong
        case .binaural: return .focus
        case .relaxBeat: return .focus
        }
    }

    /// binaural / relaxBeat 共用 Funky.m4a，用播放速率把听感区分开：
    /// 速率越低越低沉、节奏越慢，不会出现「两张卡声音一模一样」。
    var rate: Float {
        switch self {
        case .ticking: return 1.0
        case .heartBeat: return 1.0
        case .binaural: return 0.72
        case .relaxBeat: return 0.88
        }
    }
}
