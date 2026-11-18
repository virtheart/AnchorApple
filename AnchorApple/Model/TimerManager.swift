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
    /// 最近到期优先。暂停项按「冻结的剩余时间」参与排序 ——
    /// 暂停久了 fireDate 已经过期，按 fireDate 排会一直霸占第一位。
    var rings: [TimerReminder] {
        let now = Date()
        return active.filter { submitted.contains($0.id) }
            .sorted { $0.remaining(at: now) < $1.remaining(at: now) }
    }

    private var ticker: Timer?
    /// `now` 上一次发布的秒数：0.25s 轮询只为及时完成，不需要每次都刷新 UI
    private var lastPublishedSecond: Int = 0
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

    /// 与服务端口径一致的本地活跃数：已提交、未完成（running / paused）。草稿不计。
    var activeCount: Int {
        active.filter { submitted.contains($0.id) && $0.state != .completed }.count
    }

    /// 免费版按「同时活跃数量」限制（后台可配，默认 3）；未登录一律不允许创建。
    var canCreate: Bool { Entitlements.shared.canCreate(localActive: activeCount) }
    /// 菜单栏只显示真正在倒计时的下一条；暂停项不算「即将到点」，草稿更不算。
    var nextTimer: TimerReminder? {
        active.filter { $0.state == .running && submitted.contains($0.id) }
            .min { $0.fireDate < $1.fireDate }
    }

    /// 给「与 Apple 提醒事项同步」用的只读快照。同步服务不直接读这里的
    /// @Published 属性，避免订阅回调落在 willSet 阶段拿到旧值。
    func snapshot() -> ReminderSnapshot {
        ReminderSnapshot(active: active, history: history, submitted: submitted)
    }

    func start() {
        ticker?.invalidate()
        // 不捕获 self：Timer 闭包跨并发域持有可变引用会触发
        // #SendableClosureCaptures，直接走单例
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            Task { @MainActor in TimerManager.shared.tick() }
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
            let sound = FocusSound(rawValue: index)
            SoundManager.shared.startFocusLoop(asset: sound?.asset ?? .focus,
                                               rate: sound?.rate ?? 1.0)
        } else {
            SoundManager.shared.stopFocusLoop()
        }
    }

    private func tick() {
        let current = Date()
        // 0.25s 轮询只为及时触发完成；now 每秒发布一次就够。
        // 否则整棵 widget（圆环 / 胶囊 / 提示）每秒重算 4 次。
        let second = Int(current.timeIntervalSince1970)
        if second != lastPublishedSecond {
            lastPublishedSecond = second
            now = current
        }
        var changed = false
        // 只有「已提交」的计时才真正在跑。点「+」建出来、还挂在桌面上没回车的草稿
        // 一旦也算进这里，会表现为「放着一分钟不动，到点自己弹提醒」（实测 bug）。
        for index in active.indices
        where submitted.contains(active[index].id)
            && active[index].state == .running
            && active[index].fireDate <= current {
            active[index].state = .completed
            active[index].completedAt = current
            let finished = active[index]
            history.insert(finished, at: 0)
            // 对标 "Notifications style"：Blur screen notification 铺满一屏，
            // Standard 才走系统通知中心。
            if settings.usesBlurScreenNotification {
                ScreenNotificationPresenter.shared.present(timer: finished) { [weak self] minutes in
                    guard let self else { return }
                    // 「稍后再提醒」是用户已经确认过的计时，直接开始跑，不要变成草稿
                    _ = self.create(title: finished.title,
                                    duration: TimeInterval(minutes * 60),
                                    mode: finished.mode,
                                    startImmediately: true)
                }
            } else {
                NotificationService.shared.fire(timer: finished, sound: settings.playNotificationSound)
            }
            if settings.playNotificationSound { SoundManager.shared.play(.notification) }
            if settings.hapticFeedback { HapticsService.impact() }
            changed = true
            lastMessage = L("%@ completed", finished.displayTitle)
        }
        if changed {
            active.removeAll { $0.state == .completed }
            persist()
        }
    }

    /// - Parameter startImmediately: 建出来就立刻开始计时。
    ///   全局快捷键、全屏提醒里的「稍后提醒」走 true；点「+」建的是草稿，等回车提交才开始。
    @discardableResult
    func create(title: String, duration: TimeInterval, mode: TimerMode, startImmediately: Bool = false) -> Bool {
        guard AccountService.shared.isSignedIn else {
            lastMessage = L("Sign in to create reminders")
            NotificationCenter.default.post(name: .anchorRequireSignIn, object: nil)
            return false
        }
        guard canCreate else {
            let e = Entitlements.shared
            lastMessage = L("Free plan supports up to %lld active reminders. Upgrade to PRO for unlimited.",
                            e.activeLimit ?? e.freeActiveLimit)
            NotificationCenter.default.post(name: .anchorRequireUpgrade, object: nil)
            return false
        }
        guard duration > 0 else { return false }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // 空标题就保持空：展示层用 timer.displayTitle 回退到模式名，
        // 不把「新建提醒」这类预设文案固化进持久化数据与系统提醒事项。
        let timer = TimerReminder(title: trimmed,
                                  duration: duration,
                                  mode: mode)
        if startImmediately { submitted.insert(timer.id) }
        active.append(timer)
        lastMessage = nil
        persist()
        // 对标从 mouseUp 到动画启动仅 ~47ms；通知授权放到下个 runloop，
        // 避免同步阻塞展开动画首帧。
        // 用户第五轮纠错：点「+」创建草稿不发声，声音只出现在拉伸手势里。
        Task { @MainActor in
            // 草稿不排系统通知：用户可能压根不提交它，排了就等于到点必响。
            if startImmediately {
                NotificationService.shared.schedule(timer: timer, sound: settings.playNotificationSound)
            }
            if settings.hapticFeedback { HapticsService.tick() }
        }
        return true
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
        // 与 create() 保持一致：空标题保持空，展示层回退到模式名
        active[index].title = trimmed
        active[index].mode = mode
        let firstSubmit = !submitted.contains(id)
        if firstSubmit {
            // 提交这一刻才是计时的起点。草稿在桌面上挂了多久都不该被算进去 ——
            // 否则「建好 1 分钟不动」会直接到点，一提交就是 00:00。
            active[index].fireDate = Date().addingTimeInterval(active[index].duration)
            active[index].pausedRemaining = nil
            active[index].state = .running
        }
        // 活跃数按「已提交 + 未完成」统计，提交后自然 +1，不需要额外记账
        submitted.insert(id)
        persist()
        // 系统通知也在这里排：草稿阶段从来没排过，所以不会出现幽灵提醒
        if firstSubmit {
            NotificationService.shared.schedule(timer: active[index], sound: settings.playNotificationSound)
        }
    }

    /// 真实交互：点「+」直接创建一个默认 1 分钟定时器（不是弹出创建面板）
    func createDefault() {
        let mode: TimerMode = settings.defaultCreationType == 1 ? .task : .reminder
        _ = create(title: "", duration: 60, mode: mode)
    }

    /// 拉伸手柄 / 手动输入调整时长（对标 RubberTimerBlock + maxManualMinutes）
    func updateDuration(id: UUID, minutes: Int) {
        guard let index = active.firstIndex(where: { $0.id == id }) else { return }
        let clamped = max(1, min(DMDesign.maxManualMinutes, minutes))
        active[index].duration = TimeInterval(clamped * 60)
        active[index].fireDate = Date().addingTimeInterval(active[index].duration)
        // 草稿没有排过系统通知，改时长自然也无需重排
        if submitted.contains(id) {
            NotificationService.shared.cancel(id: id)
            NotificationService.shared.schedule(timer: active[index], sound: settings.playNotificationSound)
        }
        persist()
    }

    /// 暂停 / 继续。暂停时冻结剩余时间并撤掉系统通知；
    /// 继续时用冻结的剩余时间重算 fireDate，而不是接着旧的绝对时间跑。
    func togglePause(id: UUID) {
        guard let index = active.firstIndex(where: { $0.id == id }) else { return }
        switch active[index].state {
        case .running:
            active[index].pausedRemaining = active[index].remaining(at: Date())
            active[index].state = .paused
            NotificationService.shared.cancel(id: id)
        case .paused:
            let remaining = active[index].pausedRemaining ?? active[index].duration
            active[index].state = .running
            active[index].fireDate = Date().addingTimeInterval(remaining)
            active[index].pausedRemaining = nil
            NotificationService.shared.schedule(timer: active[index],
                                               sound: settings.playNotificationSound)
        case .completed:
            return
        }
        if settings.hapticFeedback { HapticsService.tick() }
        persist()
    }

    /// 清空历史（History 页的 Clear All）
    func clearHistory() {
        guard !history.isEmpty else { return }
        history.removeAll()
        persist()
    }

    /// 提示条自动消失时调用
    func clearMessage() {
        lastMessage = nil
    }

    /// 重启后把过期但仍在列表里的定时器补记为完成
    private func reconcileOnLaunch() {
        let current = Date()
        var changed = false
        for index in active.indices {
            guard active[index].state == .running else { continue }
            // 未提交的草稿从来没开始计时：只把预览用的 fireDate 顶到「现在 + 时长」，
            // 既不补记为完成，也不会平白多出一条历史。
            guard submitted.contains(active[index].id) else {
                active[index].fireDate = current.addingTimeInterval(active[index].duration)
                changed = true
                continue
            }
            guard active[index].fireDate <= current else { continue }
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

    // MARK: - 账号同步（见 SyncService）

    /// 需要上传的计时器：已提交的进行中项 + 全部历史。未提交的胶囊草稿不同步。
    func syncableWire() -> [SyncService.Wire] {
        (active.filter { submitted.contains($0.id) } + history).map(Self.wire(from:))
    }

    private static func ms(_ d: Date) -> Int64 { Int64((d.timeIntervalSince1970 * 1000).rounded()) }

    static func wire(from t: TimerReminder) -> SyncService.Wire {
        SyncService.Wire(id: t.id.uuidString.lowercased(), title: t.title, duration: t.duration,
                         createdAt: ms(t.createdAt), fireDate: ms(t.fireDate),
                         mode: t.mode.rawValue, state: t.state.rawValue,
                         pausedRemaining: t.pausedRemaining, completedAt: t.completedAt.map(ms))
    }

    /// 应用来自其他设备的变更（不会回传：SyncService 已先记下该版本）。
    /// - silentIfExpired: 首次全量合并时，已过期的进行中项直接记为完成，不补发通知。
    func applyRemote(_ w: SyncService.Wire, silentIfExpired: Bool = false) {
        guard let id = UUID(uuidString: w.id) else { return }
        var t = TimerReminder(id: id, title: w.title, duration: w.duration,
                              createdAt: Date(timeIntervalSince1970: Double(w.createdAt) / 1000),
                              mode: TimerMode(rawValue: w.mode) ?? .reminder,
                              state: TimerState(rawValue: w.state) ?? .running)
        t.fireDate = Date(timeIntervalSince1970: Double(w.fireDate) / 1000)
        t.pausedRemaining = w.pausedRemaining
        t.completedAt = w.completedAt.map { Date(timeIntervalSince1970: Double($0) / 1000) }
        if t.state == .running, t.fireDate <= Date(), silentIfExpired {
            t.state = .completed
            t.completedAt = t.fireDate
        }
        active.removeAll { $0.id == id }
        history.removeAll { $0.id == id }
        if t.state == .completed {
            submitted.remove(id)
            history.append(t)
            history.sort { ($0.completedAt ?? $0.fireDate) > ($1.completedAt ?? $1.fireDate) }
            NotificationService.shared.cancel(id: id)
        } else {
            active.append(t)
            submitted.insert(id)
            NotificationService.shared.cancel(id: id)
            if t.state == .running {
                NotificationService.shared.schedule(timer: t, sound: settings.playNotificationSound)
            }
        }
        persist()
    }

    func applyRemoteDelete(id: UUID) {
        let had = active.contains { $0.id == id } || history.contains { $0.id == id }
        guard had else { return }
        active.removeAll { $0.id == id }
        history.removeAll { $0.id == id }
        submitted.remove(id)
        NotificationService.shared.cancel(id: id)
        persist()
    }

    private func persist() {
        syncFocusLoop()
        // 历史只保留最近 500 条，避免 timers.json 无限增长
        if history.count > 500 {
            history = Array(history.prefix(500))
        }
        let store = Store(active: active, history: history, submitted: Array(submitted))
        guard let data = try? JSONEncoder().encode(store) else { return }
        try? data.write(to: storeURL, options: .atomic)
        // 所有变更路径都走 persist()，在这里兜底一次同步最省心；
        // 服务内部有去抖 + 开关判断，关闭时是零成本的早退。
        RemindersSyncService.shared.schedule(snapshot())
        // 账号同步：去抖 + 差异推送；未登录时是零成本的早退
        SyncService.shared.localChanged()
    }

    private func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let store = try? JSONDecoder().decode(Store.self, from: data) else { return }
        active = store.active
        history = store.history
        submitted = Set(store.submitted ?? [])
    }
}
