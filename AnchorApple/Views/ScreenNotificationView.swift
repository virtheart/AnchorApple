import SwiftUI
import AppKit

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
    var onClose: () -> Void
    var onSnooze: (Int) -> Void

    @State private var contentIn = false

    private var isTask: Bool { timer.mode == .task }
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
                .init(color: .black.opacity(DMDesign.reminderDimBottom * 0.18), location: 0.40),
                .init(color: .black.opacity(DMDesign.reminderDimBottom * 0.44), location: 0.50),
                .init(color: .black.opacity(DMDesign.reminderDimBottom * 0.70), location: 0.60),
                .init(color: .black.opacity(DMDesign.reminderDimBottom * 0.92), location: 0.72),
                .init(color: .black.opacity(DMDesign.reminderDimBottom), location: 1.0),
            ], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                Text(badge)
                    .font(.system(size: 12.5, weight: .semibold))
                    .tracking(2.6)
                    .foregroundStyle(.white.opacity(0.55))

                Text(timer.title)
                    .font(.system(size: 46, weight: .bold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .padding(.top, 12)
                    .padding(.horizontal, 60)

                HStack(spacing: 10) {
                    NotificationButton(title: "Close",
                                       symbol: "arrow.counterclockwise",
                                       style: .filled,
                                       action: onClose)
                    NotificationButton(title: "Snooze for 5 minutes",
                                       symbol: "clock",
                                       style: .outlined) {
                        onSnooze(5)
                    }
                }
                .padding(.top, 28)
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

/// 通知里的按钮：Close 是半透明白底胶囊，Snooze 是描边胶囊（对标宣传图实测）
struct NotificationButton: View {
    enum Style { case filled, outlined }

    let title: LocalizedStringKey
    let symbol: String
    var style: Style = .outlined
    var action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .regular))
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .frame(height: 38)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(style == .filled ? (hovering ? 0.24 : 0.17) : (hovering ? 0.10 : 0.0)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.white.opacity(style == .outlined ? 0.38 : 0.0), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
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

/// 负责把提醒铺到屏幕上并回收
@MainActor
final class ScreenNotificationPresenter {
    static let shared = ScreenNotificationPresenter()
    private var windows: [ScreenNotificationWindow] = []
    /// 对标 "Auto-close after 10 sec"：到点自动收掉，手动 Close / Esc 会取消
    private var autoCloseTask: Task<Void, Never>?
    private let autoCloseDelay: Duration = .seconds(10)

    var isPresenting: Bool { !windows.isEmpty }

    func present(timer: TimerReminder,
                 onSnooze: @escaping (Int) -> Void) {
        dismiss()

        let screens = NSScreen.screens
        let primary = NSScreen.main ?? screens.first

        for screen in screens {
            let window = ScreenNotificationWindow(screen: screen)
            window.onEscape = { [weak self] in self?.dismiss() }
            let showsContent = (screen === primary)
            let root = Group {
                if showsContent {
                    ScreenNotificationView(timer: timer,
                                           onClose: { [weak self] in self?.dismiss() },
                                           onSnooze: { minutes in
                                               self.dismiss()
                                               onSnooze(minutes)
                                           })
                } else {
                    // 副屏只铺同一层渐变虚化，不放内容
                    VisualEffectBlur(material: .underWindowBackground,
                                     blendingMode: .behindWindow,
                                     tintAlpha: 0.015,
                                     overlayAlpha: 0,
                                     cornerRadius: 0,
                                     verticalFade: DMDesign.reminderFadeStops)
                        .ignoresSafeArea()
                }
            }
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

    func dismiss() {
        autoCloseTask?.cancel()
        autoCloseTask = nil
        guard !windows.isEmpty else { return }
        let closing = windows
        windows.removeAll()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            for w in closing { w.animator().alphaValue = 0 }
        }, completionHandler: {
            Task { @MainActor in
                for w in closing { w.orderOut(nil) }
            }
        })
    }
}
