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
    var appleReminderID: String?

    init(id: UUID = UUID(),
         title: String,
         duration: TimeInterval,
         createdAt: Date = Date(),
         mode: TimerMode = .reminder,
         state: TimerState = .running,
         appleReminderID: String? = nil) {
        self.id = id
        self.title = title
        self.duration = duration
        self.createdAt = createdAt
        self.fireDate = createdAt.addingTimeInterval(duration)
        self.mode = mode
        self.state = state
        self.appleReminderID = appleReminderID
    }

    func remaining(at now: Date) -> TimeInterval {
        if state == .paused, let pausedRemaining { return max(0, pausedRemaining) }
        return max(0, fireDate.timeIntervalSince(now))
    }

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, 1 - remaining(at: Date()) / duration))
    }

    static func mmss(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval.rounded(.up)))
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
        }
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
