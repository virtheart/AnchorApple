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

    private let expandAnimation = Animation.timingCurve(0.34, 1.62, 0.64, 1, duration: 0.40)

    private var e: CGFloat { max(0, expansion) }
    private var rings: [TimerReminder] { timers.rings }
    /// 实时取最新 model（模式切换 / 改时长后图标与数字要跟着变）
    private var pillTimer: TimerReminder? {
        guard let id = displayedDraft?.id else { return nil }
        return timers.active.first { $0.id == id } ?? displayedDraft
    }
    /// 关闭时胶囊收缩比按钮移动快约 2.7 倍（实测 0~100ms 消失 vs 0~272ms 到位）
    private var pillFactor: CGFloat {
        isClosing ? pow(max(0, min(1, e)), 3) : e
    }
    private var pillWidth: CGFloat {
        guard let t = pillTimer else { return 0 }
        let minutes = Int(t.duration / 60)
        let base = bridge.isEditing
            ? DMDesign.pillWidthEditing + (minutes >= 10 ? 10 : 0)
            // 显示完整标题时胶囊要留出文字宽度，否则标题会被 ||| 挤没
            : (settings.displayFullText ? DMDesign.pillWidthEditing : DMDesign.pillWidthRunning)
        let extra = stretchDx.map { DMDesign.stretchWidthFactor * $0 } ?? 0
        return (base + extra) * pillFactor
    }
    private var pinch: CGFloat {
        guard let dx = stretchDx else { return 0 }
        return min(DMDesign.stretchMaxPinch, dx / DMDesign.stretchPinchDivisor)
    }
    /// 胶囊出现进度（过冲 >1 裁掉，免得宽度过冲和缩放过冲叠成 1.15 倍）。
    /// 收起时用 pillFactor 的三次衰减，让它跟胶囊收缩同步变回去。
    private var appearProgress: CGFloat { min(1, max(0, pillFactor)) }
    /// 对标 onboarding 视频 f26→f28：右侧胶囊刚出现时是「又矮又窄」的小玻璃条，
    /// 宽高一起长大，不是只把宽度从 0 横向拉开。叠加在原有宽度展开曲线上，
    /// 形成「横向展开 + 整体从小到大 + 内容淡入」的组合。
    private var pillScale: CGFloat { 0.62 + 0.38 * appearProgress }

    var body: some View {
        ZStack(alignment: .center) {
            // 圆环与按钮之间恒为 elementGap（对标提交态实测 ~11.5pt）。
            // 只有「胶囊前方」的间距随展开进度增长，否则无草稿时 spacing 会被
            // 乘成 0，导致「+」与已提交圆环贴死（用户反馈的 bug）。
            HStack(spacing: 0) {
                buttonSlot

                ForEach(rings) { item in
                    CountdownRing(timer: item, now: timers.now) {
                        timers.delete(id: item.id)
                    } onHoverChange: { inside in
                        withAnimation(.easeOut(duration: 0.12)) {
                            if inside { hoveredRingID = item.id }
                            else if hoveredRingID == item.id { hoveredRingID = nil }
                        }
                    }
                    .modifier(ArcLiftEffect(progress: arcProgress, amplitude: arcAmplitude))
                    .padding(.leading, DMDesign.elementGap)
                }

                if let t = pillTimer {
                    GlassPill(bridge: bridge,
                              timer: t,
                              width: pillWidth,
                              pinch: pinch,
                              appearProgress: appearProgress,
                              stretchMinutes: $stretchMinutes,
                              stretchDx: $stretchDx) {
                        bridge.controller?.focus()
                    }
                    // 整体从小到大，与宽度展开 + 内容延迟淡入组成一套组合动画
                    .scaleEffect(pillScale, anchor: .center)
                    .opacity(Double(min(1, pillFactor * 3)))
                    // 胶囊前方的间距才随展开进度增长（展开动画需要它从 0 长出来）
                    .padding(.leading, DMDesign.elementGap * pillFactor)
                }

                // 「显示完整文本」：没有草稿胶囊时，右侧直接是一条只读信息胶囊
                // （标题 + N min 块），对标截图；不再是挂在胶囊下方的一行小字。
                // timers.nextTimer 取 fireDate 最小的那条 —— 多个任务/提醒时
                // 永远展示「马上就到」的那一个。
                if pillTimer == nil, settings.displayFullText, let t = timers.nextTimer {
                    FullTextPill(timer: t)
                        .padding(.leading, DMDesign.elementGap)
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
                withAnimation(expandAnimation) { expansion = 1 }
                withAnimation(DMDesign.ringArcAnimation) {
                    arcProgress = 1
                }
            } else {
                // 点 × 删除草稿、或回车/↑ 提交 -> 同一套收起动画
                isClosing = true
                bridge.isEditing = false
                stretchDx = nil
                stretchMinutes = nil
                StretchCursor.reset()
                withAnimation(DMDesign.closeAnimation) { expansion = 0 }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.52) {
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
            let tip = RingTooltip(title: timer.title,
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
            PlusButton { timers.createDefault() }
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
