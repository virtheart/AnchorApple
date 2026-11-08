import Foundation
import os
import AppKit
import AVFAudio
import QuartzCore
import UserNotifications

// MARK: - 通知（对标 NotificationPanel / UNUserNotificationCenter）

@MainActor
final class NotificationService {
    static let shared = NotificationService()
    private var authorized = false

    func requestIfNeeded() async {
        do {
            authorized = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            authorized = false
        }
    }

    func schedule(timer: TimerReminder, sound: Bool) {
        // 选了 "Blur screen notification" 就不要再排系统通知，否则到点会弹两次
        guard !AppSettings.shared.usesBlurScreenNotification else { return }
        // 首次创建定时器时才请求授权，避免启动即弹系统权限框
        Task { @MainActor in
            if !self.authorized { await self.requestIfNeeded() }
            guard self.authorized else { return }
            let content = UNMutableNotificationContent()
            content.title = L("DeskMinder Timer")
            content.body = timer.title
            content.categoryIdentifier = "DESKMINDER_REMINDER"
            if sound { content.sound = .default }
            let interval = max(1, timer.fireDate.timeIntervalSinceNow)
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
            let request = UNNotificationRequest(identifier: timer.id.uuidString, content: content, trigger: trigger)
            try? await UNUserNotificationCenter.current().add(request)
        }
    }

    func fire(timer: TimerReminder, sound: Bool) {
        guard authorized else { return }
        let content = UNMutableNotificationContent()
        content.title = L("Timer finished")
        content.body = timer.title
        if sound { content.sound = .default }
        let request = UNNotificationRequest(identifier: "\(timer.id.uuidString)-fired",
                                             content: content,
                                             trigger: nil)
        Task { try? await UNUserNotificationCenter.current().add(request) }
    }

    func cancel(id: UUID) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id.uuidString])
    }
}

// MARK: - 音效（对标 FocusSoundManager / SoundTabButton 与 bundle 内三段音效）

@MainActor
final class SoundManager {
    static let shared = SoundManager()
    private static let log = Logger(subsystem: "devplaceholder.DRXEIZRV.AnchorApple", category: "sound")

    enum Sound: String {
        case drag
        case pong
        case notification
        case focus
    }

    private var players: [String: AVAudioPlayer] = [:]
    /// 专注音效循环播放器：Task 计时进行中持续响（对标 FocusSoundManager）
    private var focusPlayer: AVAudioPlayer?
    /// 当前循环的音效，换选时用它判断是否需要重启播放器
    private var focusLoopAsset: SoundManager.Sound?
    /// 短音效按节奏重播的定时器（可无缝循环的长音效不需要）
    private var focusLoopTimer: Timer?
    /// 与 isPlaying 解耦的「循环已启动」标记：短音效两次播放之间 isPlaying
    /// 本来就是 false，只靠它做守卫会让任何一次 persist() 都误判成「停了」并重启。
    private var focusLoopActive = false
    /// 拉伸滴声播放器池：每跨 1 分钟滴一次，轮转复用，避免每次同步解码阻塞主线程
    private var tickPlayers: [AVAudioPlayer] = []
    private var tickIndex = 0
    private var lastTickTime: TimeInterval = 0
    /// 对标 _lastPlayTime：拖得再快也按音效实际时长(0.066s)节流，防止叠成一团噪音
    private let tickMinInterval: TimeInterval = 0.045
    /// 一次性音效的最近播放时刻：同一个短音在 80ms 内只出一声，
    /// 挡住手势重复命中 / 同一点击链路里被调两次造成的「哒哒哒」。
    private var lastOneShotTime: [Sound: TimeInterval] = [:]
    private let oneShotMinInterval: TimeInterval = 0.08

    /// 启动期预解码：避免首次点击时同步 AVAudioPlayer 初始化阻塞动画首帧
    func warmUp() {
        for (name, ext) in [("drag-sound", "aiff"), ("Pong", "aiff"), ("Funky", "m4a")] {
            guard let url = Bundle.main.url(forResource: name, withExtension: ext),
                  let player = try? AVAudioPlayer(contentsOf: url) else { continue }
            player.prepareToPlay()
            players["warm_\(name)"] = player
        }
        guard let url = Bundle.main.url(forResource: "drag-sound", withExtension: "aiff") else { return }
        for _ in 0..<4 {
            guard let p = try? AVAudioPlayer(contentsOf: url) else { continue }
            p.prepareToPlay()
            tickPlayers.append(p)
        }
    }

    /// 拉伸逐格滴声。对标二进制里的 _lastPlayedMinutes / _lastPlayTime：
    /// 分钟数每变化一格触发一次，并做时间节流；音效是 0.066s 的 drag-sound.aiff。
    /// 与触觉反馈同属设置项 "Audio-Haptic Experiences"。
    func playStretchTick() {
        let now = CACurrentMediaTime()
        guard now - lastTickTime >= tickMinInterval else { return }
        lastTickTime = now
        guard !tickPlayers.isEmpty else { return }
        let p = tickPlayers[tickIndex % tickPlayers.count]
        tickIndex += 1
        p.currentTime = 0
        p.play()
    }

    /// 专注音效循环。Task 计时运行期间一直响，暂停 / 完成 / 删除即停；
    /// 换选音效时无缝切换。bundle 只有三段素材，按 AppSettings.FocusSound.asset 的
    /// 最近映射播放（诚实边界记录在 DESIGN_SPEC）。
    ///
    /// 坑：drag-sound.aiff 只有 0.066s、Pong.aiff 0.85s，本来是「点击反馈」用的短音。
    /// 对它们直接设 numberOfLoops = -1，会变成每秒十几次的连续噪音 —— 这就是
    /// 「切到 Task 之后音效一直响」的听感来源。短音按各自节奏间隔重播，
    /// 长的可循环素材才无缝循环。
    private func loopInterval(for asset: Sound) -> TimeInterval? {
        switch asset {
        case .drag: return 1.0     // Ticking：一秒一滴
        case .pong: return 0.9     // Heart Beat：略长于素材，留出心跳间隙
        case .notification, .focus: return nil  // Funky.m4a（1.69s）可无缝循环
        }
    }

    func startFocusLoop(asset: SoundManager.Sound) {
        let interval = loopInterval(for: asset)
        // 长音效靠 isPlaying（被系统中断后要能自愈）；短音效靠定时器，
        // 因为两滴之间 isPlaying 本来就是 false。
        let stillPlaying = interval == nil
            ? (focusPlayer?.isPlaying == true)
            : (focusLoopTimer?.isValid == true)
        guard !(focusLoopActive && focusLoopAsset == asset && stillPlaying) else { return }
        stopFocusLoop()
        let resource: (String, String)
        switch asset {
        case .drag: resource = ("drag-sound", "aiff")
        case .pong: resource = ("Pong", "aiff")
        case .notification, .focus: resource = ("Funky", "m4a")
        }
        guard let url = Bundle.main.url(forResource: resource.0, withExtension: resource.1),
              let player = try? AVAudioPlayer(contentsOf: url) else { return }
        player.numberOfLoops = interval == nil ? -1 : 0
        player.volume = 0.6
        player.prepareToPlay()
        player.play()
        focusPlayer = player
        focusLoopAsset = asset
        focusLoopActive = true
        if let interval {
            // 不捕获 self，避免 Timer 闭包跨并发域持有可变引用（Swift 6 会报错）
            let timer = Timer(timeInterval: interval, repeats: true) { _ in
                Task { @MainActor in
                    let manager = SoundManager.shared
                    guard manager.focusLoopActive,
                          manager.focusLoopAsset == asset,
                          let loopPlayer = manager.focusPlayer else { return }
                    loopPlayer.currentTime = 0
                    loopPlayer.play()
                }
            }
            // common mode：打开菜单 / 拖动 widget 时循环也不会卡住
            RunLoop.current.add(timer, forMode: .common)
            focusLoopTimer = timer
        }
    }

    func stopFocusLoop() {
        focusLoopTimer?.invalidate()
        focusLoopTimer = nil
        focusLoopActive = false
        focusPlayer?.stop()
        focusPlayer = nil
        focusLoopAsset = nil
    }

    func play(_ sound: Sound) {
        let now = CACurrentMediaTime()
        if let last = lastOneShotTime[sound], now - last < oneShotMinInterval { return }
        lastOneShotTime[sound] = now
        let resource: (String, String)
        switch sound {
        case .drag: resource = ("drag-sound", "aiff")
        case .pong: resource = ("Pong", "aiff")
        case .notification: resource = ("Funky", "m4a")
        case .focus: resource = ("Funky", "m4a")
        }
        // 优先复用预热好的播放器，避免同步解码
        if let warm = players["warm_\(resource.0)"] {
            warm.currentTime = 0
            warm.play()
            return
        }
        guard let url = Bundle.main.url(forResource: resource.0, withExtension: resource.1) else { return }
        guard let player = try? AVAudioPlayer(contentsOf: url) else { return }
        players[sound.rawValue] = player
        player.play()
    }
}

// MARK: - 触觉反馈（对标 "Adds tactile feedback ... while stretching the widget"）

enum HapticsService {
    static func tick() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    static func impact() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }
}

// MARK: - Apple Reminders 同步
//
// 对标 DeskMinder 的 CreateAppleReminder / fetchReminders / deleteReminderFromAppleReminders，
// 但它需要 `com.apple.security.personal-information.calendars` entitlement +
// NSRemindersUsageDescription，且当前工程开启 App Sandbox。
// 这里保留完整开关与状态反馈，接入 EventKit 前先显式提示，避免静默失败。
@MainActor
final class RemindersSyncService {
    static let shared = RemindersSyncService()
    var status: String = "未启用"

    func setEnabled(_ enabled: Bool) {
        status = enabled
            ? "需配置 calendars entitlement 后接入 EventKit"
            : "未启用"
    }
}
