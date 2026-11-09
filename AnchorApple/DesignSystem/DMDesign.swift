import SwiftUI
import AppKit

/// DeskMinder 2.1.1 (build 65) 实测设计规格
///
/// 取证：CGWindowListCopyWindowInfo 窗口几何 / screencapture -l 逐点像素 /
/// 从 Assets.car 抠出 onboarding 视频抽帧 / CGEvent 触发真实交互 /
/// 逐帧录制展开动画 / 真实设置窗口截图 / otool + strings 解析实现。
enum DMDesign {

    // MARK: 悬浮按钮（收起态）

    static let widgetSize = CGSize(width: 42, height: 36)
    static let widgetCornerRadius: CGFloat = 16
    /// 实测主体色 deviceRGB 0.0516，alpha 1.0（完全不透明近纯黑）
    static let widgetFill = Color(red: 12.0 / 255, green: 12.0 / 255, blue: 12.0 / 255)
    /// 放大对比：对标「+」更细、略大
    static let plusSize: CGFloat = 15
    static let plusWeight: Font.Weight = .light

    static let shadowColor = Color.black.opacity(0.30)
    static let shadowRadius: CGFloat = 6
    static let shadowY: CGFloat = 2

    // MARK: 容器窗口

    static let containerSize = CGSize(width: 800, height: 106)
    static let windowLevel = NSWindow.Level(rawValue: 8)
    static let launchTopGap: CGFloat = 49
    static let dragTopGap: CGFloat = 34

    // MARK: 运行态 / 编辑态

    /// 6x 放大：对标「×」是四角圆弧明显的圆角方形，比收起态按钮更方
    static let closeSize = CGSize(width: 40, height: 34)
    static let closeCornerRadius: CGFloat = 13
    static let pillHeight: CGFloat = 36
    static let pillWidthRunning: CGFloat = 140
    static let pillWidthEditing: CGFloat = 198
    /// 「显示完整文本」只读胶囊的宽度。常驻胶囊在只读 / 草稿之间只在
    /// 190 ↔ 198pt 之间插值，不再收缩到 0 再重新撑开。
    static let pillWidthFullText: CGFloat = 190
    static let elementGap: CGFloat = 11.5
    /// 对标描边更细
    static let pillStroke = Color.white.opacity(0.16)
    static let ringDiameter: CGFloat = 24

    /// 关键：对标是 NSVisualEffectView(.behindWindow)，会混合窗口后方内容。
    /// 实测（真实桌面、白色窗口上方）胶囊呈 0.744 灰；而 screencapture -l 的
    /// 窗口自身渲染是 0.05 近黑（无后方内容时系统 fallback）。
    /// 因此不能叠不透明 tint 层去凑窗口图的 0.05，否则真实桌面上会变成死黑块。
    /// 沿胶囊中线逐点实测：白底上对标恒为 0.476（说明有一层半透明深色 tint
    /// 主导，不是纯材质混合）；去掉 tint 时我方为 0.69。
    /// 两点实测标定：tint 0 -> 0.696、tint 0.32 -> 0.515，
    /// 线性外推命中 0.476 需 a ≈ 0.39。对应二进制里的 baseGlassTintAlpha。
    static let glassTintAlpha: CGFloat = 0.39
    static let glassOverlayAlpha: CGFloat = 0.0
    /// Frozen Blur 相对 Liquid Glass 额外压暗的 tint：材质定格后不再透出动态高光，
    /// 靠这一点差值让两种「小组件效果」在视觉上真的分得开。
    static let frozenGlassTintBoost: CGFloat = 0.07
    /// 对标有明显、扩散更宽的柔和投影
    static let glassShadow: Color = .black.opacity(0.55)
    static let glassShadowRadius: CGFloat = 18
    static let glassShadowY: CGFloat = 6

    /// 6x 放大实测：细描边圆 + 一根指向左上(10:30)的粗短圆头指针，无第二根针
    static let clockSize: CGFloat = 17
    static let clockLineWidth: CGFloat = 1
    static let clockHandWidth: CGFloat = 2
    /// 对标「|||」更粗、更短、偏灰（约 0.65 白），不是纯白细线
    static let handleBarWidth: CGFloat = 2.5
    static let handleBarHeight: CGFloat = 11
    static let handleBarSpacing: CGFloat = 3
    static let handleBarOpacity: Double = 0.65
    /// 「|||」右侧留白要和左侧时钟图标对齐：
    /// 左侧 = 外层 6 + 时间块 8 = 14pt；`|||` 在 18pt 框里居中，两侧各余 2.25pt。
    /// 实测时钟描边外缘落在 13.5pt（抗锯齿比布局框早 0.5pt），所以补 5.25pt 后
    /// 两侧视觉外缘都是 13.5pt（用户实测纠错）。
    static let handleTrailingInset: CGFloat = 5.25
    /// 对标「1 min」是细字重小字，不是 medium 大字
    static let minuteTextSize: CGFloat = 11.5

    // MARK: 拉伸 / RubberShape（单次不松手手势逐帧实测）

    /// minutes = clamp(1, 99, base + dx / 6.8)。逐帧 OCR 验证：
    /// dx 95/140/195/260/340/430/520 -> 15/22/30/39/51/64/77 min，全中。
    static let stretchPointsPerMinute: CGFloat = 6.8
    static let stretchMinMinutes = 1
    static let stretchMaxMinutes = 99
    /// 胶囊宽度 = base + 0.48*dx（pt）。两端各外扩 0.24*dx，HStack 居中。
    /// dx 350 -> 宽 308pt(616px)，实测 614px。
    static let stretchWidthFactor: CGFloat = 0.48
    /// 中间收窄比例 = dx / 1100，饱和在 0.31（中间高 25pt / 原 36pt）
    static let stretchPinchDivisor: CGFloat = 1100
    static let stretchMaxPinch: CGFloat = 0.31
    /// 空间足够时才显示「· HH:MM」到期时刻
    static let stretchSubtitleMinWidth: CGFloat = 190
    /// 松手回弹：形变瞬间归零，宽度 spring 到编辑态宽度
    static let stretchReleaseAnimation = Animation.spring(response: 0.32, dampingFraction: 0.78)

    // MARK: 关闭 / 提交 / 进度圆环（逐帧实测）

    /// 点「×」：胶囊 0~100ms 收缩消失，按钮同时从 -71pt 平滑移回中心，
    /// 272ms 到位、过冲 2px、~500ms 收敛。胶囊收缩比按钮快约 2.7 倍。
    static let closeAnimation = Animation.timingCurve(0.25, 1.15, 0.35, 1, duration: 0.52)
    static let closeTravel: CGFloat = 71
    /// 编辑态时间块（图标 + N min）的高度 / 圆角。取自视图里原来的硬编码
    /// 30 / 15，提取后与逐帧实测保持一致，不再出现「常量写 16、视图写 15」的冲突。
    static let timeBlockHeight: CGFloat = 30
    static let timeBlockCornerRadius: CGFloat = 15
    /// 切模式时的光扫（对标 `gradientBorder`）：高光**只在这块内扫**，
    /// 不是整条胶囊。band 相对块宽，0/1 两个进度值分别让光带完全停在块外。
    /// 方向随切换方向：切到 Task 左→右，切回 Reminder 右→左。
    static let sweepBandRatio: CGFloat = 0.62
    static let sweepDuration: Double = 0.40
    /// 提交后的白色进度圆环
    static let countdownRingSize: CGFloat = 34
    static let countdownRingLineWidth: CGFloat = 3
    /// 已有圆环时「再新建一个草稿」，圆环被挤到左边的过程中会先上凸再落回，
    /// 走一条抛物线而不是纯水平平移。引导视频 1/60s 逐帧实测：
    /// y 265 -> 257 -> 265（峰值 8px，圆环直径 84px 的 9.5%），
    /// 峰值出现在动画约 54% 处，与 4u(1-u) 吻合；x 同时左移 210px 并回弹 20px。
    /// 换算到 34pt 圆环：8/84 * 34 ≈ 3.2pt。
    /// 注意：提交（胶囊变圆环）那段 y 恒定，是纯水平，不要加弧线。
    static let ringArcLift: CGFloat = 3.2
    /// 30fps 引导视频逐帧重测（10.366s 起，相对时间）：
    ///   y 上凸 0.9→4.9→7.3→**7.7（134ms 峰值）**→6.5→5.3→4.1→2.5→1.8→1.3→0.7→0.3→0.15
    ///   x 左移 10→64→97→155→184→**-211（233ms 过冲峰）**→回弹至 -192（534ms 收敛）
    /// 即：弧线在 ~330ms 就归零，而水平回弹要到 ~530ms 才收敛 —— 弧线必须**早于整体回弹结束**。
    /// 曲线是「快速上凸 + 长尾回落」（非对称），不是对称缓动：
    /// 控制点 y 远大于 x → u 前期猛冲，峰值提前、尾段拖长。
    /// 配合 4u(1-u)：峰值 ~120ms（含点击激活 47ms 延迟 ≈ 167ms），~260ms 归零。
    /// 曲线要「峰值略早于中点、尾部收得住」——对称缓动会让峰值压到和
    /// 水平过冲同一时刻，看起来像「回弹完了才抖一下」。
    /// 控制点 (0.30,0.12,0.55,1) 配 0.28s：u=0.5 落在 41.6% 处 →
    /// 峰值 ~116ms、~280ms 归零，而水平过冲峰在 ~216ms、收敛要 ~415ms，
    /// 满足「弧线在整体回弹结束前就收完」。
    static let ringArcAnimation = Animation.timingCurve(0.30, 0.12, 0.55, 1, duration: 0.28)

    static let accent = Color(red: 0.30, green: 0.72, blue: 0.40)

    // MARK: 悬停提示 / 手动输入时间（二进制符号实证）

    /// 对标二进制里的类型与字段：`TooltipShape` + `ArrowDirection` + `_hoverTask`
    /// + `_hoveredTimerId` + `_isWindowInUpperHalf` —— 悬停圆环时自绘的气泡提示
    /// （圆角矩形 + 指向圆环的三角尾），不是系统 `.help()` 的 tooltip。
    /// 窗口在屏幕上半区 → 气泡在圆环下方（尾巴朝上）；下半区 → 气泡在上方（尾巴朝下）。
    static let tooltipHeight: CGFloat = 22
    static let tooltipRadius: CGFloat = 7
    static let tooltipTailWidth: CGFloat = 11
    static let tooltipTailHeight: CGFloat = 4
    /// 圆环底边到气泡的间距（气泡高度不计尾尖）
    static let tooltipGap: CGFloat = 4
    static let tooltipFontSize: CGFloat = 11
    static let tooltipMaxWidth: CGFloat = 190

    /// 手动输入时间：`_isEditingTime` / `_timeInputText` / `_timeFieldFocused`
    /// / `_shouldFocusTimeField` / `maxManualMinutes`
    static let maxManualMinutes = 999
    /// 输入时间时胶囊上方浮出的到期时刻气泡。
    /// 对标截图 2x 实测：气泡 91x45px = 45.5x22.5pt、圆角 ~10px = 5pt、**无尾巴**、
    /// 白字 cap 高 16px ≈ 8pt（≈12pt semibold）、距胶囊顶 ~3pt。
    static let timePreviewSize = CGSize(width: 46, height: 22)
    static let timePreviewRadius: CGFloat = 5
    static let timePreviewGap: CGFloat = 4
    static let timePreviewOffsetX: CGFloat = 24
    static let timeFieldWidth: CGFloat = 34

    // MARK: 设置窗口（macOS 27 系统设置风格）
    //
    // 取证：真实「系统设置」窗口 CGWindowList 几何 = 740x648pt，与用户参考图
    // 1480x1296px 正好 2x；侧栏宽度取自其 AX 分离器值 231.5。
    // 卡片底色 / 行高 / 分隔线缩进 / 分组间距全部由原生 Form(.grouped) 负责，
    // 不在这里落第二份，所以只留窗口尺寸、侧栏宽度和自绘缩略图的圆角。

    static let settingsSize = CGSize(width: 740, height: 648)
    static let settingsSidebarWidth: CGFloat = 231.5
    /// 仅用于 Focus 页四张音效卡片（自绘缩略图格）；分组卡片圆角由系统决定
    static let settingsCardRadius: CGFloat = 10

    // MARK: 全屏提醒（对标 MaskedVisualEffectBlur + maskImageName）

    /// 虚化层的纵向 alpha 蒙版：`(alpha, location)`，location 0 = 屏幕底部、1 = 顶部。
    /// 百分比**从屏幕底部往上**算：0~20% 保持浓雾、20~65% 一路变、65% 以上基本透明。
    ///
    /// 关键：不能按「alpha 线性递减」来排——**这个材质对 alpha 的视觉响应远非线性**。
    /// 用 10 段阶梯蒙版（alpha 1.0 → 0.1）实测「模糊后保留的清晰度」：
    ///   alpha 1.0 / 0.9 / 0.8 / 0.7 → 2.8% / 1.0% / 0.3% / 0.6%（全是糊，看不出差别）
    ///   alpha 0.6 / 0.5 / 0.4 / 0.3 → 16% / 22% / 11% / 18%（还是糊）
    ///   alpha 0.2 / 0.1            → 79% / 87%（突然就清楚了）
    /// 也就是说「糊→清」全挤在 alpha 0.25~0.12 这一窄段。所以曲线必须让 alpha 在这段里
    /// **缓慢**下降（20% 处 0.70 → 65% 处 0.05），而不是均匀地从 1.0 线性降到 0——
    /// 后者会让 20%~60% 整段都停在「糊」的平台上（用户实测：看着完全没变化）。
    static let reminderFadeStops: [(CGFloat, CGFloat)] = [
        (0.92, 0.00),
        (0.85, 0.12),
        (0.70, 0.20),
        (0.50, 0.25),
        (0.36, 0.30),
        (0.30, 0.35),
        (0.255, 0.40),
        (0.215, 0.45),
        (0.18, 0.50),
        (0.145, 0.55),
        (0.10, 0.60),
        (0.05, 0.65),
        (0.00, 0.70),
        (0.00, 1.00),
    ]
    /// 同一走向的轻微压暗，只压下半屏，保证白字可读又不至于整屏发黑。
    /// 本轮调色 0.16 → 0.22：配合高斯模糊后视觉浓度会被摊薄，略加深一档。
    static let reminderDimBottom: CGFloat = 0.22
    /// 渐变压暗层的高斯模糊半径：7 段 stop 的线性插值本身是分段直线，
    /// 模糊后过渡才像真正的高斯衰减，看不出折点。
    static let reminderDimBlur: CGFloat = 60

    // MARK: 动效（逐帧曲线：47ms 启动 / 279ms 峰值 / 453ms 收敛 / 过冲 10.8%）

    static let expandAnimation = Animation.timingCurve(0.34, 1.62, 0.64, 1, duration: 0.40)
    static let collapseAnimation = Animation.timingCurve(0.34, 1.56, 0.64, 1, duration: 0.34)
    /// 模式图标切换：旧图标缩小旋转淡出 / 新图标放大淡入
    static let modeSwitchAnimation = Animation.spring(response: 0.34, dampingFraction: 0.66)
    /// 时间块内的光扫；时长与 sweepDuration 共用一份
    static let sweepAnimation = Animation.easeInOut(duration: sweepDuration)
    static let pressScale: CGFloat = 0.93

    static let freeTimerLimit = 5
}

/// 对标 DeskMinder 内部的 baseGlassTintAlpha / baseGlassOverlayAlpha 分层模型。
enum DMGlass {
    static let baseGlassTintAlpha: CGFloat = DMDesign.glassTintAlpha
    static let baseGlassOverlayAlpha: CGFloat = 0.06
}
