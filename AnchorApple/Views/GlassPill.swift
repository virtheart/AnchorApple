import SwiftUI
import AppKit

/// 真实对标：36pt 高的近黑玻璃胶囊 + 细白描边 + 柔和投影。
/// 组成：内嵌「时间块」(模式图标 + N min) -> 标题输入 / 到期时刻 -> 提交箭头 / 拉伸手柄。
/// 拉伸时由外层传入 width / pinch，形状切成两端鼓、中间收窄的 RubberShape。
struct GlassPill: View {
    @EnvironmentObject var timers: TimerManager
    @ObservedObject var bridge: WidgetBridge
    let timer: TimerReminder
    let width: CGFloat
    let pinch: CGFloat
    @Binding var stretchMinutes: Int?
    @Binding var stretchDx: CGFloat?
    var onEdit: () -> Void

    @State private var title: String = ""
    @State private var dragBase: Int = 1
    @State private var lastHapticMinute: Int = 0
    @State private var dragStartGlobalX: CGFloat = 0
    @FocusState private var focused: Bool

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private var displayMinutes: Int { stretchMinutes ?? Int(timer.duration / 60) }
    /// 逐帧 OCR 确认：胶囊里的「· 23:57」「· 00:03」是到期时刻
    private var fireTime: Date {
        stretchMinutes != nil
            ? Date().addingTimeInterval(Double(displayMinutes) * 60)
            : timer.fireDate
    }
    private var placeholder: String { timer.mode == .task ? "Task..." : "Reminder..." }

    var body: some View {
        HStack(spacing: 0) {
            timeBlock
                .contentShape(Rectangle())
                .onTapGesture { toggleMode() }

            if bridge.isEditing {
                TextField(placeholder, text: $title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                    .focused($focused)
                    .onSubmit { submit() }
                    .padding(.leading, 9)
                    .frame(minWidth: 48)
                Spacer(minLength: 0)
                submitButton
            } else {
                if width >= DMDesign.stretchSubtitleMinWidth {
                    Text("· \(Self.timeFormatter.string(from: fireTime))")
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(.white.opacity(0.42))
                        .fixedSize()
                        .padding(.leading, 9)
                }
                Spacer(minLength: 0)
                handle
            }
        }
        .padding(.horizontal, 6)
        .frame(width: max(0, width), height: DMDesign.pillHeight)
        .background(glass)
        .clipShape(RubberShape(pinch: pinch))
        .overlay(RubberShape(pinch: pinch).stroke(DMDesign.pillStroke, lineWidth: 1))
        .shadow(color: DMDesign.glassShadow,
                radius: DMDesign.glassShadowRadius,
                y: DMDesign.glassShadowY)
        .onChange(of: bridge.isEditing) { _, editing in
            if editing {
                title = (timer.title == "New Reminder" || timer.title == "New Task") ? "" : timer.title
                focused = true
            }
        }
        .animation(DMDesign.expandAnimation, value: bridge.isEditing)
    }

    // MARK: 时间块 / 模式切换

    /// 对标编辑态：图标 + N min 被一个略亮的内嵌圆角块包住，
    /// 点它在 Reminder(时钟 / Reminder...) 与 Task(对勾 / Task...) 之间切换。
    private var timeBlock: some View {
        HStack(spacing: 7) {
            modeBadge
            Text("\(displayMinutes) min")
                .font(.system(size: DMDesign.minuteTextSize, weight: .regular))
                .foregroundStyle(.white)
                .fixedSize()
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color.white.opacity(bridge.isEditing ? 0.10 : 0.0))
        )
    }

    @ViewBuilder
    private var modeBadge: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.45), lineWidth: DMDesign.clockLineWidth)
            if timer.mode == .task {
                Path { p in
                    p.move(to: CGPoint(x: 5.0, y: 8.6))
                    p.addLine(to: CGPoint(x: 7.5, y: 11.1))
                    p.addLine(to: CGPoint(x: 12.0, y: 5.7))
                }
                .stroke(Color.white.opacity(0.72),
                        style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
            } else {
                Path { p in
                    p.move(to: CGPoint(x: 8.5, y: 8.5))
                    p.addLine(to: CGPoint(x: 5.2, y: 5.2))
                }
                .stroke(Color.white.opacity(0.55),
                        style: StrokeStyle(lineWidth: DMDesign.clockHandWidth, lineCap: .round))
                Circle().fill(Color.white.opacity(0.55)).frame(width: 2.5, height: 2.5)
            }
        }
        .frame(width: DMDesign.clockSize, height: DMDesign.clockSize)
    }

    private func toggleMode() {
        let next: TimerMode = timer.mode == .task ? .reminder : .task
        timers.setMode(id: timer.id, mode: next)
        if !bridge.isEditing {
            bridge.isEditing = true
            onEdit()
        }
        if AppSettings.shared.hapticFeedback { HapticsService.tick() }
    }

    /// 右侧「↑」提交：回车或点它都进入倒计时圆环态
    private var submitButton: some View {
        Button(action: submit) {
            Image(systemName: "arrow.up")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.white.opacity(0.10)))
        }
        .buttonStyle(.plain)
        .padding(.trailing, 2)
    }

    private func submit() {
        timers.submit(id: timer.id, title: title, mode: timer.mode)
        bridge.isEditing = false
        focused = false
    }

    // MARK: 拉伸手柄

    private var handle: some View {
        HStack(spacing: DMDesign.handleBarSpacing) {
            ForEach(0..<3, id: \.self) { _ in
                Capsule()
                    .fill(Color.white.opacity(DMDesign.handleBarOpacity))
                    .frame(width: DMDesign.handleBarWidth, height: DMDesign.handleBarHeight)
            }
        }
        .frame(width: 18, height: 24)
        .contentShape(Rectangle())
        .onHover { inside in
            bridge.hoveringStretchHandle = inside
            if inside {
                if stretchDx == nil { StretchCursor.hover() } else { StretchCursor.grabbing() }
            } else if stretchDx == nil {
                StretchCursor.reset()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { value in
                    if stretchDx == nil {
                        dragBase = Int(timer.duration / 60)
                        lastHapticMinute = dragBase
                        dragStartGlobalX = NSEvent.mouseLocation.x - value.translation.width
                        StretchCursor.grabbing()
                    }
                    // 全局坐标：局部 translation 会被胶囊自身变宽抵消约 15%
                    let dx = NSEvent.mouseLocation.x - dragStartGlobalX
                    let minutes = min(DMDesign.stretchMaxMinutes,
                                      max(DMDesign.stretchMinMinutes,
                                          dragBase + Int((dx / DMDesign.stretchPointsPerMinute).rounded())))
                    stretchDx = max(0, dx)
                    stretchMinutes = minutes
                    bridge.isStretching = true
                    if minutes != lastHapticMinute {
                        lastHapticMinute = minutes
                        // 对标 "Audio-Haptic Experiences"：每跨 1 分钟同时给触觉 + 短滴声
                        if AppSettings.shared.hapticFeedback { HapticsService.tick() }
                        if AppSettings.shared.playDragSound { SoundManager.shared.playStretchTick() }
                    }
                }
                .onEnded { _ in
                    if let minutes = stretchMinutes {
                        timers.updateDuration(id: timer.id, minutes: minutes)
                    }
                    withAnimation(DMDesign.stretchReleaseAnimation) {
                        stretchDx = nil
                        stretchMinutes = nil
                    }
                    bridge.isStretching = false
                    bridge.hoveringStretchHandle = false
                    StretchCursor.reset()
                    bridge.isEditing = true
                    onEdit()
                    if AppSettings.shared.playDragSound { SoundManager.shared.play(.drag) }
                }
        )
    }

    private var glass: some View {
        VisualEffectBlur(material: .hudWindow,
                         blendingMode: .behindWindow,
                         tintAlpha: DMDesign.glassTintAlpha,
                         overlayAlpha: DMDesign.glassOverlayAlpha,
                         cornerRadius: DMDesign.pillHeight / 2)
    }
}

/// 真实对标：40x34pt 近黑圆角方形「×」，细图标 + 柔和投影
struct CloseButton: View {
    let width: CGFloat
    let action: () -> Void

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: DMDesign.closeCornerRadius, style: .continuous)
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(.white)
                .frame(width: max(0, width), height: DMDesign.closeSize.height)
                .background(
                    VisualEffectBlur(material: .hudWindow,
                                     blendingMode: .behindWindow,
                                     tintAlpha: DMDesign.glassTintAlpha,
                                     overlayAlpha: DMDesign.glassOverlayAlpha,
                                     cornerRadius: DMDesign.closeCornerRadius)
                )
                .clipShape(shape)
                .overlay(shape.stroke(DMDesign.pillStroke, lineWidth: 1))
                .shadow(color: DMDesign.glassShadow,
                        radius: DMDesign.glassShadowRadius,
                        y: DMDesign.glassShadowY)
        }
        .buttonStyle(.plain)
    }
}

/// 拉伸时胶囊上方的圆形分钟数指示器
struct StretchRing: View {
    let minutes: Int

    var body: some View {
        ZStack {
            Circle().fill(Color.black.opacity(0.35))
            Circle().stroke(Color.white.opacity(0.90), lineWidth: 2)
            Text("\(minutes)")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: DMDesign.ringDiameter, height: DMDesign.ringDiameter)
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
    }
}
