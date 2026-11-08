import SwiftUI
import Combine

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
    @Published var playFocusSound: Bool { didSet { save(playFocusSound, "playFocusSound") } }
    @Published var playDragSound: Bool { didSet { save(playDragSound, "playDragSound") } }
    @Published var hapticFeedback: Bool { didSet { save(hapticFeedback, "hapticFeedback") } }
    @Published var soundIndex: Int { didSet { save(soundIndex, "soundIndex") } }
    @Published var isPro: Bool { didSet { save(isPro, "isPro") } }
    /// 对标设置页 "Notifications style"：0 = Standard macOS notification，
    /// 1 = Blur screen notification（铺满一屏的虚化提醒）。默认取 1，
    /// 因为对标宣传的就是 "Full Screen Reminders"。
    @Published var notificationStyle: Int { didSet { save(notificationStyle, "notificationStyle") } }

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
    }

    var usesBlurScreenNotification: Bool { notificationStyle == 1 }

    private static func bool(_ key: String, default fallback: Bool) -> Bool {
        guard UserDefaults.standard.object(forKey: key) != nil else { return fallback }
        return UserDefaults.standard.bool(forKey: key)
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
    }

    var soundNames: [String] { ["Pong", "Funky", "Ticking", "Binaural", "Relax"] }
}
