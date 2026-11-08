import SwiftUI

/// 菜单栏里 All History 对应的独立窗口（对标 HistoryView / Delete All History）。
struct HistoryWindowView: View {
    @EnvironmentObject var timers: TimerManager
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("All History").font(.headline)
                Spacer()
                Button("Delete All History", role: .destructive) { timers.clearHistory() }
                    .disabled(timers.history.isEmpty)
            }
            if timers.history.isEmpty {
                Spacer()
                HStack {
                    Spacer()
                    Text("All your timers will appear here")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Spacer()
            } else {
                List(timers.history) { item in
                    HStack {
                        Image(systemName: item.mode == .task ? "checkmark.circle" : "bell")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading) {
                            Text(item.title).lineLimit(1)
                            Text(item.completedAt ?? item.createdAt, style: .date)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(TimerReminder.mmss(item.duration))
                            .font(.caption.monospaced())
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 460, height: 360)
    }
}
