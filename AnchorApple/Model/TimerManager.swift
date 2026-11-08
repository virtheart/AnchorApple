import Foundation
import SwiftUI
import Combine

/// 对标 DeskMinder 的 TimerManager：负责创建、暂停、稍后提醒、完成入库。
/// 持久化用 Codable + JSON（对标的 SwiftData 在本地等价，避免沙盒 ModelContainer 配置依赖）。
@MainActor
final class TimerManager: ObservableObject {
    static let shared = TimerManager()

    @Published var active: [TimerReminder] = []
    @Published var history: [TimerReminder] = []
    @Published var now = Date()
    @Published var lastMessage: String?
    /// 已提交（回车 / ↑）的定时器显示为白色进度圆环；未提交的是正在编辑的胶囊草稿。
    @Published var submitted: Set<UUID> = []

    var draft: TimerReminder? { active.first { !submitted.contains($0.id) } }
    /// 最近到期优先：圆环不再按创建顺序，而是按 fireDate 升序，
    /// 「马上就到」的那条排第一位（最靠近按钮）。
    var rings: [TimerReminder] {
        active.filter { submitted.contains($0.id) }.sorted { $0.fireDate < $1.fireDate }
    }

    private var ticker: Timer?
    private let settings = AppSettings.shared
    private var cancellables: Set<AnyCancellable> = []

    private var storeURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("AnchorApple", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("timers.json")
    }

    private struct Store: Codable {
        var active: [TimerReminder]
        var history: [TimerReminder]
        /// Optional 以兼容旧存档（缺 key 时按空集合处理）
        var submitted: [UUID]?
    }

    private init() {
        load()
        // @Published 是在 willSet 阶段把「新值」发给订阅者的，此刻属性本身
        // 仍是旧值（实测：sink 收到 false，读 settings.playFocusSound 却是 true）。
        // 因此必须直接用订阅收到的新值，绝不能回读 settings —— 否则开关会
        // 滞后一拍：关掉 Sounds 还在滴答、再点开反而停了。
        settings.$playFocusSound.combineLatest(settings.$soundIndex)
            .dropFirst()
            .sink { [weak self] enabled, index in
                self?.syncFocusLoop(soundsEnabled: enabled, soundIndex: index)
            }
            .store(in: &cancellables)
    }

    var canCreate: Bool { settings.isPro || active.count < DMDesign.freeTimerLimit }
    var nextTimer: TimerReminder? {
        active.filter { $0.state != .completed }.min { $0.fireDate < $1.fireDate }
    }

    func start() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        reconcileOnLaunch()
    }

    func stop() {
        ticker?.invalidate(); ticker = nil
        SoundManager.shared.stopFocusLoop()
    }

    /// 专注音效（对标 "Sounds (only for Tasks)"）：只有「已提交、正在计时的 Task」
    /// 才循环播放所选音效，暂停 / 完成 / 删除 / 切回 Reminder 都会停。
    /// 所有变更路径都走 persist()，在这里兜底同步最省心。
    ///
    /// 关键：点「+」建出来的胶囊草稿 state 也是 .running，但它还在编辑中、
    /// 倒计时并未真正开始。若把它算进来，用户在胶囊上把图标切到 Task 就会
    /// 立刻启动无限循环音效（表现为「一点 Task 就一直响」）。只有 submit()
    /// 把它放进 submitted 之后才算「计时进行中」。
    /// - Parameters:
    ///   - soundsEnabled / soundIndex: Combine 订阅直接给的新值；
    ///     persist() 等常规路径不传，才回读 settings（那时属性已写入，是准确值）。
    private func syncFocusLoop(soundsEnabled: Bool? = nil, soundIndex: Int? = nil) {
        let enabled = soundsEnabled ?? settings.playFocusSound
        let index = soundIndex ?? settings.soundIndex
        let hasRunningTask = active.contains {
            $0.state == .running && $0.mode == .task && submitted.contains($0.id)
        }
        let shouldPlay = enabled && hasRunningTask
        if shouldPlay {
            SoundManager.shared.startFocusLoop(
                asset: FocusSound(rawValue: index)?.asset ?? .focus)
        } else {
            SoundManager.shared.stopFocusLoop()
        }
    }

    private func tick() {
        now = Date()
        var changed = false
        for index in active.indices where active[index].state == .running && active[index].fireDate <= now {
            active[index].state = .completed
            active[index].completedAt = now
            let finished = active[index]
            history.insert(finished, at: 0)
            // 对标 "Notifications style"：Blur screen notification 铺满一屏，
            // Standard 才走系统通知中心。
            if settings.usesBlurScreenNotification {
                ScreenNotificationPresenter.shared.present(timer: finished) { [weak self] minutes in
                    guard let self else { return }
                    _ = self.create(title: finished.title,
                                    duration: TimeInterval(minutes * 60),
                                    mode: finished.mode)
                }
            } else {
                NotificationService.shared.fire(timer: finished, sound: settings.playNotificationSound)
            }
            if settings.playNotificationSound { SoundManager.shared.play(.notification) }
            if settings.hapticFeedback { HapticsService.impact() }
            changed = true
            lastMessage = L("%@ completed", finished.title)
        }
        if changed {
            active.removeAll { $0.state == .completed }
            persist()
        }
    }

    @discardableResult
    func create(title: String, duration: TimeInterval, mode: TimerMode) -> Bool {
        guard canCreate else {
            lastMessage = L("Free version supports up to %lld reminders. Upgrade to PRO for unlimited.",
                            DMDesign.freeTimerLimit)
            return false
        }
        guard duration > 0 else { return false }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let timer = TimerReminder(title: trimmed.isEmpty ? L(mode == .task ? "New Task" : "New Reminder") : trimmed,
                                  duration: duration,
                                  mode: mode)
        active.append(timer)
        lastMessage = nil
        persist()
        // 对标从 mouseUp 到动画启动仅 ~47ms；通知授权放到下个 runloop，
        // 避免同步阻塞展开动画首帧。
        // 用户第五轮纠错：点「+」创建草稿不发声，声音只出现在拉伸手势里。
        Task { @MainActor in
            NotificationService.shared.schedule(timer: timer, sound: settings.playNotificationSound)
            if settings.hapticFeedback { HapticsService.tick() }
        }
        return true
    }

    func togglePause(id: UUID) {
        guard let index = active.firstIndex(where: { $0.id == id }) else { return }
        if active[index].state == .running {
            active[index].pausedRemaining = active[index].remaining(at: Date())
            active[index].state = .paused
            NotificationService.shared.cancel(id: id)
        } else if active[index].state == .paused {
            active[index].fireDate = Date().addingTimeInterval(active[index].pausedRemaining ?? 0)
            active[index].pausedRemaining = nil
            active[index].state = .running
            NotificationService.shared.schedule(timer: active[index], sound: settings.playNotificationSound)
        }
        persist()
    }

    func complete(id: UUID) {
        guard let index = active.firstIndex(where: { $0.id == id }) else { return }
        active[index].state = .completed
        active[index].completedAt = Date()
        history.insert(active[index], at: 0)
        active.remove(at: index)
        NotificationService.shared.cancel(id: id)
        persist()
    }

    func delete(id: UUID) {
        active.removeAll { $0.id == id }
        submitted.remove(id)
        NotificationService.shared.cancel(id: id)
        persist()
    }

    /// 点时间块图标：Reminder(时钟) <-> Task(对勾) 实时切换
    func setMode(id: UUID, mode: TimerMode) {
        guard let index = active.firstIndex(where: { $0.id == id }) else { return }
        active[index].mode = mode
        persist()
    }

    /// 回车 / ↑：提交草稿，胶囊消失、变成白色进度圆环开始倒计时
    func submit(id: UUID, title: String, mode: TimerMode) {
        guard let index = active.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        active[index].title = trimmed.isEmpty ? (mode == .task ? "New Task" : "New Reminder") : trimmed
        active[index].mode = mode
        submitted.insert(id)
        persist()
    }

    /// 对标 CreateSnoozeTimer
    func snooze(id: UUID, minutes: Int = 5) {
        guard let index = active.firstIndex(where: { $0.id == id }) else { return }
        let title = active[index].title
        let mode = active[index].mode
        delete(id: id)
        _ = create(title: title, duration: TimeInterval(minutes * 60), mode: mode)
    }

    /// 真实交互：点「+」直接创建一个默认 1 分钟定时器（不是弹出创建面板）
    func createDefault() {
        let mode: TimerMode = settings.defaultCreationType == 1 ? .task : .reminder
        _ = create(title: "", duration: 60, mode: mode)
    }

    func updateTitle(id: UUID, title: String) {
        guard let index = active.firstIndex(where: { $0.id == id }) else { return }
        active[index].title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        persist()
    }

    /// 拉伸手柄 / 手动输入调整时长（对标 RubberTimerBlock + maxManualMinutes）
    func updateDuration(id: UUID, minutes: Int) {
        guard let index = active.firstIndex(where: { $0.id == id }) else { return }
        let clamped = max(1, min(DMDesign.maxManualMinutes, minutes))
        active[index].duration = TimeInterval(clamped * 60)
        active[index].fireDate = Date().addingTimeInterval(active[index].duration)
        NotificationService.shared.cancel(id: id)
        NotificationService.shared.schedule(timer: active[index], sound: settings.playNotificationSound)
        persist()
    }

    func clearHistory() {
        history.removeAll()
        persist()
    }

    /// 重启后把过期但仍在列表里的定时器补记为完成
    private func reconcileOnLaunch() {
        let current = Date()
        var changed = false
        for index in active.indices where active[index].state == .running && active[index].fireDate <= current {
            active[index].state = .completed
            active[index].completedAt = active[index].fireDate
            history.insert(active[index], at: 0)
            changed = true
        }
        if changed {
            active.removeAll { $0.state == .completed }
            persist()
        }
    }

    private func persist() {
        syncFocusLoop()
        let store = Store(active: active, history: history, submitted: Array(submitted))
        guard let data = try? JSONEncoder().encode(store) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    private func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let store = try? JSONDecoder().decode(Store.self, from: data) else { return }
        active = store.active
        history = store.history
        submitted = Set(store.submitted ?? [])
    }
}
