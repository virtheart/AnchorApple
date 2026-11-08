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
            : DMDesign.pillWidthRunning
        let extra = stretchDx.map { DMDesign.stretchWidthFactor * $0 } ?? 0
        return (base + extra) * pillFactor
    }
    private var pinch: CGFloat {
        guard let dx = stretchDx else { return 0 }
        return min(DMDesign.stretchMaxPinch, dx / DMDesign.stretchPinchDivisor)
    }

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
                    }
                    .padding(.leading, DMDesign.elementGap)
                }

                if let t = pillTimer {
                    GlassPill(bridge: bridge,
                              timer: t,
                              width: pillWidth,
                              pinch: pinch,
                              stretchMinutes: $stretchMinutes,
                              stretchDx: $stretchDx) {
                        bridge.controller?.focus()
                    }
                    .opacity(Double(min(1, pillFactor * 3)))
                    // 胶囊前方的间距才随展开进度增长（展开动画需要它从 0 长出来）
                    .padding(.leading, DMDesign.elementGap * pillFactor)
                }
            }
            .overlay(alignment: .top) {
                if let minutes = stretchMinutes {
                    StretchRing(minutes: minutes).offset(y: -30)
                }
            }
            .overlay(alignment: .bottom) {
                if settings.displayFullText, let t = pillTimer, !t.title.isEmpty {
                    Text("\(t.title) · \(TimerReminder.mmss(t.remaining(at: timers.now)))")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .offset(y: 18)
                        .fixedSize()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.clear)
        .onAppear {
            displayedDraft = timers.draft
            expansion = timers.draft == nil ? 0 : 1
        }
        .onChange(of: timers.draft?.id) { _, newID in
            if let id = newID, let d = timers.active.first(where: { $0.id == id }) {
                displayedDraft = d
                isClosing = false
                withAnimation(expandAnimation) { expansion = 1 }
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
