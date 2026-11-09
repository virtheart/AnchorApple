import SwiftUI
import AppKit
import Combine

/// 快捷键页：全局快捷键 / 快速计时。
///
/// 录制器只属于这一页，所以连同承接按键的 `KeyCaptureHost` 一起放在这里；
/// 切走本页时录制自然结束。捕获结果只在页级订阅一次，避免每行各写回一遍。
struct ShortcutsPane: View {
    @EnvironmentObject var settings: AppSettings
    @StateObject private var recorder = ShortcutRecorder()

    var body: some View {
        Form {
            Section {
                LabeledContent("Open Widget") { hotKeyButton(.openWidget) }
                LabeledContent("Cancel Last Reminder") { hotKeyButton(.cancelLastReminder) }
            } header: {
                Text("General Shortcuts")
            } footer: {
                Text("Click the button to start recording the shortcut.")
            }

            Section {
                ForEach(settings.fastShortcuts.indices, id: \.self) { index in
                    LabeledContent {
                        hotKeyButton(.fast(index))
                    } label: {
                        HStack(spacing: 8) {
                            minutesField(index: index)
                            Text("min timer")
                        }
                    }
                }
            } header: {
                Text("Fast Shortcuts")
            } footer: {
                Text("Shortcuts for quickly creating reminders with a selected time.")
            }
        }
        .background(KeyCaptureHost(recorder: recorder).frame(width: 0, height: 0))
        .onReceive(recorder.$captured.compactMap { $0 }) { binding in
            guard let target = recorder.target else { return }
            recorder.finishRecording(binding, for: target)
        }
    }

    private func minutesField(index: Int) -> some View {
        TextField("", value: Binding(
            get: {
                settings.fastShortcuts.indices.contains(index)
                    ? settings.fastShortcuts[index].minutes : 5
            },
            set: { newValue in
                guard settings.fastShortcuts.indices.contains(index) else { return }
                settings.fastShortcuts[index].minutes = max(1, min(DMDesign.maxManualMinutes, newValue))
            }
        ), format: .number)
        .textFieldStyle(.roundedBorder)
        .multilineTextAlignment(.center)
        .controlSize(.small)
        .frame(width: 56)
    }

    /// 显示当前绑定，点击进入录制
    private func hotKeyButton(_ which: HotKeyTarget) -> some View {
        Button {
            recorder.startRecording(for: which)
        } label: {
            if recorder.isRecording && recorder.target == which {
                Text("Press keys…")
            } else {
                // 读 revision 是为了在绑定变化后让这段视图重新求值
                Text(recorder.currentDisplay(which))
                    .monospaced()
                    .id(recorder.bindingRevision)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(recorder.isRecording && recorder.target == which)
    }
}

/// 把录制用的 key capture view 塞进 SwiftUI 视图树，
/// 它才能拿到 first responder 收到真实按键。
private struct KeyCaptureHost: NSViewRepresentable {
    let recorder: ShortcutRecorder

    func makeNSView(context: Context) -> NSView {
        let view = recorder.captureView
        view.frame = .zero
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}