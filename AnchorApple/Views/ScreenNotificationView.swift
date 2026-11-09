import SwiftUI
import AppKit
import Combine

/// 对标 DeskMinder 的「Blur screen notification」——时间到了不是只响一声系统通知，
/// 而是铺满整屏：桌面被大幅虚化 + 压暗，中间浮出 REMINDER / TASK COMPLETED 小字、
/// 任务标题、以及两个按钮（Close / Snooze for 5 minutes）。
///
/// 证据链：
/// - 二进制类型名 `NotificationPanel` / `NotificationWindowHolder` / `NotificationContentView`
///   / `MaskedVisualEffectBlur`
/// - 二进制字段 `displayDuration` / `hideAnimationDuration` / `textHideDuration` /
///   `maskImageName` / `buttonHeight` / `buttonCornerRadius` / `buttonBorderWidth` /
///   `buttonIconSize` / `buttonFontSize` / `okeyHorizontalPadding` / `snoozeHorizontalPadding`
///   / `_showSnoozeMenu`
/// - 文案字符串 `REMINDER` / `TASK COM…PLETED` / `Close` / `Snooze R…` / `Extend T…`
/// - 设置页文案 `Blur screen notification` / `Showing test blur screen notification`
struct ScreenNotificationView: View {
    let timer: TimerReminder
    /// 当前生效的外观，由 presenter 按「全屏外观」设置 + 系统外观解析后传入
    let isDark: Bool
    var onClose: () -> Void
    var onSnooze: (Int) -> Void

    @State private var contentIn = false
    /// 队列里还有多少条待处理；presenter 是单例 ObservableObject
    @ObservedObject private var presenter = ScreenNotificationPresenter.shared

    private var isTask: Bool { timer.mode == .task }
    /// 浅色外观下虚化材质是灰白的，白字会糊在背景里 —— 深色白字 / 浅色黑字。
    private var foreground: Color { isDark ? .white : .black }
    /// 深色在底部压暗、浅色在底部提亮，两者都保证文字与背景有对比。
    private var dim: Color { isDark ? .black : .white }
    /// 显式标类型，避免三元表达式被推断成 String 而绕过本地化
    private var badge: LocalizedStringKey {
        isTask ? "TASK COMPLETED" : "REMINDER"
    }

    var body: some View {
        ZStack {
            // 桌面虚化：对标 MaskedVisualEffectBlur —— 用系统材质直接混合窗口后方内容，
            // 但**不做整屏均匀一层**：模糊层挂纵向 alpha 蒙版，底部实、往上渐隐到透明，
            // 上半屏能看到清晰桌面（用户实测纠错：整体全灰是错的）。
            VisualEffectBlur(material: .underWindowBackground,
                             blendingMode: .behindWindow,
                             tintAlpha: 0.015,
                             overlayAlpha: 0,
                             cornerRadius: 0,
                             verticalFade: DMDesign.reminderFadeStops)
                .ignoresSafeArea()

            // 同走向的极轻压暗：只在底部叠一点，让白字压得住，
            // 顶部完全透明——这里不能用 RadialGradient，那会变成四角发黑的整屏灰。
            // 区间和虚化蒙版对齐：从底 65%（= 从顶 0.35）才开始压，底 0~65% 一路加到 0.16。
            LinearGradient(stops: [
                .init(color: .clear, location: 0.00),
                .init(color: .clear, location: 0.35),
                .init(color: dim.opacity(DMDesign.reminderDimBottom * 0.18), location: 0.40),
                .init(color: dim.opacity(DMDesign.reminderDimBottom * 0.44), location: 0.50),
                .init(color: dim.opacity(DMDesign.reminderDimBottom * 0.70), location: 0.60),
                .init(color: dim.opacity(DMDesign.reminderDimBottom * 0.92), location: 0.72),
                .init(color: dim.opacity(DMDesign.reminderDimBottom), location: 1.0),
            ], startPoint: .top, endPoint: .bottom)
                // 负 padding 先把图层外扩，高斯模糊后屏幕边缘才不会淡成透明。
                // 这层只负责文字对比度；桌面虚化仍由上面的 NSVisualEffectView 负责
                // （不能给 behindWindow 材质加 SwiftUI blur，会退化成死灰）。
                .padding(-DMDesign.reminderDimBlur * 2)
                .blur(radius: DMDesign.reminderDimBlur)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                Text(badge)
                    .font(.system(size: 12.5, weight: .semibold))
                    .tracking(2.6)
                    .foregroundStyle(foreground.opacity(0.55))

                // 空标题回退到模式名（任务 / 提醒），不再出现「新建提醒」
                Text(timer.displayTitle)
                    .font(.system(size: 46, weight: .bold))
                    .foregroundStyle(foreground)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .padding(.top, 12)
                    .padding(.horizontal, 60)

                HStack(spacing: 10) {
                    NotificationButton(title: "Close",
                                       symbol: "arrow.counterclockwise",
                                       style: .filled,
                                       isDark: isDark,
                                       action: onClose)
                    // 对标有 snooze menu：默认 5 分钟，点开可选 10 / 15
                    Menu {
                        Button("Snooze for 5 minutes") { onSnooze(5) }
                        Button("Snooze for 10 minutes") { onSnooze(10) }
                        Button("Snooze for 15 minutes") { onSnooze(15) }
                    } label: {
                        NotificationButtonLabel(title: "Snooze",
                                                symbol: "clock",
                                                style: .outlined,
                                                isDark: isDark)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
                .padding(.top, 28)

                if presenter.pendingCount > 0 {
                    HStack(spacing: 14) {
                        Text(L("%lld more waiting", presenter.pendingCount))
                            .font(.system(size: 12))
                            .foregroundStyle(foreground.opacity(0.55))
                        Button("Dismiss All") {
                            presenter.dismissAll()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(foreground.opacity(0.80))
                    }
                    .padding(.top, 16)
                }
            }
            .offset(y: -34 + (contentIn ? 0 : 10))
            .opacity(contentIn ? 1 : 0)
        }
        .background(Color.black.opacity(0.001))
        .ignoresSafeArea()
        .onAppear {
            withAnimation(.easeOut(duration: 0.32)) { contentIn = true }
        }
    }
}

enum NotificationButtonStyle { case filled, outlined }

/// 按钮视觉本体。抽出来是因为 Snooze 要用 `Menu`（5/10/15 分钟），
/// Menu 的 label 不能复用 `Button`，只能复用这套外观。
struct NotificationButtonLabel: View {
    let title: LocalizedStringKey
    let symbol: String
    var style: NotificationButtonStyle = .outlined
    /// 深色 = 白字白描边，浅色 = 黑字黑描边
    var isDark: Bool = true
    var hovering = false

    private var ink: Color { isDark ? .white : .black }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .regular))
            Text(title)
                .font(.system(size: 14, weight: .semibold))
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 18)
        .frame(height: 38)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(ink.opacity(style == .filled ? (hovering ? 0.24 : 0.17) : (hovering ? 0.10 : 0.0)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(ink.opacity(style == .outlined ? 0.38 : 0.0), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// 通知里的按钮：Close 是半透明白底胶囊，Snooze 是描边胶囊（对标宣传图实测）
struct NotificationButton: View {
    let title: LocalizedStringKey
    let symbol: String
    var style: NotificationButtonStyle = .outlined
    var isDark: Bool = true
    var action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            NotificationButtonLabel(title: title,
                                    symbol: symbol,
                                    style: style,
                                    isDark: isDark,
                                    hovering: hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - 窗口

/// 对标 DeskMinder.NotificationPanel：铺满一屏、可点、压在其它窗口之上。
@MainActor
final class ScreenNotificationWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame,
                   styleMask: [.borderless],
                   backing: .buffered,
                   defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isMovableByWindowBackground = false
        isRestorable = false
        hidesOnDeactivate = false
        animationBehavior = .none
        setFrame(screen.frame, display: false)
    }

    /// 让 Esc 能关掉（对标 onKeyDown / Dismiss）
    var onEscape: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onEscape?()
        } else {
            super.keyDown(with: event)
        }
    }
}

/// 负责把提醒铺到屏幕上并回收。
///
/// 多个计时同时到点时**排队**展示，而不是互相顶掉：以前 `present()` 一进来就
/// `dismiss()`，后一条会直接替换前一条，用户关掉最后一条时前面那些就彻底忘了。
/// 现在当前这条被关掉（Close / Esc / 自动关闭）后，队列里的下一条自动接上。
@MainActor
final class ScreenNotificationPresenter: ObservableObject {
    static let shared = ScreenNotificationPresenter()

    /// 队列里还有多少条待处理（全屏视图底部显示「还有 N 条」）
    @Published private(set) var pendingCount = 0

    /// 一条待展示的提醒。`onSnooze` 必须跟条目一起排队 ——
    /// 否则从队列里取出下一条时会用错 snooze 回调，把 A 延后成 B。
    private struct Entry {
        let timer: TimerReminder
        let onSnooze: (Int) -> Void
    }

    private var windows: [ScreenNotificationWindow] = []
    /// 同时到点但还没轮到的提醒，按到达顺序排队
    private var queue: [Entry] = []
    /// 对标 "Auto-close after 10 sec"：到点自动收掉，手动 Close / Esc 会取消
    private var autoCloseTask: Task<Void, Never>?
    private let autoCloseDelay: Duration = .seconds(10)
    /// 上一次关闭的时间戳：连点 Close / Esc 时做 0.25s 冷却
    private var lastDismissAt: TimeInterval = 0

    var isPresenting: Bool { !windows.isEmpty }

    func present(timer: TimerReminder,
                 onSnooze: @escaping (Int) -> Void) {
        let entry = Entry(timer: timer, onSnooze: onSnooze)

        // 已经有一条在展示：入队，等它被关掉再显示，绝不顶掉前面的提醒
        guard windows.isEmpty else {
            // 同一个计时重复入队（重复 tick / snooze 后再次到点）只留一条
            if !queue.contains(where: { $0.timer.id == timer.id }) {
                queue.append(entry)
                pendingCount = queue.count
            }
            return
        }
        show(entry)
    }

    private func show(_ entry: Entry) {
        let appearance = AppSettings.shared.fullScreenAppearance
        let isDark = Self.resolvedIsDark(for: appearance)
        let windowAppearance = appearance.windowAppearance

        let screens = Self.targetScreens(for: AppSettings.shared.screenTarget)

        for screen in screens {
            let window = ScreenNotificationWindow(screen: screen)
            // 材质按 window 的 effectiveAppearance 渲染：固定深色 / 浅色必须落在窗口上，
            // 只改 SwiftUI 的文字颜色不会影响 NSVisualEffectView 的明暗。
            window.appearance = windowAppearance
            window.onEscape = { [weak self] in self?.dismiss() }
            let timer = entry.timer
            let onSnooze = entry.onSnooze
            // 每块屏都放完整内容（以前副屏只有虚化层，用户在多屏上容易漏看）
            let root = ScreenNotificationView(timer: timer,
                                              isDark: isDark,
                                              onClose: { [weak self] in self?.dismiss() },
                                              onSnooze: { [weak self] minutes in
                                                  self?.dismiss()
                                                  onSnooze(minutes)
                                              })
            let hosting = NSHostingView(rootView: LocalizedRoot(rebuildOnChange: false) { root })
            hosting.frame = screen.frame
            window.contentView = hosting
            window.alphaValue = 0
            window.orderFrontRegardless()
            window.makeKey()
            windows.append(window)

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.26
                window.animator().alphaValue = 1
            }
        }
        NSApp.activate(ignoringOtherApps: true)

        // 对标设置页的 "Auto-close after 10 sec"
        if AppSettings.shared.autoCloseNotification {
            autoCloseTask?.cancel()
            autoCloseTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: self?.autoCloseDelay ?? .seconds(10))
                guard !Task.isCancelled else { return }
                self?.dismiss()
            }
        }
    }

    /// 关闭当前这条；队列里还有就接着显示下一条。
    func dismiss() {
        autoCloseTask?.cancel()
        autoCloseTask = nil
        // 连点 Close / Esc 会连续触发 dismiss；0.25s 内只认一次，
        // 否则第二次会在窗口已空时把队列里的下一条也一起跳过去。
        let stamp = Date().timeIntervalSince1970
        guard stamp - lastDismissAt > 0.25 else { return }
        lastDismissAt = stamp
        guard !windows.isEmpty else {
            showNextIfNeeded()
            return
        }
        let closing = windows
        windows.removeAll()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            for w in closing { w.animator().alphaValue = 0 }
        }, completionHandler: {
            Task { @MainActor in
                for w in closing { w.orderOut(nil) }
                // 用单例访问而不是捕获 self：completionHandler 是逃逸闭包，
                // 在 Swift 6 严格并发下捕获 @MainActor 的 self 会多出警告。
                ScreenNotificationPresenter.shared.showNextIfNeeded()
            }
        })
    }

    /// 一次关掉当前这条 + 队列里的全部提醒
    func dismissAll() {
        queue.removeAll()
        pendingCount = 0
        // 用户明确要全关，绕过连点冷却
        lastDismissAt = 0
        dismiss()
    }

    private func showNextIfNeeded() {
        guard windows.isEmpty, !queue.isEmpty else {
            pendingCount = queue.count
            return
        }
        let next = queue.removeFirst()
        pendingCount = queue.count
        show(next)
    }

    /// 按设置决定铺到哪些屏幕。默认所有屏；活动屏用 `NSScreen.main`
    /// （当前接收键盘事件的那块），鼠标屏用 `NSEvent.mouseLocation` 命中。
    private static func targetScreens(for target: ScreenTarget) -> [NSScreen] {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return [] }
        switch target {
        case .allScreens:
            return screens
        case .activeScreen:
            return [NSScreen.main ?? screens[0]]
        case .screenUnderMouse:
            let point = NSEvent.mouseLocation
            return [screens.first { $0.frame.contains(point) }
                    ?? NSScreen.main ?? screens[0]]
        }
    }

    /// Auto 才跟随系统；固定值直接返回。用 `NSApp.effectiveAppearance` 判断，
    /// 而不是 SwiftUI 的 `colorScheme` —— 窗口 appearance 可能是我们手动指定的。
    private static func resolvedIsDark(for mode: FullScreenAppearance) -> Bool {
        switch mode {
        case .dark: return true
        case .light: return false
        case .auto:
            return NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }
    }
}
