import Foundation

enum TimerMode: String, Codable, CaseIterable, Identifiable {
    case reminder = "Reminder"
    case task = "Task"
    var id: String { rawValue }
}

enum TimerState: String, Codable {
    case running
    case paused
    case completed
}

/// 对标 DeskMinder 的 TimerReminder / TimerType：一个计时器同时可以是提醒或任务。
struct TimerReminder: Identifiable, Codable, Equatable {
    var id: UUID
    var title: String
    var duration: TimeInterval
    var createdAt: Date
    var fireDate: Date
    var mode: TimerMode
    var state: TimerState
    var pausedRemaining: TimeInterval?
    var completedAt: Date?

    init(id: UUID = UUID(),
         title: String,
         duration: TimeInterval,
         createdAt: Date = Date(),
         mode: TimerMode = .reminder,
         state: TimerState = .running) {
        self.id = id
        self.title = title
        self.duration = duration
        self.createdAt = createdAt
        self.fireDate = createdAt.addingTimeInterval(duration)
        self.mode = mode
        self.state = state
    }

    func remaining(at now: Date) -> TimeInterval {
        if state == .paused, let pausedRemaining { return max(0, pausedRemaining) }
        return max(0, fireDate.timeIntervalSince(now))
    }

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, 1 - remaining(at: Date()) / duration))
    }

    /// 本地化的模式名（Task / 提醒）。标题为空时界面只显示这个，
    /// 不再写「新建提醒」这类预设标题进数据。
    var modeTitle: String { L(mode == .task ? "Task" : "Reminder") }

    /// 统一显示名：空标题回退到模式名。
    /// 刻意**不把默认标题写进数据** —— 早期版本在创建 / 提交时写入
    /// L("New Reminder")，语言一固化就再也切不回来，而且系统提醒事项、
    /// 通知、全屏提醒里会到处出现「新建提醒」。现在只在展示层回退。
    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // 旧数据里已经写死的「新建提醒」也按空处理，否则升级后仍会显示预设文案
        return trimmed.isEmpty || hasLegacyPlaceholderTitle ? modeTitle : trimmed
    }

    /// 旧数据兼容：早期版本写死过的中英预设标题，进编辑态 / 展示时都清掉。
    var hasLegacyPlaceholderTitle: Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return ["New Reminder", "New Task", "新建提醒", "新建任务"].contains(trimmed)
    }

    static func mmss(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval.rounded(.up)))
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
        }
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
