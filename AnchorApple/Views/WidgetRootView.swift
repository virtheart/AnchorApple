import SwiftUI

/// DeskMinder 真实状态机（onboarding 视频 60 帧 + 真机逐帧取证）：
///
///  idle            「+」居中
///  draft           「×」+ 已提交圆环们 + 胶囊（可拉伸 / 编辑 / 切模式）
///  submitted       胶囊消失、「×」变回「+」、只剩白色进度圆环并开始倒计时
///  multiple        点「+」再建：已有圆环保留，新草稿胶囊出现
///
/// 展开与关闭共用一套几何：HStack 居中，胶囊宽度与 spacing 随 progress 变化，
/// 按钮便自动在「中心」与「中心左侧 71pt」之间移动 —— 这正是实测到的
/// 「右边消失、圆按钮移回来」，不需要手写位移动画。
struct WidgetRootView: View {
    @EnvironmentObject var timers: TimerManager
    @EnvironmentObject var settings: AppSettings
    @ObservedObject var bridge: WidgetBridge

    /// 0 = 无草稿（+ 居中），1 = 有草稿（× 在左 + 胶囊在右）；过冲 >1 复现回弹
    @State private var expansion: CGFloat = 0
    @State private var isClosing = false
    /// 动画期间保留草稿，否则条件分支会直接把胶囊从视图树移除、没有收缩轨迹
    @State private var displayedDraft: TimerReminder?
    @State private var stretchDx: CGFloat?
    @State private var stretchMinutes: Int?
    /// 抛物线让位的动画进度：0 → 1，由 ArcLiftEffect 的 animatableData 逐帧插值。
    /// 只有「已有圆环 + 新建草稿」时才启动；提交/关闭是纯水平，不动它。
    @State private var arcProgress: CGFloat = 1
    @State private var arcAmplitude: CGFloat = 0
    /// 悬停中的已提交圆环（对标 `_hoveredTimerId`）与其在容器里的中心 x
    @State private var hoveredRingID: UUID?
    @State private var ringCenters: [UUID: CGFloat] = [:]

    private var e: CGFloat { max(0, expansion) }
    private var rings: [TimerReminder] { timers.rings }
    /// 实时取最新 model（模式切换 / 改时长后图标与数字要跟着变）。
    /// 草稿被 delete 后仍返回 displayedDraft 快照，供收起 / 变形动画淡出使用。
    private var pillTimer: TimerReminder? {
        guard let id = displayedDraft?.id else { return nil }
        return timers.active.first { $0.id == id } ?? displayedDraft
    }

    // MARK: 常驻胶囊（Display full text in the widget）
    //
    // 开关打开且有已提交计时时，右侧胶囊从头到尾都在：点「+」和点「×」只是
    // 「只读内容 ⇄ 草稿内容」的形态切换，不是「移除 A、空窗、再插入 B」。
    // 数据源刻意取 rings.first（已按 fireDate 升序、只含已提交项）——
    // nextTimer 虽然也已经排除草稿，但它按创建顺序的最小 fireDate 取，
    // 取消瞬间仍可能和排好序的圆环不一致，这里统一跟圆环对齐。
    private var readonlyTimer: TimerReminder? {
        settings.displayFullText ? rings.first : nil
    }
    private var hasPersistentCapsule: Bool { readonlyTimer != nil }
    /// 槽位要渲染的 timer：有草稿用草稿，否则用只读项。
    private var capsuleTimer: TimerReminder? { pillTimer ?? readonlyTimer }
    /// 1 = 草稿内容，0 = 只读内容。直接取 expansion 的同一条曲线，天然同步。
    private var draftProgress: CGFloat { min(1, max(0, e)) }

    /// 关闭时胶囊收缩比按钮移动快约 2.7 倍（实测 0~100ms 消失 vs 0~272ms 到位）
    private var pillFactor: CGFloat {
        isClosing ? pow(max(0, min(1, e)), 3) : e
    }
    /// 草稿胶囊的满宽（不含展开进度）
    private var draftWidth: CGFloat {
        guard let t = capsuleTimer else { return 0 }
        let minutes = Int(t.duration / 60)
        // 过渡期冻结编辑态宽度：取消瞬间 bridge.isEditing 会立刻变 false，
        // 若此时重算 base，两位数分钟会让胶囊先跳 10pt 再收，破坏连续性。
        let editing = bridge.isEditing || (isClosing && pillTimer != nil)
        let base = editing
            ? DMDesign.pillWidthEditing + (minutes >= 10 ? 10 : 0)
            // 显示完整标题时胶囊要留出文字宽度，否则标题会被 ||| 挤没
            : (settings.displayFullText ? DMDesign.pillWidthEditing : DMDesign.pillWidthRunning)
        let extra = stretchDx.map { DMDesign.stretchWidthFactor * $0 } ?? 0
        return base + extra
    }
    /// 槽位宽度：常驻时只在 190 ↔ 198pt 之间插值，绝不归零，整排不二次位移；
    /// 无常驻胶囊时保留原来的从 0 展开 / 收起到 0。
    private var capsuleWidth: CGFloat {
        guard capsuleTimer != nil else { return 0 }
        if hasPersistentCapsule {
            let p = draftProgress
            return DMDesign.pillWidthFullText + (draftWidth - DMDesign.pillWidthFullText) * p
        }
        return draftWidth * pillFactor
    }
    /// 常驻胶囊的间距恒定；无常驻胶囊时才随展开进度从 0 长出来。
    private var capsuleLeading: CGFloat {
        hasPersistentCapsule ? DMDesign.elementGap : DMDesign.elementGap * pillFactor
    }
    private var pinch: CGFloat {
        guard let dx = stretchDx else { return 0 }
        return min(DMDesign.stretchMaxPinch, dx / DMDesign.stretchPinchDivisor)
    }
    /// 胶囊出现进度（过冲 >1 裁掉，免得宽度过冲和缩放过冲叠成 1.15 倍）。
    /// 常驻胶囊的玻璃全程可见，不需要「从小到大」的出现动画。
    private var appearProgress: CGFloat {
        hasPersistentCapsule ? 1 : min(1, max(0, pillFactor))
    }
    /// 对标 onboarding 视频 f26→f28：无常驻胶囊时，右侧胶囊刚出现是「又矮又窄」
    /// 的小玻璃条，宽高一起长大。常驻胶囊保持原尺寸，只做内容交叉淡化。
    private var pillScale: CGFloat {
        hasPersistentCapsule ? 1 : 0.62 + 0.38 * appearProgress
    }

    var body: some View {
        ZStack(alignment: .center) {
            // 圆环与按钮之间恒为 elementGap（对标提交态实测 ~11.5pt）。
            // 只有「胶囊前方」的间距随展开进度增长，否则无草稿时 spacing 会被
            // 乘成 0，导致「+」与已提交圆环贴死（用户反馈的 bug）。
            HStack(spacing: 0) {
                buttonSlot

                ForEach(rings) { item in
                    CountdownRing(timer: item,
                                  now: timers.now,
                                  onDelete: { timers.delete(id: item.id) },
                                  onTogglePause: { timers.togglePause(id: item.id) },
                                  onHoverChange: { inside in
                        withAnimation(.easeOut(duration: 0.12)) {
                            if inside { hoveredRingID = item.id }
                            else if hoveredRingID == item.id { hoveredRingID = nil }
                        }
                    })
                    .modifier(ArcLiftEffect(progress: arcProgress, amplitude: arcAmplitude))
                    .padding(.leading, DMDesign.elementGap)
                }

                // 单一常驻槽位：只有一份玻璃，内部两层内容按 draftProgress 交叉淡化。
                // 取消草稿时不再「先收缩到 0、空窗、再插入信息胶囊」。
                if let t = capsuleTimer {
                    GlassPill(bridge: bridge,
                              timer: t,
                              width: capsuleWidth,
                              pinch: pinch,
                              appearProgress: appearProgress,
                              readonlyTimer: readonlyTimer,
                              draftProgress: draftProgress,
                              stretchMinutes: $stretchMinutes,
                              stretchDx: $stretchDx) {
                        bridge.controller?.focus()
                    }
                    // 无常驻胶囊时才做「整体从小到大 + 内容延迟淡入」的组合出现
                    .scaleEffect(pillScale, anchor: .center)
                    .opacity(hasPersistentCapsule ? 1 : Double(min(1, pillFactor * 3)))
                    // 常驻时间距恒定，按钮 / 圆环不会「回位一次、再被推回去一次」
                    .padding(.leading, capsuleLeading)
                    // 设置页现场开关时槽位从无到有也要有过渡，不要硬跳
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    .animation(DMDesign.expandAnimation, value: settings.displayFullText)
                }
            }
            .overlay(alignment: .top) {
                if let minutes = stretchMinutes {
                    StretchRing(minutes: minutes).offset(y: -30)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .coordinateSpace(name: "widgetSpace")
        .onPreferenceChange(RingCentersKey.self) { ringCenters = $0 }
        .background(Color.clear)
        .overlay(alignment: .topLeading) { ringTooltip }
        // lastMessage 以前只赋值没人显示：免费额度用尽、完成提示用户都看不到。
        // 挂在容器底部，2.6s 自动清掉，不占主交互区。
        .overlay(alignment: .bottom) {
            if let message = timers.lastMessage {
                Text(message)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.black.opacity(0.55)))
                    .padding(.bottom, 4)
                    .transition(.opacity)
                    .task(id: message) {
                        try? await Task.sleep(for: .seconds(2.6))
                        guard !Task.isCancelled else { return }
                        timers.clearMessage()
                    }
            }
        }
        .animation(.easeOut(duration: 0.2), value: timers.lastMessage)
        .onChange(of: rings.map(\.id)) { _, ids in
            if let hovered = hoveredRingID, !ids.contains(hovered) { hoveredRingID = nil }
        }
        .onAppear {
            displayedDraft = timers.draft
            expansion = timers.draft == nil ? 0 : 1
        }
        .onChange(of: timers.draft?.id) { _, newID in
            if let id = newID, let d = timers.active.first(where: { $0.id == id }) {
                displayedDraft = d
                isClosing = false
                // 已有圆环时新建草稿：圆环走抛物线上凸让位（视频逐帧实测）。
                // 先无动画归零，再和扩张用同一条曲线一起跑到 1，
                // ArcLiftEffect 会在每帧按 4u(1-u) 现算偏移。
                let hasRings = !rings.isEmpty
                arcProgress = 0
                arcAmplitude = hasRings ? DMDesign.ringArcLift : 0
                // 视频实测相对启动：上凸峰值 ~134ms、~330ms 归零，而水平回弹要
                // ~530ms 才收敛 —— 弧线必须在整体回弹结束前就收完，所以 y 用一条
                // 「前期猛冲 + 长尾回落」的非对称曲线（见 DMDesign.ringArcAnimation）。
                withAnimation(DMDesign.expandAnimation) { expansion = 1 }
                withAnimation(DMDesign.ringArcAnimation) {
                    arcProgress = 1
                }
            } else {
                // 点 × 删除草稿、或回车/↑ 提交 -> 同一条收起曲线。
                // 常驻胶囊下 expansion 只驱动「内容变形 + 按钮交叉淡化」，玻璃不消失；
                // 无常驻胶囊时它仍驱动宽度收起。两种情形共用这一条时间线。
                isClosing = true
                bridge.isEditing = false
                stretchDx = nil
                stretchMinutes = nil
                // 拉伸手势没松手就取消/提交时，handle.onEnded 不会执行。
                // 必须在这里复位，否则 WidgetWindowController.trackDrag 会一直
                // 认为「正在拉伸」，从此拒绝拖动整个 widget 窗口。
                bridge.isStretching = false
                bridge.hoveringStretchHandle = false
                StretchCursor.reset()
                withAnimation(DMDesign.closeAnimation) {
                    expansion = 0
                } completion: {
                    // 动画结束才丢掉草稿快照：过渡期草稿层还要用它渲染淡出内容。
                    // 守卫防止「动画没结束又点 + 新建」时把新草稿的快照误清掉。
                    guard timers.draft == nil else { return }
                    displayedDraft = nil
                    isClosing = false
                }
            }
        }
    }

    /// 悬停圆环时的「标题 · 剩余时间」气泡（对标 TooltipShape + _isWindowInUpperHalf）：
    /// 窗口在屏幕上半区 → 气泡落在圆环下方、尾巴朝上；下半区 → 翻到上方、尾巴朝下。
    /// 尾巴按圆环中心对位，气泡整体再夹在容器内不被裁掉。
    @ViewBuilder
    private var ringTooltip: some View {
        if let id = hoveredRingID,
           let centerX = ringCenters[id],
           let timer = rings.first(where: { $0.id == id }) {
            let below = bridge.isWindowInUpperHalf
            let tip = RingTooltip(title: timer.displayTitle,
                                  time: TimerReminder.mmss(timer.remaining(at: timers.now)),
                                  arrow: below ? .up : .down)
            let width = tip.width
            let x = min(max(centerX, width / 2 + 10),
                        DMDesign.containerSize.width - width / 2 - 10)
            let ringCenterY = DMDesign.containerSize.height / 2
            let tipHeight = DMDesign.tooltipHeight + DMDesign.tooltipTailHeight
            let y = below
                ? ringCenterY + DMDesign.countdownRingSize / 2 + DMDesign.tooltipGap + tipHeight / 2
                : ringCenterY - DMDesign.countdownRingSize / 2 - DMDesign.tooltipGap - tipHeight / 2
            tip.position(x: x, y: y)
        }
    }

    /// 「+」与「×」同一位置交叉淡入淡出；图标切换比位移动画快
    private var buttonSlot: some View {
        ZStack {
            PlusButton(accessibilityTitle: settings.defaultCreationType == 1
                       ? "New Task" : "New Reminder") {
                timers.createDefault()
            }
                .opacity(Double(max(0, 1 - e * 2.6)))
                .scaleEffect(1 - 0.10 * e)
                .allowsHitTesting(e < 0.05)

            if let t = pillTimer {
                CloseButton(width: DMDesign.closeSize.width) {
                    timers.delete(id: t.id)
                }
                .opacity(Double(min(1, e * 2.6)))
                .allowsHitTesting(e > 0.55)
            }
        }
        .frame(width: DMDesign.widgetSize.width, height: DMDesign.widgetSize.height)
    }
}
