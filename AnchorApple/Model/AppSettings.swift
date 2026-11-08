import SwiftUI
import Combine
import ServiceManagement

/// 对标 DeskMinder 设置页里的开关（ShowAlwaysOnDesktopChanged / HideInFullscreenChanged /
/// CollapseWidgetOnFocusLoss / DisplayFullTaskTextChanged / SyncWithRemindersChanged 等）。
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    @Published var alwaysOnDesktop: Bool { didSet { save(alwaysOnDesktop, "alwaysOnDesktop") } }
    @Published var hideInFullscreen: Bool { didSet { save(hideInFullscreen, "hideInFullscreen") } }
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
    @Published var menuBarMode: Bool { didSet { save(menuBarMode, "menuBarMode"); onMenuBarModeChange?() } }
    /// 唤出 widget 的全局快捷键（默认 ⌥⌘A），改动后要重新注册热键
    @Published var openWidgetHotKey: HotKeyBinding {
        didSet {
            if let data = try? JSONEncoder().encode(openWidgetHotKey) {
                defaults.set(data, forKey: "openWidgetHotKey")
            }
            onHotKeyChange?()
        }
    }
    @Published var animateTray: Bool { didSet { save(animateTray, "animateTray") } }

    /// Widget 需要按新位置/新屏幕重新摆放时触发
    var onLayoutChange: (() -> Void)?
    /// 菜单栏模式开关变化时触发（建 / 撤状态项、显示 / 隐藏桌面 widget）
    var onMenuBarModeChange: (() -> Void)?
    /// 快捷键变化时触发（重新注册全局热键）
    var onHotKeyChange: (() -> Void)?

    private let defaults = UserDefaults.standard

    private init() {
        alwaysOnDesktop = AppSettings.bool("alwaysOnDesktop", default: true)
        hideInFullscreen = AppSettings.bool("hideInFullscreen", default: true)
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
        animateTray = AppSettings.bool("animateTray", default: true)
    }

    var usesBlurScreenNotification: Bool { notificationStyle == 1 }

    /// Audio-Haptic Experiences 是「声音 + 触觉」一个开关，两边同步
    var audioHapticsEnabled: Bool {
        get { playDragSound || hapticFeedback }
        set { playDragSound = newValue; hapticFeedback = newValue }
    }

    private static func bool(_ key: String, default fallback: Bool) -> Bool {
        guard UserDefaults.standard.object(forKey: key) != nil else { return fallback }
        return UserDefaults.standard.bool(forKey: key)
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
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
}
