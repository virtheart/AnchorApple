import Foundation
import EventKit
import Combine
import os

// MARK: - 与系统「提醒事项」的单向镜像

/// 传给同步服务的数据快照。刻意不让服务回读 TimerManager 的属性：
/// `@Published` 在 willSet 阶段发值，回调里读到的会是旧数组
/// （第七轮修 Focus Sounds 时实测过同一个坑）。
struct ReminderSnapshot {
    let active: [TimerReminder]
    let history: [TimerReminder]
    let submitted: Set<UUID>
}

/// 对标设置页 "Sync with Apple Reminders"：把 Anchor 里**已提交**的计时镜像成
/// `EKReminder`，借 iCloud 出现在 Apple Watch / iPhone / iPad。
///
/// 设计取舍（详见 DESIGN_SPEC §9）：
/// - **单向**：只写系统，系统端的手动改动不回写 Anchor，避免双向冲突。
/// - **去重用 `EKReminder.notes` 里的 `anchor://timer/<uuid>`**：
///   UserDefaults 里 `[uuid: calendarItemIdentifier]` 只是快速路径。
///   只靠 identifier 映射的话，清缓存 / 重装后会重复创建条目；
///   每次有「新建」或「待清理」时全量反查一次 notes 兜底。
/// - **草稿不同步**：点「+」出来的胶囊还在编辑，不该在系统提醒事项里留垃圾；
///   只有 `submitted` 里的计时才是真正开始了的。
/// - **授权只在开关打开后请求**，且只在 notDetermined 时弹一次系统框。
/// - **关闭开关不删除已创建的条目**：不破坏用户可能已编辑过的数据；
///   重新打开时靠 notes 反查自动接上。
@MainActor
final class RemindersSyncService: ObservableObject {
    static let shared = RemindersSyncService()

    private static let notePrefix = "anchor://timer/"
    private static let mappingKey = "AnchorApple.remindersSync.mapping"
    private static let log = Logger(subsystem: "com.virtheart.anchor",
                                    category: "reminders-sync")

    private let store = EKEventStore()
    private let settings = AppSettings.shared
    private var cancellables = Set<AnyCancellable>()
    private var isEnabled = false
    private var didReceiveInitialValue = false
    private var requestingAccess = false
    private var pending: ReminderSnapshot?
    private var pendingAllowsPrompt = false
    private var debounce: Task<Void, Never>?

    /// 设置页展示的同步状态文案（已经过 `L()` 本地化）
    @Published private(set) var statusMessage: String?

    private init() {}

    /// App 启动时调用一次。订阅的初始值会顺带做一次启动同步（若开关已开）。
    func start() {
        settings.$syncWithReminders
            .removeDuplicates()
            .sink { [weak self] enabled in
                guard let self else { return }
                // 只用订阅收到的新值，绝不回读 settings.syncWithReminders
                self.isEnabled = enabled
                // 系统授权框只在用户「主动把开关从关拨到开」时弹；启动时的
                // 初始值和计时变更都静默，避免刚开机就跳 TCC 弹窗。
                let allowsPrompt = self.didReceiveInitialValue && enabled
                self.didReceiveInitialValue = true
                if enabled {
                    self.schedule(TimerManager.shared.snapshot(), allowsPrompt: allowsPrompt)
                } else {
                    self.debounce?.cancel()
                    self.debounce = nil
                    self.pending = nil
                    self.pendingAllowsPrompt = false
                    self.statusMessage = nil
                }
            }
            .store(in: &cancellables)
    }

    /// 由 TimerManager 在每次 persist() 后调用。拉伸手柄每跨 1 分钟都会
    /// persist 一次，这里做 0.6s 去抖，避免连续写 EventKit。
    func schedule(_ snapshot: ReminderSnapshot, allowsPrompt: Bool = false) {
        guard isEnabled else { return }
        pending = snapshot
        pendingAllowsPrompt = pendingAllowsPrompt || allowsPrompt
        debounce?.cancel()
        debounce = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self, let snapshot = self.pending else { return }
            let prompt = self.pendingAllowsPrompt
            self.pending = nil
            self.pendingAllowsPrompt = false
            await self.perform(snapshot, allowsPrompt: prompt)
        }
    }

    /// 设置页的「Sync Now」：跳过 600ms 去抖，立即对账一次。
    /// 仍然只在用户主动点击时允许弹 TCC 授权框。
    func syncNow() {
        guard isEnabled else {
            statusMessage = L("Toggle this switch again to grant Reminders access.")
            return
        }
        let snapshot = TimerManager.shared.snapshot()
        debounce?.cancel()
        debounce = nil
        pending = nil
        pendingAllowsPrompt = false
        Task { @MainActor in
            await perform(snapshot, allowsPrompt: true)
        }
    }

    // MARK: 授权

    private func ensureAccess(allowsPrompt: Bool) async -> Bool {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess:
            return true
        case .writeOnly:
            // 只能写不能读，无法去重 / 更新 / 清理，硬同步必然产生重复条目
            statusMessage = L("Full access to Reminders is required to keep items in sync.")
            return false
        case .denied, .restricted:
            statusMessage = L("Reminders access was denied. Enable it in System Settings › Privacy & Security › Reminders.")
            return false
        case .notDetermined:
            guard allowsPrompt else {
                statusMessage = L("Toggle this switch again to grant Reminders access.")
                return false
            }
            guard !requestingAccess else { return false }
            requestingAccess = true
            defer { requestingAccess = false }
            do {
                let granted = try await store.requestFullAccessToReminders()
                if !granted {
                    statusMessage = L("Reminders access was denied. Enable it in System Settings › Privacy & Security › Reminders.")
                }
                return granted
            } catch {
                Self.log.error("requestFullAccessToReminders failed: \(error.localizedDescription, privacy: .public)")
                statusMessage = L("Could not sync with Reminders.")
                return false
            }
        @unknown default:
            return false
        }
    }

    // MARK: 对账

    private func perform(_ snapshot: ReminderSnapshot, allowsPrompt: Bool) async {
        guard await ensureAccess(allowsPrompt: allowsPrompt) else { return }

        let desired = snapshot.active.filter { snapshot.submitted.contains($0.id) }
        let desiredIDs = Set(desired.map { $0.id.uuidString })
        let completedIDs = Set(snapshot.history
            .filter { snapshot.submitted.contains($0.id) }
            .map { $0.id.uuidString })

        var mapping = loadMapping()
        let missing = desired.filter { mapping[$0.id.uuidString] == nil }
        let stale = mapping.keys.filter { !desiredIDs.contains($0) && !completedIDs.contains($0) }

        // 有新建或待清理时全量反查一次 notes：这是防止重复创建的最后一道保险。
        // 其余「只改时长 / 只改标题」的场景走 identifier 快速路径，不扫全库。
        if !missing.isEmpty || !stale.isEmpty {
            for reminder in await fetchAllReminders() {
                guard let uuid = Self.uuid(from: reminder.notes) else { continue }
                mapping[uuid] = reminder.calendarItemIdentifier
            }
        }

        var changed = false
        /// 有任何一条 save / complete / remove / commit 失败，
        /// 末尾就不要显示「Synced N」这种成功文案
        var hadError = false

        for timer in desired {
            let uuid = timer.id.uuidString
            let item: EKReminder
            let isNew: Bool
            if let identifier = mapping[uuid],
               let existing = store.calendarItem(withIdentifier: identifier) as? EKReminder {
                item = existing
                isNew = false
            } else {
                guard let calendar = store.defaultCalendarForNewReminders()
                        ?? store.calendars(for: .reminder).first else {
                    Self.log.error("no writable Reminders calendar available")
                    statusMessage = L("Could not sync with Reminders.")
                    return
                }
                let created = EKReminder(eventStore: store)
                created.calendar = calendar
                created.notes = Self.notePrefix + uuid
                item = created
                isNew = true
            }

            // 只对真正变化的条目落盘：拉伸改时长会连续 persist，全量重写 alarm
            // 会让 iCloud 每次都同步一遍所有提醒。
            guard isNew || needsUpdate(timer, comparedTo: item) else {
                mapping[uuid] = item.calendarItemIdentifier
                continue
            }
            apply(timer, to: item)
            do {
                try store.save(item, commit: false)
                mapping[uuid] = item.calendarItemIdentifier
                changed = true
            } catch {
                Self.log.error("save reminder failed: \(error.localizedDescription, privacy: .public)")
                hadError = true
            }
        }

        // 到期完成：Apple Watch / iPhone 上应看到「已完成」而不是凭空消失
        for (uuid, identifier) in mapping where completedIDs.contains(uuid) {
            guard let item = store.calendarItem(withIdentifier: identifier) as? EKReminder,
                  !item.isCompleted else { continue }
            item.isCompleted = true
            do {
                try store.save(item, commit: false)
                changed = true
            } catch {
                Self.log.error("complete reminder failed: \(error.localizedDescription, privacy: .public)")
                hadError = true
            }
        }

        // 用户主动删除的计时（不在 active、也不在 history）：清掉对应系统条目
        for uuid in stale {
            if let identifier = mapping[uuid],
               let item = store.calendarItem(withIdentifier: identifier) as? EKReminder {
                do {
                    try store.remove(item, commit: false)
                    changed = true
                } catch {
                    Self.log.error("remove reminder failed: \(error.localizedDescription, privacy: .public)")
                hadError = true
                }
            }
            mapping.removeValue(forKey: uuid)
        }

        if changed {
            do { try store.commit() } catch {
                Self.log.error("commit failed: \(error.localizedDescription, privacy: .public)")
                hadError = true
            }
        }
        saveMapping(mapping)
        // 有失败就不要报「已同步 N 条」，否则用户会以为系统提醒事项里是全的
        if hadError {
            statusMessage = L("Could not sync with Reminders.")
        } else {
            statusMessage = desired.isEmpty ? nil : L("Synced %lld reminders", desired.count)
        }
    }

    /// 只有标题 / 到期时间 / 完成态真的变了才写回 EventKit。
    /// 以 alarm 的 absoluteDate（绝对时间）为主判据：dueDateComponents 是
    /// 带时区的 DateComponents，跨时区反算容易误判，这里只检查它没丢。
    private func needsUpdate(_ timer: TimerReminder, comparedTo item: EKReminder) -> Bool {
        if item.title != timer.displayTitle { return true }
        if item.isCompleted { return true }
        if item.dueDateComponents == nil { return true }
        guard let alarm = item.alarms?.first?.absoluteDate,
              item.alarms?.count == 1,
              abs(alarm.timeIntervalSince(timer.fireDate)) <= 1 else { return true }
        return false
    }

    private func apply(_ timer: TimerReminder, to item: EKReminder) {
        // 系统「提醒事项」的标题不能为空；空标题用本地化模式名兜底
        item.title = timer.displayTitle
        item.isCompleted = false
        let gregorian = Calendar(identifier: .gregorian)
        var components = gregorian.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: timer.fireDate)
        components.calendar = gregorian
        components.timeZone = TimeZone.current
        item.dueDateComponents = components
        // 清掉旧 alarm 再挂一条，避免拉伸改时长后残留多个到点提醒
        if let alarms = item.alarms {
            for alarm in alarms { item.removeAlarm(alarm) }
        }
        item.addAlarm(EKAlarm(absoluteDate: timer.fireDate))
    }

    private func fetchAllReminders() async -> [EKReminder] {
        let predicate = store.predicateForReminders(in: nil)
        return await withCheckedContinuation { continuation in
            _ = store.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: reminders ?? [])
            }
        }
    }

    // MARK: 映射持久化

    private func loadMapping() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: Self.mappingKey) as? [String: String] ?? [:]
    }

    private func saveMapping(_ mapping: [String: String]) {
        UserDefaults.standard.set(mapping, forKey: Self.mappingKey)
    }

    private static func uuid(from notes: String?) -> String? {
        guard let notes, notes.hasPrefix(notePrefix) else { return nil }
        let value = String(notes.dropFirst(notePrefix.count))
        return UUID(uuidString: value) == nil ? nil : value
    }
}
