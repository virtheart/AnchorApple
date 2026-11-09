import AppKit
import SwiftUI
import Combine
import Carbon.HIToolbox

/// 全局快捷键（Carbon `RegisterEventHotKey`）。
///
/// 对标宣传页 "Menu bar Mode"：可以把小组件从桌面藏起来，需要时用快捷键唤出。
/// Carbon 热键不需要辅助功能权限，也不会抢走别的 App 的按键。
///
/// 绑定以 (keyCode, carbonModifiers) 存进 UserDefaults，重启后自动恢复。
struct HotKeyBinding: Codable, Equatable {
    /// 虚拟键码（`NSEvent.keyCode`，存成 Int32 便于 JSON）
    var keyCode: Int32
    /// Carbon 修饰键掩码：cmdKey 256 / shiftKey 512 / optionKey 2048 / controlKey 4096
    var modifiers: Int

    init(keyCode: Int32, modifiers: Int) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// 从 NSEvent 的修饰键转 Carbon 掩码
    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> Int {
        var m = 0
        if flags.contains(.command) { m |= Int(cmdKey) }
        if flags.contains(.shift) { m |= Int(shiftKey) }
        if flags.contains(.option) { m |= Int(optionKey) }
        if flags.contains(.control) { m |= Int(controlKey) }
        return m
    }

    /// 显示用文本，例如 "⌥⌘A"
    var displayText: String {
        var s = ""
        if modifiers & Int(controlKey) != 0 { s += "⌃" }
        if modifiers & Int(optionKey) != 0 { s += "⌥" }
        if modifiers & Int(shiftKey) != 0 { s += "⇧" }
        if modifiers & Int(cmdKey) != 0 { s += "⌘" }
        return s + HotKeyBinding.keyName(for: keyCode)
    }

    /// 虚拟键码 → 字符。macOS 的 keyCode **不是 ASCII**：
    /// 字母是 0/1/2/3/5/4/6/7/8/9/11/45/38/40/37/41/39/32/42/34/31/35/12/13/14/15/17/16，
    /// 数字 1-9/0 是 18-21/23/22/26/28/25/29。
    /// 旧实现把 49-57 当数字键，导致数字键全显示 "Key N"、空格键被误判成 "1"。
    private static let keyNames: [Int32: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X",
        8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
        16: "Y", 17: "T",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5",
        24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
        30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
        36: "Return", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";",
        42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".",
        48: "Tab", 49: "Space", 50: "`",
        51: "Delete", 53: "Esc",
        96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9",
        103: "F11", 105: "F13", 107: "F14", 109: "F10", 111: "F12",
        113: "F15", 114: "Help", 115: "Home", 116: "Page Up",
        117: "Forward Delete", 118: "F4", 119: "End", 120: "F2",
        121: "Page Down", 122: "F1", 123: "←", 124: "→",
        125: "↓", 126: "↑",
    ]

    static func keyName(for code: Int32) -> String {
        keyNames[code] ?? "Key \(code)"
    }
}

/// 全局热键管理器：注册 / 注销 / 持久化。
@MainActor
final class GlobalHotKeyManager {
    /// 每个热键一个 id（EventHotKeyID.id），注销时按 id 找
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private static var sharedHandler: EventHandlerRef?

    /// 打开小组件：默认 ⌥⌘A
    static let openWidgetID: UInt32 = 1
    /// 取消最近一条提醒
    static let cancelLastReminderID: UInt32 = 2
    /// 4 条快速计时的热键 id 从 3 开始连续分配
    static func fastID(_ index: Int) -> UInt32 { UInt32(3 + index) }

    static let defaultOpenWidget = HotKeyBinding(keyCode: 0, modifiers: Int(optionKey) | Int(cmdKey))

    init() {
        Self.installEventHandler()
    }

    /// 注册（重复注册同一 id 会先注销旧的）
    ///
    /// 回调必须同时写进 `sharedActions`：Carbon 的事件回调是 C 函数指针，
    /// 只能查静态表。之前只写了实例字典 `actions`，而回调读的是 `sharedActions`，
    /// 结果所有热键按下都静默无反应。
    func register(id: UInt32, binding: HotKeyBinding, action: @escaping () -> Void) {
        unregister(id: id)
        Self.sharedActions[id] = action
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        let status = RegisterEventHotKey(UInt32(binding.keyCode),
                                         UInt32(binding.modifiers),
                                         hotKeyID,
                                         GetApplicationEventTarget(),
                                         0,
                                         &ref)
        if status == noErr, let ref {
            refs[id] = ref
        } else {
            Self.sharedActions[id] = nil
            NSLog("GlobalHotKey: 注册失败 id=\(id) status=\(status)")
        }
    }

    func unregister(id: UInt32) {
        if let ref = refs[id] { UnregisterEventHotKey(ref) }
        refs.removeValue(forKey: id)
        Self.sharedActions[id] = nil
    }

    private static let signature: OSType = 0x414E4348   // 'ANCH'

    /// Carbon 事件回调必须是 C 函数指针，所以走一个静态表查回 Swift 闭包
    private static let eventHandler: EventHandlerUPP = { _, event, _ in
        guard let event else { return noErr }
        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(event,
                                       EventParamName(kEventParamDirectObject),
                                       EventParamType(typeEventHotKeyID),
                                       nil,
                                       MemoryLayout<EventHotKeyID>.size,
                                       nil,
                                       &hotKeyID)
        guard status == noErr, hotKeyID.signature == GlobalHotKeyManager.signature else {
            return OSStatus(eventNotHandledErr)
        }
        let id = hotKeyID.id
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                GlobalHotKeyManager.sharedActions[id]?()
            }
        }
        return noErr
    }

    /// 供 C 回调查表的静态动作表
    nonisolated(unsafe) static var sharedActions: [UInt32: () -> Void] = [:]

    private static func installEventHandler() {
        guard sharedHandler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                  eventKind: UInt32(kEventHotKeyPressed))
        var handler: EventHandlerRef?
        let status = InstallEventHandler(GetApplicationEventTarget(),
                                         eventHandler,
                                         1,
                                         &spec,
                                         nil,
                                         &handler)
        if status == noErr { sharedHandler = handler }
    }
}

/// 快捷键录制器：设置页点「录制快捷键」后捕获下一次组合键。
///
/// 用一个隐藏的 NSView 做 first responder 捕获 keyDown —— 这是 macOS 上
/// 录制快捷键的标准做法：设置窗口激活时，真实按键一定送到这个 view，
/// 不依赖辅助功能权限，也不依赖事件注入是否被本地 monitor 接受。
enum HotKeyTarget: String, Hashable, CaseIterable {
    case openWidget
    case cancelLastReminder
    case fast1
    case fast2
    case fast3
    case fast4

    /// fast1...fast4 → 0...3，用于读写 `AppSettings.fastShortcuts`
    var fastIndex: Int? {
        switch self {
        case .fast1: return 0
        case .fast2: return 1
        case .fast3: return 2
        case .fast4: return 3
        default: return nil
        }
    }

    static func fast(_ index: Int) -> HotKeyTarget {
        switch index {
        case 0: return .fast1
        case 1: return .fast2
        case 2: return .fast3
        default: return .fast4
        }
    }
}

/// 录制状态与结果。挂在设置页根视图上（@StateObject），
/// 捕获到组合键后写回 AppSettings 并重新注册热键。
@MainActor
final class ShortcutRecorder: NSObject, ObservableObject {
    @Published var isRecording = false
    /// 正在录制哪个目标
    @Published private(set) var target: HotKeyTarget?
    /// 录到的组合键（写回后清空）
    @Published var captured: HotKeyBinding?
    /// 绑定变化计数：写回 settings 后自增，用来驱动按钮文字刷新
    @Published private(set) var bindingRevision = 0

    /// 承接按键的 view：录制时成为 first responder
    let captureView = KeyCaptureView()

    override init() {
        super.init()
        captureView.onKey = { [weak self] binding in
            guard let self else { return }
            self.captured = binding
        }
    }

    func startRecording(for target: HotKeyTarget) {
        stop()
        self.target = target
        isRecording = true
        // 让 capture view 拿到 first responder（需窗口已 key）
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.captureView.becomeFirstResponder()
        }
    }

    /// 捕获到组合键后调用：写回设置
    func finishRecording(_ binding: HotKeyBinding, for target: HotKeyTarget) {
        switch target {
        case .openWidget:
            AppSettings.shared.openWidgetHotKey = binding
        case .cancelLastReminder:
            AppSettings.shared.cancelLastReminderHotKey = binding
        case .fast1, .fast2, .fast3, .fast4:
            guard let index = target.fastIndex else { break }
            var list = AppSettings.shared.fastShortcuts
            guard list.indices.contains(index) else { break }
            list[index].binding = binding
            AppSettings.shared.fastShortcuts = list
            // 改分钟数不会重注册热键，绑定变化要手动通知一次
            AppSettings.shared.onHotKeyChange?()
        }
        bindingRevision += 1
        captured = nil
        stop()
    }

    /// 按钮上显示的当前绑定
    func currentDisplay(_ target: HotKeyTarget) -> String {
        switch target {
        case .openWidget:
            return AppSettings.shared.openWidgetHotKey.displayText
        case .cancelLastReminder:
            return AppSettings.shared.cancelLastReminderHotKey?.displayText ?? L("Not set")
        case .fast1, .fast2, .fast3, .fast4:
            guard let index = target.fastIndex else { return L("Not set") }
            let list = AppSettings.shared.fastShortcuts
            guard list.indices.contains(index),
                  let binding = list[index].binding else { return L("Not set") }
            return binding.displayText
        }
    }

    func stop() {
        captureView.resignFirstResponder()
        isRecording = false
        self.target = nil
    }
}

/// 只负责接 keyDown 的 NSView
final class KeyCaptureView: NSView {
    /// 捕获到的组合键（只给有修饰键的组合 / 功能键）
    var onKey: ((HotKeyBinding) -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        var mods = HotKeyBinding.carbonModifiers(from: event.modifierFlags)
        if let flags = event.cgEvent?.flags {
            if flags.contains(.maskCommand) { mods |= Int(cmdKey) }
            if flags.contains(.maskAlternate) { mods |= Int(optionKey) }
            if flags.contains(.maskShift) { mods |= Int(shiftKey) }
            if flags.contains(.maskControl) { mods |= Int(controlKey) }
        }
        let isFunctionKey = event.keyCode >= 122 || event.keyCode == 36 || event.keyCode == 37
        guard mods != 0 || isFunctionKey else { return }
        onKey?(HotKeyBinding(keyCode: Int32(event.keyCode), modifiers: mods))
    }
}
