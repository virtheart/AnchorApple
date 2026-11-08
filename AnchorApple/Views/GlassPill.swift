import SwiftUI
import AppKit

/// 真实对标：36pt 高的近黑玻璃胶囊 + 细白描边 + 柔和投影。
/// 组成：内嵌「时间块」(模式图标 + N min) -> 标题输入 / 到期时刻 -> 提交箭头 / 拉伸手柄。
/// 拉伸时由外层传入 width / pinch，形状切成两端鼓、中间收窄的 RubberShape。
struct GlassPill: View {
    @EnvironmentObject var timers: TimerManager
    @EnvironmentObject var settings: AppSettings
    @ObservedObject var bridge: WidgetBridge
    let timer: TimerReminder
    let width: CGFloat
    let pinch: CGFloat
    /// 胶囊出现进度 0~1：玻璃先出现，内部内容稍后才淡入并轻微放大到位
    let appearProgress: CGFloat
    /// 「在小组件中显示完整文本」开启、且有已提交计时时，右侧胶囊是常驻的：
    /// 取消草稿不该是「关掉再插入」，而是同一层玻璃里做内容变形。
    /// nil = 没有常驻胶囊，仍走原来的从 0 展开 / 收起到 0。
    var readonlyTimer: TimerReminder? = nil
    /// 1 = 草稿内容，0 = 只读内容，中间值做交叉淡化
    var draftProgress: CGFloat = 1
    @Binding var stretchMinutes: Int?
    @Binding var stretchDx: CGFloat?
    var onEdit: () -> Void

    @State private var title: String = ""
    @State private var dragBase: Int = 1
    @State private var lastHapticMinute: Int = 0
    @State private var dragStartGlobalX: CGFloat = 0
    /// 对标 `_isEditingTime` / `_timeInputText` / `_timeFieldFocused`
    @State private var isEditingTime = false
    @State private var timeInput: String = ""
    /// 光扫进度 u：0 = 光带完全在时间块左外侧，1 = 右外侧（两端都被裁掉）
    @State private var sweep: CGFloat = 2
    @FocusState private var focused: Bool
    @FocusState private var timeFocused: Bool
    /// 胶囊刚出现的瞬间，点「+」的那次 mouseUp 会被 SwiftUI 重新命中到新出现的胶囊上，
    /// 导致「刚建好就直接进了编辑态」。用出现时间挡掉前 0.25s 的点击。
    @State private var appearedAt = Date()

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private var displayMinutes: Int { stretchMinutes ?? Int(timer.duration / 60) }
    /// 手动输入中的分钟数（用于上方到期时刻预览）
    private var typedMinutes: Int {
        let value = Int(timeInput.trimmingCharacters(in: .whitespaces)) ?? displayMinutes
        return min(DMDesign.maxManualMinutes, max(1, value))
    }
    /// 逐帧 OCR 确认：胶囊里的「· 23:57」「· 00:03」是到期时刻
    private var fireTime: Date {
        stretchMinutes != nil
            ? Date().addingTimeInterval(Double(displayMinutes) * 60)
            : timer.fireDate
    }
    private var placeholder: String { timer.mode == .task ? "Task..." : "Reminder..." }

    /// 对标视频 f26 是空的深色玻璃条、f28 才看清「1 min / |||」：
    /// 内容比玻璃晚一拍出现，并跟着整体缩放一起长到原尺寸。
    private var contentOpacity: CGFloat {
        min(1, max(0, (appearProgress - 0.30) / 0.70))
    }
    private var contentScale: CGFloat { 0.90 + 0.10 * contentOpacity }

    var body: some View {
        ZStack(alignment: .leading) {
            // 只读层：完整文本胶囊的「标题 + N min 块」。与草稿层共用同一层玻璃，
            // 两层只做 alpha 交叉 —— 玻璃底全程可见、也不会出现两层材质叠加变浓。
            if let ro = readonlyTimer {
                FullTextPillContent(timer: ro)
                    .padding(.horizontal, 13)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .opacity(Double(1 - draftProgress))
                    .allowsHitTesting(false)
            }

            draftLayer
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .opacity(readonlyTimer == nil ? 1 : Double(draftProgress))
                .allowsHitTesting(readonlyTimer == nil || draftProgress > 0.6)
        }
        // 只作用于胶囊内容；.background(glass) 在后面附加，玻璃本身始终可见
        .opacity(contentOpacity)
        .scaleEffect(contentScale)
        .frame(width: max(0, width), height: DMDesign.pillHeight)
        // 非编辑态点胶囊空白处（不是手柄）进入编辑：对标点一下胶囊即出现
        // "Reminder..." 输入框。图标/分钟数有自己的手势，优先消费。
        .contentShape(RoundedRectangle(cornerRadius: DMDesign.pillHeight / 2, style: .continuous))
        .onTapGesture {
            // 只读态胶囊不接受「点空白处进入编辑」，避免交叉淡化期间误触发
            guard readonlyTimer == nil || draftProgress > 0.6,
                  !bridge.isEditing,
                  Date().timeIntervalSince(appearedAt) > 0.25 else { return }
            bridge.isEditing = true
            onEdit()
        }
        .onAppear { appearedAt = Date() }
        .background(glass)
        .clipShape(RubberShape(pinch: pinch))
        .overlay(RubberShape(pinch: pinch).stroke(DMDesign.pillStroke, lineWidth: 1))
        // 手动输入分钟数时，胶囊上方浮出到期时刻预览（对标截图 "20:46" 气泡）。
        // 必须挂在 clipShape 之后，否则会被胶囊的圆角剪掉。
        .overlay(alignment: .topLeading) {
            if isEditingTime {
                TimePreviewBubble(date: Date().addingTimeInterval(Double(typedMinutes) * 60))
                    .offset(x: DMDesign.timePreviewOffsetX,
                            y: -(DMDesign.timePreviewSize.height + DMDesign.timePreviewGap))
                    .transition(.opacity)
            }
        }
        .shadow(color: DMDesign.glassShadow,
                radius: DMDesign.glassShadowRadius,
                y: DMDesign.glassShadowY)
        .onChange(of: bridge.isEditing) { _, editing in
            if editing {
                title = (timer.title == "New Reminder" || timer.title == "New Task") ? "" : timer.title
                focused = true
            } else {
                isEditingTime = false
            }
        }
        .animation(DMDesign.expandAnimation, value: bridge.isEditing)
    }

    /// 草稿态内容：内嵌时间块 + 输入框（或标题）+ 提交箭头 / 拉伸手柄。
    /// 常驻胶囊里它和只读层按 draftProgress 交叉淡化；玻璃外壳始终只有一份。
    @ViewBuilder
    private var draftLayer: some View {
        HStack(spacing: 0) {
            timeBlock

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
                if settings.displayFullText, !timer.title.isEmpty {
                    // 「在小组件中显示完整文本」：标题放进胶囊内部，
                    // 取代原来的「· HH:MM」到期时刻，不再挂到胶囊下方。
                    Text(timer.title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.leading, 9)
                } else if width >= DMDesign.stretchSubtitleMinWidth {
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
    }

    // MARK: 时间块 / 模式切换

    /// 对标编辑态：图标 + N min 被一个略亮的内嵌圆角块包住。
    /// 两个热区是分开的（用户实测纠错）：
    ///   点图标 → 只在 Reminder(时钟 / Reminder...) 与 Task(对勾 / Task...) 之间切换模式；
    ///   点数字 → 数字变成可输入的分钟数（`_isEditingTime`），上方浮出到期时刻预览。
    /// 非编辑态点它们只是进入编辑态，不会顺手把模式改成 Task。
    private var timeBlock: some View {
        HStack(spacing: 7) {
            modeBadge
                .contentShape(Circle())
                .onTapGesture { tapIcon() }
            minuteText
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color.white.opacity(bridge.isEditing ? 0.10 : 0.0))
        )
        // 对标 `gradientBorder`：切模式时的一道光。只在「图标 + N min」这一块里扫，
        // 不铺满整条胶囊 —— 整条扫会像玻璃反光，这块扫才像这块控件自己在响应。
        .overlay {
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let band = max(22, w * DMDesign.sweepBandRatio)
                LinearGradient(colors: [.clear,
                                        .white.opacity(0.13),
                                        .white.opacity(0.28),
                                        .white.opacity(0.13),
                                        .clear],
                               startPoint: .leading,
                               endPoint: .trailing)
                    .frame(width: band, height: h * 2.2)
                    .rotationEffect(.degrees(16))
                    // u=0 时整条光带在块左外侧，u=1 时在右外侧
                    .offset(x: sweep * (w + band) - band, y: -h * 0.6)
            }
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var minuteText: some View {
        if isEditingTime {
            TextField("", text: $timeInput)
                .textFieldStyle(.plain)
                .font(.system(size: DMDesign.minuteTextSize, weight: .regular))
                .foregroundStyle(.white)
                .monospacedDigit()
                .frame(width: DMDesign.timeFieldWidth)
                .focused($timeFocused)
                .onSubmit { commitTimeEdit() }
                .onChange(of: timeInput) { _, new in
                    let digits = String(new.filter(\.isNumber).prefix(3))
                    if digits != new { timeInput = digits }
                }
                .onChange(of: timeFocused) { _, isFocused in
                    if !isFocused { commitTimeEdit() }
                }
        } else {
            // 用 L() 取成品字符串：胶囊每秒都会重算 body，
            // 这里不会因为 SwiftUI 缓存文案而卡在旧语言上
            Text(L("%lld min", displayMinutes))
                .font(.system(size: DMDesign.minuteTextSize, weight: .regular))
                .foregroundStyle(.white)
                .fixedSize()
                .contentShape(Rectangle())
                .onTapGesture { tapMinute() }
        }
    }

    /// 点图标：编辑态才切换 Reminder/Task，非编辑态先把编辑态打开。
    /// 用户第五轮纠错：模式切换（以及非编辑态点图标进入编辑）都不播任何音效，
    /// 只保留切模式时的触觉反馈；声音只属于拉伸手势。
    private func tapIcon() {
        guard bridge.isEditing else {
            bridge.isEditing = true
            onEdit()
            return
        }
        toggleMode()
    }

    /// 点分钟数：进入手动输入（`_shouldFocusTimeField`），而非切换模式
    private func tapMinute() {
        guard bridge.isEditing else {
            bridge.isEditing = true
            onEdit()
            return
        }
        timeInput = "\(displayMinutes)"
        isEditingTime = true
        // 同一个 runloop 里 TextField 还没出现，异步再抢焦点
        DispatchQueue.main.async { timeFocused = true }
    }

    private func commitTimeEdit() {
        guard isEditingTime else { return }
        let minutes = typedMinutes
        isEditingTime = false
        timeFocused = false
        if minutes != Int(timer.duration / 60) {
            timers.updateDuration(id: timer.id, minutes: minutes)
        }
        focused = true
    }

    /// 模式图标：对标二进制里的 `_iconScale` + `iconRotationAngle` ——
    /// 时钟 ↔ 对勾不是硬切，而是「旧图标缩小+反向旋转淡出、新图标放大+正向旋转淡入」。
    @ViewBuilder
    private var modeBadge: some View {
        let isTask = timer.mode == .task
        ZStack {
            ZStack {
                Circle().stroke(Color.white.opacity(0.45), lineWidth: DMDesign.clockLineWidth)
                Path { p in
                    p.move(to: CGPoint(x: 8.5, y: 8.5))
                    p.addLine(to: CGPoint(x: 5.2, y: 5.2))
                }
                .stroke(Color.white.opacity(0.55),
                        style: StrokeStyle(lineWidth: DMDesign.clockHandWidth, lineCap: .round))
                Circle().fill(Color.white.opacity(0.55)).frame(width: 2.5, height: 2.5)
            }
            .opacity(isTask ? 0 : 1)
            .scaleEffect(isTask ? 0.45 : 1)
            .rotationEffect(.degrees(isTask ? -75 : 0))

            ZStack {
                Circle().stroke(Color.white.opacity(0.45), lineWidth: DMDesign.clockLineWidth)
                Path { p in
                    p.move(to: CGPoint(x: 5.0, y: 8.6))
                    p.addLine(to: CGPoint(x: 7.5, y: 11.1))
                    p.addLine(to: CGPoint(x: 12.0, y: 5.7))
                }
                .stroke(Color.white.opacity(0.72),
                        style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
            }
            .opacity(isTask ? 1 : 0)
            .scaleEffect(isTask ? 1 : 0.45)
            .rotationEffect(.degrees(isTask ? 0 : 75))
        }
        .frame(width: DMDesign.clockSize, height: DMDesign.clockSize)
        .animation(.spring(response: 0.34, dampingFraction: 0.66), value: isTask)
    }

    /// 模式切换全程静音：声音只属于 ||| 拉伸手势，这里只保留触觉反馈和光扫。
    private func toggleMode() {
        let next: TimerMode = timer.mode == .task ? .reminder : .task
        timers.setMode(id: timer.id, mode: next)
        if AppSettings.shared.hapticFeedback { HapticsService.tick() }
        runSweep(forward: next == .task)
    }

    /// 对标 `gradientBorder`：切模式时光带扫过「图标 + N min」这一块，
    /// **方向跟着切换方向走** —— 切到 Task 从左扫到右，切回 Reminder 从右扫到左。
    private func runSweep(forward: Bool) {
        sweep = forward ? 0 : 1
        withAnimation(.easeInOut(duration: DMDesign.sweepDuration)) {
            sweep = forward ? 1 : 0
        }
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
                    // 对标 onCollapseSound：拉伸过程中每跨 1 分钟是 66ms 的短滴声，
                    // 松手确认时换成 Pong.aiff（0.85s 的一声「确认音」），两者不混用。
                    if AppSettings.shared.playDragSound { SoundManager.shared.play(.pong) }
                }
        )
        // 只挪视觉位置：padding 加在手势之后，命中区仍是 18x24 的「|||」本身
        .padding(.trailing, DMDesign.handleTrailingInset)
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

/// 「在小组件中显示完整文本」的只读内容层（对标截图：完整标题 + 右侧「N min」块）。
/// 玻璃底、描边、阴影统一由外层 GlassPill 提供，这里只放内容 —— 这样草稿层
/// 与只读层可以共用同一层玻璃做交叉淡化，不会出现「两层材质叠加变浓」或空窗。
struct FullTextPillContent: View {
    let timer: TimerReminder

    private var minutes: Int { max(1, Int(timer.duration / 60)) }

    var body: some View {
        HStack(spacing: 10) {
            Text(timer.title.isEmpty ? L("New Reminder") : timer.title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
            Spacer(minLength: 8)
            Text(L("%lld min", minutes))
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(.white.opacity(0.68))
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(Capsule().fill(Color.white.opacity(0.10)))
        }
    }
}
