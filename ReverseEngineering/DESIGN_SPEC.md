# DeskMinder 2.1.1 (build 65) 逆向设计规格 · 声明式参数表

> **技术事实**：DeskMinder 是原生 macOS 应用（AppKit + SwiftUI，`NSVisualEffectView` / `NSPanel`），
> 二进制里**没有 HTML/CSS**。本文档把逐帧实测出的 UI 参数用「CSS 风格声明」表达，
> 目的是让每个颜色、尺寸、材质、状态、动画都能被逐项核查和移植，等价于逆向一个前端页面的设计系统。
>
> 取证时间：2026-11-08。所有数值来自运行时窗口几何、窗口 backing store 像素、
> `Assets.car` 内 onboarding 视频抽帧、CGEvent 真实交互逐帧录制，而非视觉猜测。

---

## 0. 取证链路（可复现）

| 手段 | 命令 / API | 拿到什么 |
|---|---|---|
| 二进制类型与键 | `strings` + `swift-demangle` + `otool -o` | `VisualEffectBlur`、`RubberShape`、`baseGlassTintAlpha`、`hideAnimationDuration`、`NSAnimationContext` / `setDuration:` / `setTimingFunction:` |
| 窗口几何 | `CGWindowListCopyWindowInfo([.optionAll])` | 容器 800×106pt、`CGWindowLayer 8`、隐藏的设置页窗口 |
| 像素测量 | `NSBitmapImageRep.colorAt` 逐点扫描 | 颜色、包围盒、圆角曲线、阴影衰减、中间收窄量 |
| 真实界面 | 从 `Assets.car` 按 MP4 box 结构抠出 onboarding 视频并抽帧 | 拉伸态、多定时器、圆形分钟指示器 |
| 交互触发 | `CGEvent(mouseEventSource:...)` post down/dragged/up | 展开、编辑、拉伸全过程 |
| 逐帧录制 | `dlsym(dlopen(nil,...), "CGWindowListCreateImage")` 绕过 macOS 27 SDK 的编译期禁用 | 动画曲线、形变曲线、OCR 分钟数 |
| 文字读数 | Vision `VNRecognizeTextRequest` | `N min` / `· HH:MM` 随位移的变化 |

---

## 1. 设计 Token（等价 `:root`）

```css
:root {
  /* 容器 / 层级 */
  --widget-container-w: 800pt;
  --widget-container-h: 106pt;
  --window-level: 8;              /* CGWindowLayer, 浮于普通窗口之上 */
  --launch-top-gap: 49pt;
  --drag-top-gap: 34pt;

  /* 收起态「+」按钮 —— 纯色不透明 squircle */
  --idle-size: 42pt 36pt;
  --idle-radius: 16pt;
  --idle-fill: rgb(13, 13, 13);   /* deviceRGB 0.0516, alpha 1.0 */
  --idle-plus-size: 15pt;
  --idle-plus-weight: 300;        /* light */
  --idle-plus-color: #ffffff;
  --idle-shadow: 0 2pt 6pt rgba(0,0,0,.30);

  /* 玻璃 —— 真实桌面合成下测得 */
  --glass-material: hudWindow;    /* NSVisualEffectView.Material */
  --glass-blend: behindWindow;    /* 会混合窗口后方内容，不是纯色 */
  --glass-tint-alpha: 0.39;       /* baseGlassTintAlpha，逐点标定 */
  --glass-overlay-alpha: 0.0;
  --glass-on-white: 0.476;        /* 白底上的稳定灰度；我方 0.474 */
  --glass-fallback-no-backdrop: 0.05; /* screencapture -l 的孤立渲染，日常不可见 */
  --glass-stroke: rgba(255,255,255,.16);
  --glass-stroke-w: 1pt;
  --glass-shadow: 0 6pt 18pt rgba(0,0,0,.55);

  /* 运行态 */
  --close-size: 40pt 34pt;
  --close-radius: 13pt;
  --pill-h: 36pt;
  --pill-w-running: 140pt;
  --pill-w-editing: 198pt;        /* 两位数分钟数时 208pt */
  --pill-w-stretch: calc(var(--pill-w-running) + 0.48 * var(--drag-dx));
  --element-gap: 11.5pt;
  --pill-padding-x: 10pt;

  /* 图标（6× 放大实测） */
  --clock-size: 17pt;
  --clock-ring-w: 1pt;
  --clock-ring-color: rgba(255,255,255,.45);
  --clock-hand-w: 2pt;            /* 单根粗短圆头指针，指向左上 10:30 */
  --clock-hand-color: rgba(255,255,255,.55);
  --minute-font-size: 11.5pt;
  --minute-font-weight: 400;      /* regular，不是 medium/bold */
  --handle-bar-w: 2.5pt;
  --handle-bar-h: 11pt;
  --handle-bar-gap: 3pt;
  --handle-bar-color: rgba(255,255,255,.65);
  --stretch-ring-d: 24pt;         /* 拖拽时胶囊上方的圆形分钟指示器 */

  /* 设置窗口（真实 Shortcuts 页截图） */
  --settings-size: 550pt 532pt;
  --settings-bg: rgb(237, 237, 240);
  --settings-selection: accentColor / 14%;
}
```

---

## 2. 组件规格

### 悬浮容器
- `NSPanel`，borderless、透明背景、`isOpaque = false`、`canBecomeKey = true`、`canBecomeMain = false`。
- 恒为 **800×106pt，全程不 resize**；所有状态变化都是这个透明容器内部视图的几何变化。

### 收起态
- 42×36pt 近纯黑 squircle（r16），白色细线「+」，柔和外阴影。
- **不透明纯色**，不是玻璃：真实桌面与窗口图下都是 0.052。

### 运行态
- 水平排布：`× (40×34)` — `11.5pt` — `胶囊 (36 高)`，整体在容器中**居中**。
- 胶囊内容：细描边时钟圈 + `N min` + （空间够时）`· HH:MM` + `Spacer` + `|||`。
- **胶囊左右内边距必须相等**（用户截图纠错）：时钟圆外缘到左边缘 13.5pt、
  `|||` 最右一条到右边缘也 13.5pt。左侧 = 外层 6 + 时间块 8 = 14pt（描边抗锯齿让视觉外缘
  落在 13.5）；`|||` 在 18pt 框里居中两侧各余 2.25pt，因此右侧补
  `DMDesign.handleTrailingInset = 5.25pt` —— 补之前实测左 13.5 / 右 8.5，差 5pt，看着明显贴边。
- `· HH:MM` 是**到期时刻**，不是已过/剩余秒数。逐帧 OCR：`22min→18:50`、`77min→19:46`。
- 空间不够时省略副标题（12 min 不显示，25 min 显示，阈值约 190pt 宽）。

### 元素间距（用户截图纠错，真机像素复核）
- **所有相邻元素之间恒为 `11.5pt`**：`+ / × ↔ 圆环 ↔ 圆环 ↔ 胶囊`。
  对标提交态截图（用户贴的 `840fcad0`）与多任务截图（`70c31cf0`）中，
  按钮右缘到圆环左缘、圆环之间都有约 11pt 的间隙。
- 只有「**胶囊前方**」的间距随展开进度 `e` 从 0 长到 11.5pt（展开动画需要），
  其余间距是常量，不能乘 `pillFactor`。
- 曾经的 bug：`HStack(spacing: elementGap * pillFactor)` 在无草稿时 `e=0`，
  间距被乘成 0，`+` 与已提交圆环贴死（用户截图 `5fe1231c`）。
  修法：`HStack(spacing: 0)` + 圆环 `.padding(.leading, 11.5)` +
  胶囊 `.padding(.leading, 11.5 * pillFactor)`。
- 修复后窗口 2x 像素实测：`713-796`（+）→ `817-890`（圆环），空隙 21px ≈ 10.5pt。

### 编辑态
- 点时钟圈进入：胶囊变 198pt（两位数 208pt），显示 `1 min` + `Reminder...` 输入框 + 右侧灰色圆形「↑」提交钮。
- **编辑态没有 `|||`**，因此松手进编辑态后必须先退出才能再次拉伸。

### 设置窗口
- 550×532pt，6 个 Tab（General / Widget / Notifications / Focus / Shortcuts / About），
  图标在上文字在下、选中态浅蓝底；Shortcuts 页含 `Record Shortcut` 胶囊按钮与 5/10/15/25 min 快捷项。
- 仅 Shortcuts 页有真实截图证据，其余 5 页按功能名重建。

---

## 3. 状态机

```
        click「+」                      hover ||| → mouseDown → drag → mouseUp
 idle ───────────────► running ─────────────────────────────────────► editing
  ▲                       │  ▲                                            │
  │  click「×」/ 到期      │  │  退出编辑（点时钟圈 / 提交标题）             │
  └───────────────────────┘  └────────────────────────────────────────────┘
```

| 事件 | 行为 |
|---|---|
| 点「+」 | **直接创建 1 分钟定时器**（不是弹创建面板） |
| 展开动画 | `×` 从中心向左飞、胶囊从 0 展开并过冲回弹 |
| 点时钟圈 | 进入编辑态，胶囊宽度 140→198pt |
| hover `|||` | 光标 → 小手（openHand） |
| 按下 `|||` | 光标 → 捏住（closedHand），进入连续拉伸手势 |
| 松手 | 提交分钟数、形变瞬间归零、宽度 spring 回弹、**自动进入编辑态** |
| 点「×」 | 删除定时器，收起 |

---

## 3.5 完整状态机 / 模式切换 / 关闭动画（引导视频 60 帧 + 真机逐帧）

### 状态

| 状态 | 显示 | 证据 |
|---|---|---|
| idle | 「+」居中（42×36pt） | 视频 f000、真机 00_idle |
| draft | 「×」+ 胶囊（时间块 + `N min` + `\|\|\|`） | 视频 f003、真机 01_created |
| stretching | 骨头形胶囊 + 上方圆形分钟指示器 | 视频 f006、逐帧 OCR |
| editing | 「×」+ 胶囊（时间块 + 标题输入 + 灰色圆形「↑」） | 视频 f008、真机 02 |
| submitted | 胶囊消失、「×」变回「+」、白色进度圆环 | 视频 f017 / f047、用户图 4 |
| multiple | 「+」+ 多个圆环；点 + 再建则「×」+ 圆环们 + 新胶囊 | 视频 f024、用户图 5 |

### 模式切换（用户描述 + 真机逐帧确认）

- 点**时间块**（内嵌圆角块：图标 + `N min`）进入编辑态，右侧出现标题输入与「↑」。
- 编辑态里点**圆圈图标**在 **Reminder**（细线时钟 / `Reminder...`）与
  **Task**（圆圈内对勾 / `Task...`）之间切换；真机连点两次的截图逐项确认。
- 再点时间块文字会进入**时长数字编辑**，上方浮出到期时刻气泡（视频 f034~f038）。
- 标题逐字输入时**胶囊宽度随内容增长**（视频 f011→f014），不是固定宽度。
- `· HH:MM` 再次确认为**到期时刻**：视频录制时约 23:33，
  `24 min · 23:57`、`30 min · 00:03`（跨午夜）全部吻合。

### 提交 / 多任务

- 回车或点「↑」→ 提交草稿：胶囊消失、`×` 变回 `+`、出现**白色粗描边进度圆环**
  （内深色圆 + 剩余分钟数，顶部缺口表示已消耗比例，直径 34pt、线宽 3pt）。
- 点「+」再建：已有圆环保留，重新出现 `×` + 圆环们 + 新胶囊。
- hover 圆环显示 `标题 · 剩余时间` tooltip，右上角小 `×` 可删除；最后一个消失后回到纯 idle。

### 点「×」关闭动画（34 帧逐帧录制）

| 时间 | 对标实测 |
|---|---|
| 0ms | `× 616-694` + 胶囊 `722-992`（已开始收缩） |
| 63ms | `× 659-739` + 胶囊 `803-999`（宽 197px） |
| 101ms | **胶囊已消失**，只剩 `× 690-772` |
| 166ms | `× 735-817` 继续右移 |
| 272ms | `× 758-840` 回到中心，位移 +71pt |
| 305ms | `760-842` 过冲 2px |
| 501ms | `758-841` 收敛 |

- 即「**右边先消失、圆按钮随后移回中心**」，两者同时进行但胶囊快约 2.7 倍。
- 复刻用**同一套几何**实现：`HStack` 居中 + 胶囊宽度 / spacing 随 progress 收缩，
  布局自动把按钮从中心左侧 71pt 推回中心，无需手写字形位移动画。
  实测复刻：胶囊 ~129ms 消失、按钮 ~330ms 到位（对标 101 / 272ms）。
- 曲线 `timingCurve(0.25, 1.15, 0.35, 1, duration: 0.52)`。

---

## 4. 拉伸交互（本轮重点，单次不松手手势）

> **手势模型**：`mouseDown` → 连续 `mouseDragged` → `mouseUp` 提交。
> **中途松手即完成选择**，不能停下来再继续；这是「左拉录不到」的根本原因。

| 项 | 规格 |
|---|---|
| 位移基准 | 相对**按下瞬间**的水平位移 `dx`（pt，全局鼠标坐标） |
| 分钟数 | `clamp(1, 99, base + round(dx / 6.8))` |
| 胶囊宽度 | `base + 0.48 · dx`（pt），HStack 居中 → 两端各外扩 `0.24 · dx`，`×` 同步左移 |
| 中间收窄 | `pinch = min(0.31, dx / 1100)`；中间每侧内收 `pinch · r`，饱和于中间高 25pt |
| 形状 | `RubberShape`：两端保持 36pt 全高半圆，中间用三次贝塞尔平滑内凹 |
| 负位移 | **完全无效**：不压缩、不低于 1 min、形状恒为 140pt |
| 回程 | `dx` 回落则分钟数/宽度回落；实测有弹簧迟滞（同一 `dx` 回程比去程少约 7 min） |
| 上方指示器 | 拖拽时浮出 24pt 圆形分钟数指示器 |
| 边界 | 1 ~ 99 min（用户确认），`dx ≈ 666pt` 触顶 |
| 松手回弹 | neck 瞬间归零；宽度 `397→409→418→420→417px` 收敛，约 0.35s；进入编辑态 |

### 拉伸音频－触觉反馈（用户纠错，二进制取证）
- 设置项文案：`Audio-Haptic Experiences` / "Adds tactile feedback on newer MacBook
  trackpads **and sound while stretching the widget**." —— 触觉与声音是**同一个开关**下的两种反馈。
- 二进制符号：`_lastPlayedMinutes`、`_lastPlayTime`、`_audioHapticExperiences`、
  `_soundsEnabled`、`onCollapseSound`、`Ticking`、`FocusSoundManager`。
  `_lastPlayedMinutes` 证明按「跨过一格分钟」触发；`_lastPlayTime` 证明带时间节流。
- 音效资源：`drag-sound.aiff`（32kHz / 双声道 / **0.066 秒**极短滴声）。
  本项目 `Sounds/drag-sound.aiff` 与对标资源 SHA-256 完全一致
  (`2bedc76f…872b5edc`)，不是自制替代音。
- 曾经的 bug：只在 `onEnded`（松手）播一次，拖动全程**只有震动没有声音**。
  修法：`onChanged` 中 `minutes != lastHapticMinute` 时同时触发
  `HapticsService.tick()` 与 `SoundManager.shared.playStretchTick()`。
- 实现要点：4 个 `AVAudioPlayer` 预解码轮转复用（每格 `currentTime=0; play()`），
  0.045s 最小间隔节流；避免每次同步解码阻塞主线程动画。
- 验证：12 次拖拽位移（每次跨约 6 分钟）→ 滴声触发 **12 次**；编译通过。

### 实测对照（窗口 2x 像素，逐帧 OCR）

| dx (pt) | 对标 长度 / 分钟 | 复刻 长度 / 分钟 | 中间高(对标/复刻) |
|---:|---:|---:|---:|
| 0 | 280px / 1 | 280px / 1 | 72 / 70 |
| 95 | 375 / 15 | 371 / 15 | 66 / 66 |
| 195 | 472 / 30 | 467 / 30 | 58 / 60 |
| 340 | 611 / 51 | 607 / 51 | 50 / 50 |
| 430 | 696 / 64 | 693 / 64 | 50 / 50 |
| 520 | 779 / 77 | 779 / 77 | 50 / 50 |

### 两个实现陷阱（已修，务必保留）

1. **窗口拖拽监听抢事件**：AppKit 的 local monitor 早于 SwiftUI `DragGesture` 收到 `mouseDown`。
   若按下点在手柄热区还去移动窗口，`translation` 会彻底错乱。现在在 `mouseDown` 时用
   `event.locationInWindow` 命中热区（x 452~500、y 28~78）+ hover 标志双重判定，直接跳过窗口拖拽。
2. **不能用 `DragGesture.translation`**：它是视图局部坐标，而拉伸中胶囊变宽、手柄右移，
   位移被自身几何变化抵消约 15%（dx=520 实测只拿到 ~435）。改用
   `NSEvent.mouseLocation.x - dragStartGlobalX` 全局坐标后数值完全对齐。

---

## 5. 动画细节

| 动画 | 模型 | 参数 |
|---|---|---|
| 点「+」展开 | 二进制证据 `NSAnimationContext` + `setDuration:` + `setTimingFunction:` → **固定时长 + 缓动**，不是 SwiftUI spring | `timingCurve(0.34, 1.62, 0.64, 1, duration: 0.40)` |
| 展开实测曲线 | 逐帧 70 帧 @~16ms | 启动 47ms、峰值 279ms、收敛 453ms、过冲 10.8%（胶囊 154pt > 140pt） |
| 复刻曲线 | 同法录制 | 峰值 273ms、收敛 442ms、过冲 11.5% |
| 拉伸松手 | 欠阻尼 spring 回弹 | `spring(response: 0.32, dampingFraction: 0.78)`，形变瞬间归零 |
| 冷启动 | 首次点击比后续慢 ~100ms | 预热 SF Symbols / AVAudioPlayer / `NSVisualEffectView` 后 94ms；同进程第 2 次 48ms（对标 47ms），剩余是系统级 click-to-activate |

### 抛物线上凸让位（用户纠错，引导视频 1/60s 逐帧取证）

**触发条件**：已有 ≥1 个已提交圆环时，点「+」新建草稿。
圆环被 HStack 挤向左侧的同时，不是纯水平平移，而是**先上凸再落回**。

| 项 | 实测 |
|---|---|
| y 轨迹 | `265 → 261 → 259 → 257 → 257 → 259 → 261 → 263 → 265` |
| x 轨迹 | `694 → 630 → 540 → 494 → 484 → 486 → 492 → 504`（左移 210px，回弹 20px） |
| 形状 | `4u(1-u)` 抛物线；峰值上凸 8px ≈ 圆环直径 84px 的 **9.5%** |
| 换算 | 34pt 圆环 → `ringArcLift = 3.2pt` |
| 峰值 / 归零 | 相对动画启动约 115ms / 300ms |
| **提交时** | 胶囊变圆环那段 y 恒定 265，是**纯水平**移动，不要加弧线 |

取证方法：从 `Assets.car` 抠出的 27s 引导视频按 1/60s 密集抽帧，
用「圆周近白像素投票」（霍夫式）逐帧测圆环中心 `(x, y)`；
全片 271 帧 @0.1s 复核，圆环 y 只落在 259~268（基线 265），
证实没有更大的垂直轨迹。关键区间：`10.2~11.4s`（新建草稿）、
`20.7~21.8s`（提交，纯水平）。

**实现陷阱（已踩）**：不能在 View 里写
`offset(y: -A * 4*u*(1-u))` 再用 `withAnimation` 把 `u` 从 0 动到 1——
SwiftUI 只插值起终值，两端都是 0，中间全程 0，弧线根本不出现
（实测圆环 y 恒定 105/106）。
正解：自定义 `GeometryEffect`，把 `u` 作为 `animatableData`，
在每帧的 `effectValue` 里现算 `4u(1-u)`；x 位移复用扩张曲线，y 弧线单独一条曲线。

#### 时序修正（用户第二轮纠错：弧线要在整体回弹结束前收完）

第二轮用 30fps 视频 + 57.5fps 屏幕录制分别重测两条曲线（都相对「x 开始位移」记时）：

| | 对标 | 复刻（修正前，对称缓动 0.30s） | 复刻（修正后） |
|---|---|---|---|
| 上凸峰值 | 9.2% @**134ms** | 9.6% @204ms | 9.6% @**116~134ms** |
| y 归零 | ~300ms（1.25px @334ms） | 338ms | **260ms** |
| x 过冲峰 | -211px @233ms | -85pt @206ms | -85pt @206ms |
| x 收敛 | 534ms | ~450ms | **403ms** |

结论：对称缓动会把峰值压到与 x 过冲同一时刻，看起来像「回弹完了才抖一下」。
最终曲线 `timingCurve(0.30, 0.12, 0.55, 1, duration: 0.28)`——
`u=0.5` 落在 41.6% 处（≈116ms），260ms 归零，而 x 要到 403ms 才收敛，
满足「弧线在整体回弹结束前就完成」。见 `17_arc_completes_before_rebound.png`。

---

## 5.5 点击热区拆分 / 手动输入时间 / 悬停提示（用户第三轮纠错）

### 点击热区（原实现是错的）

老实现把整块「模式图标 + N min」绑在同一个 `onTapGesture { toggleMode() }` 上，
于是**第一次点图标或数字就直接把 Reminder 改成了 Task**。对标实际是两个热区：

| 点哪里 | 运行态（未编辑） | 编辑态 |
|---|---|---|
| 模式图标 | 进入编辑，**不改模式** | Reminder(时钟 / Reminder...) ↔ Task(对勾 / Task...) |
| 分钟数字 | 进入编辑，**不改模式** | 数字变成可输入的分钟数 |
| 胶囊空白处 | 进入编辑 | — |

证据：对标二进制符号 `_isEditingTime` / `_timeInputText` / `_timeFieldFocused` /
`_shouldFocusTimeField` / `minMinutes` / `maxMinutes` / `maxManualMinutes`，
说明「时间编辑」是与「标题编辑」并列的独立子状态。

实现坑：点「+」的那次 `mouseUp` 会被 SwiftUI 重新命中到刚出现的胶囊上，
导致「刚建好就直接进编辑态」（对标是显示 ||| 手柄）。用 `appearedAt`
挡掉出现后 0.25s 内的点击。

### 手动输入时间的预览气泡

输入分钟数时，胶囊上方浮出到期时刻气泡（对标截图 "20:46"）。
2× 截图实测：`91x45px = 45.5x22.5pt`、圆角 ~5pt、**无尾巴**（与悬停提示不同）、
白字 cap 高 16px ≈ 8pt（≈12pt semibold）、距胶囊顶 ~3pt、左偏移 ~22pt。
输入时数字后面不再显示 "min"，`Return` 提交并夹到 `1...999`。

### 悬停圆环的提示气泡

老实现用的是 `.help(...)`（系统 tooltip），既不是对标的样子也不会和 × 同级出现。
对标二进制有 `TooltipShape` + `ArrowDirection` + `_hoverTask` + `_hoveredTimerId`
+ `_isWindowInUpperHalf`：**自绘**气泡（圆角矩形 + 指向圆环的三角尾），
窗口在屏幕上半区 → 气泡挂在圆环下方、尾巴朝上；下半区 → 翻到上方、尾巴朝下。

实现：`TooltipShape: Shape`（尾巴按圆环中心对位、夹在本体范围内）+
`RingTooltip`；圆环用 `PreferenceKey` 上报自己在容器里的中心 x，
气泡整体再夹在 800pt 容器内不被裁掉。见 `18_tap_targets_time_input_tooltip.png`。

---

## 5.6 全屏提醒 / 点击音 / 模式切换动效（用户第四轮纠错）

### 到点不是"响一声"，而是铺满整屏（Blur screen notification）

老实现到点只发一条系统通知 + 播一个音效。对标实际是"Full Screen Reminders"：

| 项 | 实证 |
|---|---|
| 类型名 | `NotificationPanel` / `NotificationWindowHolder` / `NotificationContentView` / `MaskedVisualEffectBlur` |
| 字段 | `displayDuration`、`hideAnimationDuration`、`textHideDuration`、`textHideDelay`、`maskImageName`、`_autoCloseEnabled`、`buttonHeight`、`buttonCornerRadius`、`buttonBorderWidth`、`buttonIconSize`、`buttonFontSize`、`okeyHorizontalPadding`、`snoozeHorizontalPadding`、`_showSnoozeMenu` |
| 文案 | `REMINDER`、`TASK COM…PLETED`、`Close`、`Snooze R…`、`Extend T…` |
| 设置 | `Notifications style` = Standard macOS / **Blur screen notification**；`Test Reminder`（测试按钮） |
| 视觉 | 宣传图：整屏虚化 + 压暗，中间 `REMINDER` 小字 + 大标题 + `Close`（实底）/ `Snooze for 5 minutes`（描边）两个胶囊按钮 |

复刻：`Views/ScreenNotificationView.swift`
- 每块屏幕一个 `NSPanel`（`level = .screenSaver`，`canBecomeKey`），主屏放内容、副屏只放虚化；
- 背景 `NSVisualEffectView(.underWindowBackground, .behindWindow)` **实时**虚化真实桌面
  （不截屏、不需要屏幕录制权限，等价于对标的 MaskedVisualEffectBlur）；
- **模糊是纵向渐变的，不是整屏均匀一层灰**（用户实测纠错）：给材质设
  `NSVisualEffectView.maskImage` —— 底部 alpha 1.0 → 顶部 0.0 的竖向渐变位图，
  效果是**底部浓雾、往上逐渐露出清晰桌面**。
  为什么不用 SwiftUI 的 `.mask()`：behindWindow 材质一旦被丢进 SwiftUI 的离屏合成就
  取不到后方内容（退化成死灰，和 `screencapture -l` 抓到的一样），而 `maskImage`
  是材质自身的能力，模糊照常、只是被裁掉的部分露出真实桌面。
  渐变节点（`DMDesign.reminderFadeStops`，alpha/location，0=屏幕底）：0.92/0、0.85/0.12、
  0.70/0.20、0.50/0.25、0.36/0.30、0.30/0.35、0.255/0.40、0.215/0.45、0.18/0.50、
  0.145/0.55、0.10/0.60、0.05/0.65、0/0.70、0/1.00 —— 0~20% 浓雾平台，20~65% 缓慢下降，
  65% 以上全透明；
- **这个材质对 mask alpha 的视觉响应远非线性**（阶梯标定实测，把屏幕切成 10 段、
  每段固定一个 alpha，再比「模糊后还剩多少清晰度」）：

  | alpha | 1.0 | 0.9 | 0.8 | 0.7 | 0.6 | 0.5 | 0.4 | 0.3 | 0.2 | 0.1 |
  |---|---|---|---|---|---|---|---|---|---|---|
  | 保留清晰度 | 2.8% | 1.0% | 0.3% | 0.6% | 16% | 22% | 11% | 18% | **79%** | **87%** |

  即 alpha 1.0→0.3 视觉上**全是糊**（差别在噪声级别），「糊→清」几乎全部发生在
  **0.25 → 0.12** 这一窄段。所以曲线必须让 alpha 在 0.70→0.05 之间缓慢下降，
  把这段窄区间摊到 20%~65% 的高度上。
  反例（都试过）：alpha 均匀从 1.0 线性降到 0 → 20%~60% 整段停在「糊」平台，
  看着「完全没有变化」（用户实测）；把 0.56→0.13 压在 36%~70% → 「突然清楚」；
- 压暗同样是纵向的、区间与蒙版对齐：从底 65%（从顶 0.35）开始起压，到底 0.16，顶部全透明。
  早先用的「黑 0.18 全屏 + 径向渐变」会变成四角发黑的整屏灰，已删除；
- 文案：`REMINDER` / `TASK COMPLETED`（12.5pt semibold，字距 2.6，白 55%）+ 标题 46pt bold；
- 按钮：高 38、圆角 10、Close = 白 17% 实底、Snooze = 白 38% 描边，hover 提亮；
- 动画：窗口 alpha 0→1（0.26s）+ 内容 10pt 上浮淡入；Esc / Close 关闭（0.22s 淡出）；
- Snooze 直接建一个 5 分钟的同名定时器（`_showSnoozeMenu` 的菜单项留作后续）。
- 选了 blur 样式时**不再排系统通知**，否则到点会弹两次（`NotificationService.schedule` 里直接 return）。

### 点时间图标要有声音（早期结论，已被第五轮纠错覆盖，见下一节）

对标把点击音和触觉放在同一个开关（`_audioHapticExperiences`）里。
`tapIcon()` 现在：触觉 `HapticsService.tick()` + `SoundManager.play(.drag)`
（0.066s 的 `drag-sound.aiff`，与拉伸滴声同一个音源），受"播放拖拽音效"开关控制。

### 音效归位 / 胶囊出现组合动画（用户第五轮纠错）

| 动作 | 声音 | 落点 |
|---|---|---|
| 点「+」创建草稿 | 静音 | `TimerManager.create()` 移除 `.drag` |
| 点时间图标切 Reminder / Task（含进入编辑态） | 静音，保留触觉 | `GlassPill.tapIcon()` 移除 `playTapSound()` |
| 拉伸中每跨 1 分钟 | `drag-sound.aiff` 66ms 滴声 | 见 §4，不变 |
| 拉伸松手 | **`Pong.aiff`（0.85s）确认音** | `onEnded` 由 `.drag` 改 `.pong`，对标 `onCollapseSound` |

胶囊出现：onboarding 视频 f26 是「又矮又窄」的**空心玻璃条**（约最终 6 成大小），
f28 才看得清 `1 min / |||`，f30 / f34 宽高一起长到位 —— 不是单纯宽度从 0 横向拉开。
因此在原有宽度展开曲线之外叠加一套组合动画：
`scaleEffect(0.62 → 1, anchor: .center)` 让整体从小到大；内容按
`(p - 0.30) / 0.70` 延迟淡入并 `0.90 → 1` 轻微放大；玻璃底始终可见。
过冲部分 clamp 到 1，避免宽度过冲 10.8% 与缩放过冲相乘变成 15%。

### 完整文本展示 / 到期优先级（用户第六轮纠错）

- 旧实现：`displayFullText` 时在胶囊**下方** `.overlay(alignment: .bottom)` 挂一行
  9pt 的「标题 · mm:ss」小字 —— 位置错误，已删除。
- 对标截图（用户本轮提供）：`+` / 白色圆环「19」/ 右侧深色胶囊；胶囊内左侧是
  完整标题「写新视频脚本」、右侧是白 10% 底的「20 min」圆角块；
  **没有 `|||` 拉伸手柄、没有「· HH:MM」、胶囊下方没有独立文字行**。
- 实现（初版，已被第八轮重构替换，见本节末）：新增只读 `FullTextPill`（190×36pt，
  标题 + `N min` 块），无草稿胶囊时出现在 HStack 末尾；有草稿时由 `GlassPill`
  把「· HH:MM」换成标题、非编辑态宽度放宽到 198pt，并保留模式图标 / 拉伸手柄等
  既有交互热区。`N min` 取设定时长 `duration`（圆环里的 19 才是剩余分钟数）。
  当前实现改为 `FullTextPillContent` 只放内容，玻璃外壳与草稿层共用一份。
- 优先级：`TimerManager.rings` 按 `fireDate` 升序 —— 最近到期排第一位；
  信息胶囊取 `rings.first`（初版取 `nextTimer`，但 `nextTimer` 会把未提交草稿
  也算进来，取消瞬间会闪一条「1 min」再跳走，已在第八轮更正），
  多个任务/提醒时始终展示最紧急的一条。

### Sounds 开关滞后一拍（用户第七轮纠错）

现象：Focus 页关掉「Sounds」，滴答声继续；**再点开反而停了**。

根因：`@Published` 在 **willSet** 阶段就把新值发给订阅者。
`TimerManager.init()` 里的 `sink` 是同步执行的，里面回读
`settings.playFocusSound` 拿到的是**旧值** —— 用 `swift -e` 实测：
`sink 收到新值: false  读属性拿到: true`。于是开关状态整整错一拍。

修法：`sink { enabled, index in ... }` 直接用订阅收到的新值，传给
`syncFocusLoop(soundsEnabled:soundIndex:)`；只有 `persist()` 这类常规路径
不传参时才回读 settings（那时属性已写入，是准确值）。
顺带修好换选音效卡时循环仍播放上一个素材的问题。

### 图标切换有动画 + 「图标 + N min」块内有道高光扫过

二进制字段 `_iconScale`、`iconRotationAngle`、`gradientBorder` 三个名字对上了这个观感：
- 图标：时钟「缩小 0.45 + 反向旋转 -75° + 淡出」与对勾「放大 + 正向旋转 + 淡入」
  交叉进行，`spring(response 0.34, damping 0.66)`；
- 光扫：**只在内嵌时间块里扫，不是整条胶囊**（用户实测纠错：整条扫像玻璃反光，
  块内扫才像这块控件自己在响应）。`LinearGradient` 高光带（白 13%→28%→13%）斜 16°，
  带宽 `max(22, 块宽 × 0.62)`，`offset = u × (块宽 + 带宽) - 带宽`，
  u 从 0（完全在块左外侧）走到 1（右外侧），两端都被块自身的圆角 15 裁掉，
  `easeInOut 0.40s`。
- **方向跟着切换方向走**（用户实测纠错）：切到 Task 时 `u: 0 → 1`（左→右），
  切回 Reminder 时 `u: 1 → 0`（右→左），不是每次都从左往右。

逐帧实测（60fps 录屏，取块内相对静止帧的亮度增量重心）：
切到 Task 那一扫重心 1604 → 1678 px（右移），切回 Reminder 那一扫 1682 → 1598 px（左移），
两段方向相反。把光带固定在块中部截图（窗口截图 2× 下行亮度剖面）：
时间块内峰值 **141**、块外标题区仍是胶囊底色 **82**，即 0 提升。

见 `20_fullscreen_reminder.png`、`21_mode_switch_icon_sweep.png`、`22_sweep_scope_timeblock.png`。

### 取消草稿 → 完整文本胶囊的动画连贯性（用户第八轮纠错）

现象（用户两张截图）：开启「在小组件中显示完整文本」后，点「+」新建、再点「×」取消，
会先看到草稿胶囊整条消失、空一拍，然后信息胶囊才重新出现。

**根因不是动画时长，是视图身份。** 旧实现把「草稿胶囊」和「完整文本信息胶囊」写成
HStack 里两个互斥 `if` 分支：草稿随 `pillFactor` 收到 0 被移除，信息胶囊要等
`pillTimer == nil` 才插入。SwiftUI 对两个不同分支按「移除 A / 插入 B」处理，
即使两边都挂 `.transition`，中间仍有一段没有玻璃的空窗；而
`DispatchQueue.main.asyncAfter(0.52)` 只是把 B 的插入硬延后，并没有让两段动画
共用一条时间线。

**设计：单一常驻槽位 + 单一进度。**

| 旧 | 新 |
|---|---|
| 两个互斥视图、两段动画 | 一个 `GlassPill` 玻璃外壳常驻，内部 `ZStack` 叠两层内容 |
| 取消 = 宽度收起到 0 → 空窗 → 重新撑开 | 取消 = 190pt ↔ 198pt 插值，整排不二次位移 |
| `pillTimer == nil` 才插入信息胶囊 | `capsuleTimer = pillTimer ?? readonlyTimer`，槽位始终存在 |
| 硬编码 `asyncAfter(0.52)` 清理快照 | `withAnimation(... completion:)`，时长即 `closeAnimation` 的 0.52s |

- 内容交叉淡化：`draftProgress = clamp(expansion)`，草稿层 alpha = `p`，
  只读层 alpha = `1 - p`；玻璃底 / 描边 / 阴影全程只有一份。
  `FullTextPillContent` 只放内容，不再自带 `VisualEffectBlur`，避免两层材质叠加变浓。
- 几何：`DMDesign.pillWidthFullText = 190`，
  `capsuleWidth = 190 + (draftWidth - 190) × p`；`capsuleLeading` 恒为
  `elementGap = 11.5`（非常驻时才随 `pillFactor` 从 0 长出）。
  常驻时 `appearProgress` / `pillScale` 固定为 1，玻璃不做「从小到大」。
- **数据源必须取 `rings.first`**：`rings` = 已提交项按 `fireDate` 升序；
  `TimerManager.nextTimer` 会把未提交草稿也算进来，取消瞬间会先闪「1 min」再跳走。
- 关闭事务用 `withAnimation(DMDesign.closeAnimation) { expansion = 0 } completion: { ... }`
  替换硬编码延时；completion 里 `guard timers.draft == nil`，
  防止「取消后立刻再点 +」时把新草稿的快照误清掉。
- 过渡期冻结**编辑态宽度**：取消瞬间 `bridge.isEditing` 立刻变 false，
  两位数分钟时草稿宽度会从 208pt 跳到 198pt，用
  `let editing = bridge.isEditing || (isClosing && pillTimer != nil)`
  保持 208 → 190 连续插值。内容结构**不**冻结：`TextField` 必须随编辑态一起移除，
  否则 `@FocusState` 会在常驻胶囊的不可见草稿层里留下幽灵输入框。
- 拉伸中取消 / 提交（`handle.onEnded` 不会触发）时，关闭分支补上
  `bridge.isStretching = false` / `hoveringStretchHandle = false`；
  否则 `WidgetWindowController.trackDrag` 会一直认为「正在拉伸」，
  从此拒绝拖动整个 widget 窗口。

**边界矩阵（静态推演 + 编译验证）**

| displayFullText | rings | 槽位 | 新建 / 取消 / 提交 |
|---|---|---|---|
| 开 | 有 | 常驻，190pt 只读 | 190 ↔ 198pt 插值 + 交叉淡化，玻璃不消失 |
| 开 | 无 | 无常驻 | 走原 0 ↔ 198pt 展开 / 收起 + 缩放组合动画 |
| 关 | 有 | 无常驻 | 同上，只读信息胶囊不出现 |
| 关 | 无 | 无常驻 | 同上 |

三个方向共用一条 `expansion` 曲线：取消与提交走 `closeAnimation`，新建走
`expandAnimation`；提交后 `rings.first` 变成刚提交项，只读层淡入的自然就是新标题。
设置页现场开关时槽位的插入 / 移除走
`.opacity.combined(with: .scale(0.92))` +
`.animation(DMDesign.expandAnimation, value: settings.displayFullText)`，不硬跳。

**诚实边界**：① 只读 `N min` 仍取设定时长 `duration`，不是剩余时间；
② 暂停任务仍按原 `fireDate` 参与排序；③ 草稿态保留模式图标与 `|||` 手柄，
未做成纯只读样式；④ 在 520ms 关闭事务进行中切设置开关，宽度曲线会从
「190 ↔ 198」切到「0 ↔ 198 × e³」，跳变会被 `.animation(value:)` 平滑但仍是两套曲线，
常规操作几乎不命中，未引入事务锁以免增加状态复杂度；
⑤ 只做编译与静态几何推演，未做 60fps 逐帧录屏复核手感。

---

## 5.7 右键菜单 + Liquid Glass 窗口（用户第五轮纠错）

### 去掉菜单栏图标，改用 widget 右键

对标没有菜单栏常驻图标，入口是**在 widget 上右键**：Settings / History / 剩余额度 /
Always on Desktop / Quit ⌘Q。已删除 `NSStatusItem`（`setupStatusItem`）。

复刻：
- `AppDelegate` 实现 `NSMenuDelegate`，`menuNeedsUpdate` 每次弹出时重建条目，
  这样「You have N reminders left」和「Always on Desktop」的勾选状态是实时的；
- **`NSView.menu` 在 SwiftUI 承载视图里会被吞掉**（SwiftUI 自己处理右键），
  必须用 `NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown])` 兜底：
  只在 widget 窗口内、且拿到了菜单时才 `NSMenu.popUpContextMenu` 并消费事件；
- 菜单用系统 `NSMenu`，不自绘 —— macOS 26 起系统菜单本身就是 Liquid Glass 材质，
  自绘反而会退化成旧样式。`Quit` 带 `keyEquivalent "q"`，弹出时显示 ⌘Q。

### Settings / History 窗口改 Liquid Glass

对标这两个窗口是旧的深灰面板；按要求改用 macOS 26 的官方玻璃：

- 窗口：`styleMask` 加 `.fullSizeContentView`、`titlebarAppearsTransparent`、
  `titleVisibility = .hidden`、`titlebarSeparatorStyle = .none`、
  `backgroundColor = .clear` / `isOpaque = false`；
- `contentView` 直接换成 **`NSGlassEffectView(style: .regular)`**（AppKit 原生 Liquid Glass，
  macOS 26+），`tintColor = windowBackgroundColor @ 10%` —— 纯玻璃太透、背后如果是花哨窗口
  会顶上文字，这一层低透明度染色是系统玻璃面板的常见做法；
- SwiftUI 内容 `.background(Color.clear)`，不要自己画底色；按钮改 `.buttonStyle(.glass)`；
- **顶部不要自己再加留白**：`fullSizeContentView` 窗口里 SwiftUI 已经按 safe area 避让标题栏，
  再加 `padding(.top)` 会变成「红黄绿下面一大片空白」；
- History 重做成：标题 + 三段 `Picker(.segmented)`（All History / Tasks / Reminders）+
  搜索框（`.thinMaterial`）+ 空状态（时钟图标 + No timers）/ 列表（行透明、hover 才高亮）。

见 `28_context_menu_glass_windows.png`。

---

## 5.8 国际化（中 / 英，跟随系统 + 手动切换）

### 文案资产

- `AnchorApple/Localizable.xcstrings`（String Catalog，`sourceLanguage = en`，
  90 个键，全部显式写了 `en` / `zh-Hans` 两份）。工程由文件夹同步组管理，
  文件放进 target 目录即自动入库；`localizations.supported` 追加 `en` / `zh-Hans`，
  `development` 保持 `en`（不匹配任何语言时兜底英文）。
- **关掉了 `STRING_CATALOG_GENERATE_SYMBOLS`**：`Reminder` 与 `REMINDER` 两个键
  会生成同名 Swift 符号，`xcstringstool generate-symbols` 直接报错中断构建。
  本工程不用 `.StringKey` 符号，关掉最省事。
- 语言无关的键（`Anchor`、`·`、`· %@`、`%@ · %@`、`%lld`）标 `shouldTranslate: false`，
  进源语言包但不进译文包，运行时落回键本身。

### 运行时切换：改 Bundle 查找，而不是改调用点

`LanguageManager` 在启动早期把 `Bundle.main` 的类换成 `LocalizedBundle`
（`object_setClass`，子类不新增存储属性），并覆写
`localizedString(forKey:value:table:)` 指向选定语言的 `.lproj`：

```swift
final class LocalizedBundle: Bundle, @unchecked Sendable {
    override func localizedString(forKey key: String, value: String?, table t: String?) -> String {
        if let b = LanguageStore.overrideBundle { return b.localizedString(forKey: key, value: value, table: t) }
        return super.localizedString(forKey: key, value: value, table: t)
    }
}
```

这样 `Text("字面量")` / `Label` / `Button` / `NSLocalizedString` / `String(localized:)`
**一次性全部生效**，不用给上百处调用点套 `LocalizedStringKey(...)`。
显式选语言时 `overrideBundle` 指向该语言包；「跟随系统」时置 nil，落回 `Bundle` 原生解析。

需要命令式取文案的地方（`NSMenu` 条目、窗口标题、通知内容、默认标题）用
`L("key")` / `L("%lld min", n)` —— 它们拿不到 `LocalizedStringKey`。

### 三个坑（都踩过）

1. **别写 `AppleLanguages`**。早期实现为了「重启后也生效」把 `AppleLanguages`
   写进本 app 偏好；结果 `CFBundle` 首次查找就把解析结果缓存了，
   用户再切回「跟随系统」时删掉该键也回不到系统语言（界面仍是上一次的语言）。
   现在完全不碰它，只靠查找层。
2. **只改查找层不够，SwiftUI 还要重建**。`Text` 的值没变（同一个 key）时
   SwiftUI 不会重新解析文案。根视图套 `LocalizedRoot`，在语言变化时换 `.id(revision)`
   强制重建整棵子树；同时注入 `.environment(\.locale)`，让日期/数字跟着语言走
   （英文环境下 `November 8, 2026`，中文环境自动变成中文日期）。
3. **重建会丢 `@State`**。设置页的 Tab 选择改成 `@AppStorage("settingsTab")`，
   否则切语言后从「通用」跳回「快捷键」。widget 用 `rebuildOnChange: false`：
   它带着展开动画/草稿等中间态，不能为了换语言整体重建（胶囊里的 `N min` 用
   `L()` 取成品字符串，随每秒重绘自然更新）。

### 其它实现要点

- 三元表达式必须显式标类型（`private var planText: LocalizedStringKey { … }`），
  否则会被推断成 `String` 而绕过本地化；`Text(String)`、`Text(verbatim:)` 同理。
- `SettingsTab` / `HistoryWindowView.Filter` 的 `rawValue` 只当 id 用，界面文案另给
  `LocalizedStringKey` 计算属性。
- 菜单是每次 `menuNeedsUpdate` 重建的，所以右键菜单天然跟着语言变；
  已打开窗口的标题在 `LanguageManager.onChange` 里同步刷新。
- 英文下「Default creation type」这类长标签会把分段控件挤换行，
  `Picker` 的 `frame(maxWidth:)` 从 260 放宽到 330。

### 验证

- `.stringsdata` 差集（`SWIFT_EMIT_LOC_STRINGS`）确认 78 个编译期提取键全部在目录里；
  先断言 `len(extracted) > 0` 且含对照键，否则「零漏译」可能是读取失败。
- 运行时：`跟随系统`（中文）⇄ `English` 来回切，菜单 / 设置七个页签 / History /
  全屏提醒 / 组件胶囊全部即时切换，窗口标题与重启后状态均正确。

见 `29_i18n_zh_en.png`。

---

## 5.9 设置六页按对标重做（用户第六轮纠错）

用户给出 6 张对标截图：设置六页（General / Widget / Notifications / Focus /
Shortcuts / About）此前是我们自拟的旧布局，全部按截图重写。

### 版式基准（逐页像素实测）

- 窗口 550pt 宽（对标截图 1100px @2x）；行高 48、左右边距 32.5；
  分区分隔线 `primary.opacity(0.12)`。
- 工具栏六页签：图标 19 + 文字 12，选中态 `.regularMaterial` 圆角块。
- **每个页签窗口高度不同**：对标截图逐页实测（General 24 / Widget 10 /
  Focus 34… 内容顶距），切页时由 `onPaneHeightChange` 回调 AppDelegate
  把窗口顶部钉住、只改高度。曾在 ScrollView 内用 `onGeometryChange`
  自适应，但测量会被裁剪，改回每页固定高度常量。

### 各页要点（对照截图）

- **General**：语言（跟随系统/English/简体中文）、登录启动、与 Apple
  提醒事项同步（含灰色说明行）、免费版额度 + 获取 PRO 按钮。
- **Widget**：全屏时隐藏（勾选框）、始终显示在桌面 + 托盘动画、
  默认类型（提醒/任务，真实生效：`defaultCreationType` 决定 + 的创建模式）、
  小组件效果（冻结模糊/液态玻璃）、显示器（Picker，读 `NSScreen.localizedName`）、
  位置（顶部/底部/自定义 → `applyLayout()` 真实摆放）、尺寸滑杆
  （`WidgetScaleRoot.scaleEffect` 居中缩放，不改容器命中坐标系）、
  声音与感触 + 灰色说明。
- **Notifications**：笔记本插画（自绘路径）、通知样式分段（全屏虚化/常规）、
  自定义音效（播放按钮 + 开关）、10 秒后自动关闭（真实接线：
  全屏提醒 present 后 `Task.sleep(10s)` 自动 dismiss）。
  **默认关闭**（`autoCloseNotification` 默认 `false`），提醒常驻屏幕，
  只有用户主动打开开关才会 10 秒后收掉。
- **Focus**：专注模式大标题 + 「尤其适合注意力不易集中的人」副标题、
  声音开关 + 四张音效卡（滴答/心跳/双耳节拍/放松节拍，选中描边、
  未开声音置灰）、在小组件中显示完整文本（仅任务）、底部 widget 预览卡。
  Task 运行期间循环播放所选音效（`syncFocusLoop`：暂停/完成/删除即停，
  所有变更路径走 `persist()` 兜底同步）。
- **Shortcuts**：通用快捷键（打开小组件/取消上一个提醒）+ 快捷创建
  （5/10/15/25 分钟），右侧「录制快捷键」按钮。
- **About**：图标、名称 + FREE 徽标、版本号（读 CFBundleShortVersionString）、
  团队说明、访问网站/撰写评价/联系我们。

### 控件坑

- macOS 26 系统 `Toggle` / `.checkbox` 的外观与对标的自绘开关不符，
  统一换 `SettingsSwitch` / `SettingsCheckbox`（自绘，开关 51×24）。
- SDK 27 没有 `rectangle.badge` 符号，通知页签改 `app.badge`。

### 验证

- 位置：顶部 Y=52 / 底部 Y=939（`allwin` 实测窗口坐标）；
- 自动关闭：Task 到期后全屏提醒 +59s 出现、+70s 消失（≈10s 延迟 +
  轮询粒度）；
- 文案差集：90 个编译期提取键全部在目录（catalog 101）；
- 证据 `30_settings_six_panes.png`（六页对标 vs 复刻）。

### 诚实边界

- 音效素材 bundle 里只有三段（drag/Pong/Funky），四张专注音效卡按
  最近映射播放；`log` 观测被沙盒拦截，专注音效的循环以代码路径 +
  用户试听为准。
- 快捷键页的「录制快捷键」目前只呈现 UI，录制器待接（对标的
  Carbon RegisterEventHotKey 逻辑未复刻）。

---

## 6. 材质与取色基准（最容易翻车）

- `screencapture -l <wid>` 抓的是窗口**脱离桌面合成**的自身渲染；
  `NSVisualEffectView(.behindWindow)` 无后方内容可混合时 fallback 成 0.05 近黑。
- `screencapture -x` 全屏才是用户所见：材质混合后方窗口，白底上呈稳定 **0.476**。
- 早期把窗口图的 0.05 当目标，把 tint 调到 0.985 → 变成不透光死黑块。
  正确标定：`tint 0 → 0.696`、`tint 0.32 → 0.515`，线性外推得 **0.39 → 0.474**。
- 判定玻璃是否「活」：改变 widget 后方背景，颜色不随背景变就是被不透明层盖死。
- 残留边界：孤立窗口渲染态我方 0.43 vs 对标 0.05（材质 fallback 不同），真实桌面已对齐，日常不可见。

---

## 7. 尚未 1:1 的部分（诚实边界）

- StoreKit 真实商品、`DeskMinderSetappManager` 授权、`syncWithReminders`（EventKit / Apple Reminders 同步）：需开发者账号、entitlement 与 TCC 授权弹窗，且会在用户真实提醒事项里建条目，目前是唯一未接线的开关/占位；其余三个「摆设开关」已在第九轮补实现（见 §9）。
- 全局快捷键录制、多屏 `WidgetScreenChanged`、auto-hide、Onboarding 视频页：缺逐帧参数或权限。
- 设置页除 Shortcuts 外 5 个 Tab：按功能名重建，**无真实截图证据**。
- 光标形状未能从对标直接抓到（非激活 layer-8 窗口不更新自定义光标），
  `openHand` / `closedHand` 按用户描述实现。
- `activeWindowCompensationAlpha` 的激活/失焦补偿曲线、回程迟滞的精确弹簧参数尚未完全拟合。
- **真机取证受限**：免费版 "up to 5 reminders" 累计额度已用满，对标弹出 PRO 购买弹窗
  （¥39.90 买断），提交钮变禁用态，真机无法再进入提交 / 多任务态。
  未清理任何授权数据；此后状态机与弧线动画均改由 onboarding 视频（不依赖运行态）取证。
  因此「已有 ≥3 个圆环时新建」的弧线相位、多个圆环是否错峰，目前**无直接证据**，
  实现按单个圆环同步上凸处理。
- 弧线时序已按第二轮重测修正（见 5 节表格）：峰值 116~134ms、260ms 归零，
  均早于 x 的 403ms 收敛，与对标 134ms / ~300ms / 534ms 同形。

---

- 全屏提醒目前缺三项证据：① 对标自动关闭的秒数（字段 `displayDuration` / `_autoCloseEnabled` 存在，
  但常量没读出来，所以复刻只支持手动 Close/Esc）；② Snooze 菜单项（`_showSnoozeMenu`）的具体时长列表，
  复刻先固定 5 分钟；③ 多屏时内容落在哪块屏（复刻取主屏）。
- 点时间图标的音效用的是 66ms 的 `drag-sound.aiff`（bundle 里只有 Funky / Pong / drag-sound 三段，
  后两段是通知音），对标具体用哪段没有直接取证。

## 8. 证据文件索引

| 文件 | 内容 |
|---|---|
| `01_visual_comparison.png` | 三态（idle/running/editing）对标 vs 复刻 |
| `02_onboarding_frames.png` | 27 秒 onboarding 视频帧总览 |
| `04_deskminder_onboarding.mp4` | 从 Assets.car 抠出的原始引导视频 |
| `05_icon_zoom.png` / `11_icon_detail_fixed.png` | 图标 4×/6× 放大逐项对比 |
| `06_animation_curve.png` | 展开动画宽度-时间曲线 |
| `07_real_settings_shortcuts.png` / `08_our_settings_shortcuts.png` | 真实设置页与复刻 |
| `10_why_it_changed.png` | 玻璃测量基准错误的四行原因对比 |
| `12_stretch_comparison.png` | 拉伸态逐位移对标 vs 复刻 |
| `13_state_machine.png` | 6 个状态（idle / 创建 / 两种编辑模式 / 提交圆环 / 多任务）对标 vs 复刻 |
| `14_close_animation.png` | 点「×」关闭动画逐关键帧对标 vs 复刻 |
| `15_gap_and_stretch_sound.png` | 「+」与圆环间距修复前后 + 对标参照 + 拉伸滴声规格 |
| `16_arc_trajectory.png` | 已有圆环时新建草稿的抛物线上凸让位，对标视频 vs 复刻逐帧 |
| `17_arc_completes_before_rebound.png` | 弧线时序修正：归一化上凸曲线 + 两侧 x 收敛时刻线 |
| `18_tap_targets_time_input_tooltip.png` | 点数字进时间输入（预览气泡）/ 悬停圆环提示气泡，对标 vs 复刻 |
| `20_fullscreen_reminder.png` | 全屏虚化提醒：对标宣传图 / 复刻 Reminder / 复刻 Task 完成 |
| `23_fullscreen_gradient_fade.png` | 全屏提醒背景改为纵向渐变虚化（底部浓 → 顶部透明），对标宣传图 vs 复刻 |
| `24_handle_trailing_padding.png` | 「|||」右边距对齐左侧时钟：改前左 13.5/右 8.5，改后 13.5/13.5 |
| `25_fullscreen_fade_even_slope.png` | 全屏渐变改为等斜率：上一版中段斜率 1.5（有断层感）vs 这一版每 10% 掉 0.086 |
| `26_fullscreen_fade_segments.png` | 全屏渐变按「底 0~20% 不变 / 20~65% 逐段变 / 65% 以上透明」重做，图上标了 20/30/40/50/60/65% 基准线 |
| `27_fade_alpha_calibration.png` | 阶梯标定（10 段固定 alpha → 保留清晰度）与按标定重排后的最终曲线 |
| `28_context_menu_glass_windows.png` | 右键菜单（替代菜单栏图标）+ Settings/History 改用 NSGlassEffectView，对标 vs 复刻 |
| `29_i18n_zh_en.png` | 国际化：右键菜单 / 设置·通用（含语言选择器）/ 全屏提醒，中文 vs English |
| `30_settings_six_panes.png` | 设置六页（General/Widget/Notifications/Focus/Shortcuts/About）对标 vs 复刻 |
| `21_mode_switch_icon_sweep.png` | 模式切换的图标旋转缩放 + 胶囊光扫（慢放录制逐帧） |
| `22_sweep_scope_timeblock.png` | 光扫修正：只在「图标 + N min」块内扫，方向随切换方向（左→右 / 右→左），块外 0 提升 |
| `vdense/`（临时） | 27s 引导视频 60 帧密集抽帧 |

---

## 9. 四个摆设开关补实现（第九轮）

冗余检查里「只有 UI binding、无逻辑读取」的四个设置项，本轮补上三个并修一处绑定错位。

- **UI 绑定错位（原报告未列）**：`SettingsRootView` 的 "Always on Desktop" 行原本把
  switch 绑到 `animateTray`，而 `alwaysOnDesktop` 在设置页没有开关、只能在 widget
  右键菜单 / 菜单栏菜单里切。已拆成两行，各自绑定正确字段。
- **显隐统一入口**：`onMenuBarModeChange` 泛化为 `onVisibilityChange`，
  `alwaysOnDesktop` / `hideInFullscreen` / `menuBarMode` 任一 didSet 都触发一次
  `syncWidgetVisibility()`；判断集中在 `shouldHideWidget`，避免设置页、右键菜单、
  全屏监听各自 show/hide 互相覆盖。`revealWidget()` 必须先改 `alwaysOnDesktop`
  再 `show()`：didSet 会同步重算显隐，若放在 show() 之后会把用户主动唤出的面板藏回去。
- **全屏时隐藏**：监听 `NSWorkspace.activeSpaceDidChangeNotification`，用 selector
  形式注册以避免 Swift 6 下把 self 捕获进 @Sendable 闭包。判据是主屏
  `visibleFrame.maxY ≈ frame.maxY` **且** `visibleFrame.height ≈ frame.height`
  （全屏空间里菜单栏与 Dock 同时消失），不依赖屏幕录制权限。
  **默认从 true 改为 false（opt-in）**：系统若同时开了「自动隐藏菜单栏 + 自动隐藏 Dock」
  会被误判，默认开启会让升级用户看不到 widget，与 autoClose 的 opt-in 原则一致。
- **托盘动画**：`NSStatusBarButton.layer` 挂 `CABasicAnimation`（opacity 1 → 0.45，
  0.9s，autoreverses，repeat ∞），条件是 `animateTray && rings 中存在 .running`。
  条件消失 / 撤掉状态项时移除动画并把 opacity 复位为 1；顺带修掉
  `rightClickMonitor` 在 `applyEnabled(false)` 里没移除导致的累积。
  `$animateTray` 的 sink 直接使用订阅收到的新值，不回读属性 —— 否则会重演第七轮
  Focus Sounds「滞后一拍」的 `@Published` willSet 时序问题。
- **小组件效果**：`widgetGlass` 是唯一接线点。Liquid Glass = `.hudWindow` + `.active`
  + 标定 tint 0.39；Frozen Blur = 同材质 + `.inactive`（材质定格）+ tint 0.46
  （`frozenGlassTintBoost = 0.07`）。`VisualEffectBlur.frozen` 默认 false，全屏提醒的
  `.underWindowBackground` + 纵向蒙版不受影响。响应式靠 `WidgetScaleRoot` 已有的
  `@ObservedObject AppSettings`：设置一改整棵 widget 视图树重算，`widgetGlass`
  带着新 frozen 值重建，`updateNSView` 随即改材质状态。

**本轮边界**：`syncWithReminders` 当时刻意未接 —— EventKit 需要 Info.plist
usage description 与 TCC 授权弹窗，且会写入用户真实提醒事项。已在第十轮补齐，
见 §10。另外三个开关的运行时手感（全屏判定 / 托盘呼吸 / Frozen Blur 材质差异）
只做了编译与静态核对，未在本机切换全屏 / 逐帧实测。

验证：`xcodebuild ... build` → **BUILD SUCCEEDED**，无新增 warning/error（仅既有的
两处 Swift 6 `#SendableClosureCaptures` 与 AppIntents metadata 警告）。

---

## 10. EventKit / Apple 提醒事项同步（第十轮）

设置页 "Sync with Apple Reminders" 由摆设开关变成真实功能：把 Anchor 里**已提交**的
计时镜像成 `EKReminder`，借 iCloud 出现在 Apple Watch / iPhone / iPad。

**工程配置**：`GENERATE_INFOPLIST_FILE = YES` 的 Xcode 27 工程不需要手写
Info.plist / entitlements 文件，改 build settings 即可：

| 键 | 值 | 作用 |
|---|---|---|
| `ENABLE_RESOURCE_ACCESS_CALENDARS` | `YES` | 沙盒下注入 `com.apple.security.personal-information.calendars` |
| `INFOPLIST_KEY_NSRemindersFullAccessUsageDescription` | 用途说明 | TCC 弹窗文案 |
| `INFOPLIST_KEY_NSRemindersUsageDescription` | 用途说明 | 兼容旧版 / 部分系统路径 |

部署目标 macOS 27.2，直接用 `requestFullAccessToReminders()`，不做旧
`requestAccess(to: .reminder)` 回退。`.writeOnly` 授权读不到已有条目、无法去重，
明确拒绝同步并提示需要「完全访问」，而不是硬写产生重复项。

**授权时机**：TCC 弹窗只在用户**主动把开关从关拨到开**时出现。`start()` 里用
`didReceiveInitialValue` 区分订阅的初始值和后续变更：开机时开关已开只做静默对账，
计时变更也永远静默，避免刚启动就跳系统权限框。`notDetermined` 且不允许弹窗时
只显示「再拨一次开关以授权」的状态文案。快速「开→关」会取消 debounce、清空
`pending` 与 `pendingAllowsPrompt`，不留残留请求。

**对账语义**（`RemindersSyncService.perform`）：

- **单向镜像**：只写系统，系统端手动改动不回写 Anchor，避免双向冲突。
- **草稿不同步**：desired 只取 `submitted.contains(id)` 的 active 项；点「+」
  拉出来的胶囊还在编辑，不该在系统提醒事项里留垃圾。
- **去重真相源是 `EKReminder.notes` 里的 `anchor://timer/<uuid>`**；
  `UserDefaults` 的 `[uuid: calendarItemIdentifier]` 只是快速路径。只在有
  「新建」或「待清理」时全量反查 notes 兜底，清缓存 / 重装也不会重复创建；
  只改标题 / 时长走 identifier 快速路径，不扫全库。
- **到期完成**标记 `isCompleted = true`（手表上显示已完成而非凭空消失）；
  **用户主动删除**的计时从系统移除；**关闭开关不删除**已创建条目，不破坏
  用户可能编辑过的数据，重新打开靠 notes 反查自动接上。
- `dueDateComponents` 用公历 `[年月日时分秒]` 并显式写 `calendar` / `timeZone`，
  同时挂一条 `EKAlarm(absoluteDate: fireDate)`；`apply` 前清掉旧 alarm，
  避免拉伸改时长后残留多条到点提醒。

**写放大控制**：`TimerManager.persist()` 是所有变更的必经路径，拉伸手柄每跨
1 分钟都会 persist，所以服务内部做 600ms debounce；`needsUpdate` 只有在标题、
完成态、`dueDateComponents` 丢失、或单个 alarm 的 `absoluteDate` 与 `fireDate`
相差超过 1s 时才写回，避免全量重写 alarm 触发多余 iCloud 同步。所有 save/remove
都 `commit: false`，最后 `commit()` 一次。

**数据传递**：`TimerManager.snapshot()` 返回 `ReminderSnapshot` 值类型快照，
服务不回读 `@Published` 属性 —— 第七轮修 Focus Sounds 时实测过，订阅回调落在
`willSet` 阶段回读会拿到旧数组。设置页用 `@ObservedObject` 订阅
`statusMessage` 展示授权 / 同步结果（5 条新本地化文案，xcstrings 105 → 110 条）。

**可验证 / 不可验证**：`xcodebuild` 编译、`plutil -p` 生成的 Info.plist、
ad-hoc 签名产物里的 entitlement 都可静态 / 构建验证；运行时 TCC 弹窗、
真实 `EKEventStore` 写入与 iCloud 端同步必须在本机打开设置页拨动开关实测，
本轮未做。`fetchReminders(matching:predicate:completion:)` 是 ObjC callback API
（返回值是 `id`，不是 async 桥接），用 `withCheckedContinuation` 包装。

---

## 11. 发布身份配置（第十轮附带）

Xcode 模板留下的占位身份已按正式发布信息填好（截图里 App Category = None、
Display Name 为空、Bundle Identifier = `devplaceholder.DRXEIZRV.AnchorApple`）：

| 项 | 原值 | 现值 |
|---|---|---|
| Bundle Identifier | `devplaceholder.$(PROJECT_UNIQUE_VALUE:identifier).$(PRODUCT_NAME:rfc1034identifier)` | `com.virtheart.anchor` |
| Display Name | 空 | `Anchor` |
| App Category | `None` | `public.app-category.productivity`（效率） |
| Version / Build | `1.0` / `1` | 保持不变 |

- 分类选 **Productivity**：Anchor 是桌面计时 / 提醒 / 专注工具，比 Utilities
  更贴近对标 Deskminder 的定位；若要改只需替换
  `INFOPLIST_KEY_LSApplicationCategoryType` 一个值。
- 保持 `PRODUCT_NAME = $(TARGET_NAME)` 不变，因此 `.app` 文件名、可执行名、
  `CFBundleName` 和进程名仍是 `AnchorApple`；用户在 Finder / Dock / 菜单栏
  看到的是 `CFBundleDisplayName = Anchor`。若要把内部名也统一成 Anchor，
  需同时改 target 的 `product` 路径与产物引用，本轮未动。
- `Logger(subsystem:)` 两处硬编码的旧占位 bundle id 一并改为
  `com.virtheart.anchor`，让统一日志子系统与正式 bundle id 对齐；
  两条 `NSReminders...UsageDescription` 文案里的 "AnchorApple" 改为 "Anchor"。
- `AnchorApple.remindersSync.mapping` 这个 UserDefaults **键名**保留不动，
  不改数据键，避免无关迁移。

**改 Bundle ID 的必然后果**（需用户知悉，未做自动迁移）：macOS 按 bundle id
隔离 `UserDefaults` 域和沙盒容器，换 id 会被系统视为另一个 App —— 原有设置
（含 `syncWithReminders`）、快捷键绑定、`Application Support/AnchorApple` 里的
计时数据，以及已授予的「提醒事项」TCC 授权都不会自动带过来，首次运行需重新
授权。EventKit 侧靠 `notes` 反查可以自动接上系统里已存在的提醒条目，
但 Anchor 本地计时数据若要保留，需要单独做一次旧容器 → 新容器的迁移。

验证：`xcodebuild ... build` → **BUILD SUCCEEDED**；生成 Info.plist 实测
`CFBundleIdentifier = com.virtheart.anchor`、`CFBundleDisplayName = Anchor`、
`LSApplicationCategoryType = public.app-category.productivity`；ad-hoc 签名产物
仍带 `com.apple.security.app-sandbox` 与
`com.apple.security.personal-information.calendars`。

---

## 12. 默认标题、全屏外观与提醒排队（第十二轮）

### 12.1 去掉写进数据的预设标题

点「+」创建草稿、回车提交时，空标题以前会被写成 `L("New Reminder")` /
`L("New Task")`。问题有三层：中文界面里固化成「新建提醒」；切换语言后这个字符串
不会跟着变；它还会顺着通知正文、系统「提醒事项」标题、全屏提醒一路带出去。

现在 `TimerManager.create()` / `submit()` 保持 `title` 为空，只在展示层用
`TimerReminder.displayTitle` 回退到本地化的模式名（`Task` / `Reminder`）：
widget 胶囊、只读完整文本、圆环 tooltip、菜单栏 tooltip、历史列表、系统通知正文、
全屏提醒、EventKit 的 `EKReminder.title` 全部走这一个入口。
`hasLegacyPlaceholderTitle` 负责把旧数据里写死的中英预设标题在进编辑态时清掉。

顺带补了两条缺失的本地化：`Task...` / `Reminder...` 输入框占位文案。
它们以前是硬编码 `String`，走 SwiftUI 的 `StringProtocol` 构造器，**不会**查
`LocalizedStringKey`，所以中文界面里一直显示英文。

### 12.2 全屏提醒外观

`AppSettings.fullScreenAppearance: FullScreenAppearance`（auto / dark / light），
默认 **dark**。设置页 Notifications 页底部新增「Full Screen Appearance」三段选择器。

- 固定外观必须落在 `NSWindow.appearance` 上：`NSVisualEffectView` 的材质按
  `effectiveAppearance` 渲染，只改 SwiftUI 文字颜色不会让虚化层变深或变浅。
- `auto` 传 `nil` 让窗口继承系统外观，并用 `NSApp.effectiveAppearance` 解析
  `isDark`；固定值直接返回。
- 浅色下前景色改成黑色（`foreground = .black`），底部压暗层换成**白色提亮**，
  badge / 标题 / 两个按钮的填充与描边统一用 `ink` 计算，避免灰白渐变上白字发糊。
- 深色仍是白字 + 黑色压暗，行为不变。

### 12.3 渐变色高斯模糊 + 加深

`reminderDimBottom` 0.16 → 0.22（模糊会把浓度摊薄，略加深一档补偿）；
新增 `reminderDimBlur = 60`，渐变压暗层 `.padding(-radius * 2)` 外扩后
`.blur(radius:)`。负 padding 是为了让屏幕边缘不出现「模糊到透明」的缺口。

刻意**没有**给 `VisualEffectBlur` 加 SwiftUI `.blur`：`behindWindow` 材质一旦被
丢进离屏合成就取不到后方内容，会退化成死灰（第一版玻璃偏白的同一个坑）。
高斯模糊只作用于「负责对比度的那层渐变」，桌面虚化仍由 `NSVisualEffectView` 负责。

### 12.4 多个提醒排队，不互相顶掉

以前 `ScreenNotificationPresenter.present()` 第一行就是 `dismiss()`：多个计时同时
到点时，后一条直接把前一条替换掉，用户关掉最后一条，前面的提醒就彻底忘了。

现在 presenter 维护 `queue: [Entry]`：

- 已有窗口在展示 → 新提醒入队（同一 `timer.id` 去重），不动当前内容；
- Close / Esc / Snooze / 自动关闭 → 0.22s 淡出后 `showNextIfNeeded()` 展示下一条；
- `Entry` 把 `timer` 和它自己的 `onSnooze` 一起排队，避免取出下一条时用错回调
  （把 A 的 snooze 延后成 B）；
- completionHandler 里用 `ScreenNotificationPresenter.shared` 而不是捕获 `self`，
  避开 Swift 6 逃逸闭包捕获 `@MainActor` self 的警告。

**边界**：队列目前没有 UI 提示「还有 N 条待处理」，也不支持一次全部关闭；
一直不关当前这条，后面的会一直等着（这是「不丢」的代价）。

验证：`xcodebuild ... build` → **BUILD SUCCEEDED**，无新增 warning（仅既有两条
`#SendableClosureCaptures` 与 AppIntents metadata）。xcstrings 110 → 117 条，
JSON 合法。排队与浅色前景只做了编译与静态核对，未在本机造多条同时到点实测。

---

## 13. P0 / P1 收口（第十三轮）

### 13.1 全局快捷键完全不触发（P0）

`GlobalHotKeyManager.register()` 把回调写进实例字典 `actions`，但 Carbon 事件回调
（C 函数指针）只能查静态表 `sharedActions`，而后者全库从未被赋值 —— 所有热键按下
都静默无反应，菜单栏模式的「快捷键唤出」实际失效。

修法：`register` / `unregister` 直接维护 `Self.sharedActions`，删掉死存储 `actions`。
同时把热键体系扩到完整设置页：

| id | 目标 | 默认 |
|---|---|---|
| 1 | Open Widget | ⌥⌘A |
| 2 | Cancel Last Reminder | 未设置 |
| 3–6 | 4 条 Fast Shortcuts（5 / 10 / 15 / 25 分钟） | 未设置 |

`FastShortcut`（id + minutes + binding）以 JSON 存 `UserDefaults`；
`HotKeyTarget` 增加 `cancelLastReminder` / `fast1...fast4`，
`ShortcutRecorder` 按 target 读写对应字段。设置页 5 个原本空的
`Button("Record Shortcut") { }` 全部换成真实的 `hotKeyButton`。

### 13.2 品牌名（P0）

系统通知标题从 `L("DeskMinder Timer")` 改为 `L("Anchor")`，
`categoryIdentifier` 从 `DESKMINDER_REMINDER` 改为 `ANCHOR_REMINDER`。
`DeskMinder` 现在只出现在「对标来源」注释里，不再出现在用户可见文案。

### 13.3 会员体系占位（P0）

真实账号 / 支付后端未上线，**不再做本地假解锁**：

- `MembershipPlan` 四档：按月 ¥5.9 / 按年 ¥19.9 / 永久基础 ¥29.9 /
  永久高级 ¥59.9，各带标题、副标题、角标。
- `ProPaywallView` 改为 2×2 套餐卡 + 「Continue on the Web」，
  打开 `https://anchor.virtheart.com`；文案明确写「账号登录与应用内购买即将上线，
  目前可先在网站上开通」。
- 只有 `#if DEBUG` 构建才显示「Unlock locally (debug)」，Release 不出现假解锁。
- `AppLinks` 统一放网站与支持邮箱，About 页的 Website / App Review / Contact us
  三个空按钮全部接上（Review 暂跳网站，等 App Store ID 再换）。

### 13.4 暂停（P1）

数据结构早有 `paused` / `pausedRemaining`，但没有任何入口。现在：

- 点圆环 = 暂停 / 继续；悬停右上角 × 仍然只删除。
- `togglePause`：暂停冻结 `pausedRemaining` 并撤掉系统通知；继续时用冻结值
  重算 `fireDate`，不是接着旧的绝对时间跑。
- 圆环暂停态描边变淡、中间显示 pause 图标。
- `rings` 改按 `remaining(at:)` 排序（暂停久了 `fireDate` 已过期，按它排会霸占第一位）；
  `nextTimer` 只取 `.running`，菜单栏不再把暂停项算成「即将到点」。

### 13.5 其余 P1

- **lastMessage 有 UI 了**：widget 容器底部显示 2.6s 的胶囊提示，
  免费额度用尽 / 完成提示不再只赋值没人看。
- **历史可清空 + 上限**：History 页垃圾桶按钮 + 确认框；`persist()` 裁剪到最近 500 条。
- **搜索用 `displayTitle`**：空标题条目显示的是模式名，现在中英文都能搜到。
- **四张音效卡终于不同**：`binaural` / `relaxBeat` 共用 `Funky.m4a`，
  用 `AVAudioPlayer.rate`（0.72 / 0.88）区分，重播间隔按速率同步缩放。
- **队列提示**：presenter 改 `ObservableObject`，`pendingCount` 驱动全屏底部
  「还有 N 条待处理」+「全部关闭」（`dismissAll`）。
- **Snooze 菜单**：5 / 10 / 15 分钟，按钮视觉抽成 `NotificationButtonLabel` 给 Menu 复用。
- **Sync Now**：设置页同步行加按钮，跳过 600ms 去抖立即对账一次，
  仍然只在用户主动点击时允许 TCC 弹窗。

验证：`xcodebuild ... build` → **BUILD SUCCEEDED**，仅剩既有
`TimerManager` 捕获警告与 AppIntents metadata。xcstrings 117 → 143 条。
快捷键实际触发、暂停手感、Snooze 菜单、队列提示均未在本机实测。

---

## 14. 多屏提醒策略 + P2/P3 收口（第十四轮）

### 14.1 全屏提醒铺哪块屏

`AppSettings.screenTarget: ScreenTarget`，设置页 Notifications 页「Show On」：

| 值 | 行为 |
|---|---|
| `allScreens`（默认） | `NSScreen.screens` 每块屏都铺完整提醒 |
| `activeScreen` | `NSScreen.main`（当前接收键盘事件的活动屏） |
| `screenUnderMouse` | `NSEvent.mouseLocation` 命中的屏，取不到再回退主屏 |

以前副屏只铺一层虚化、不放内容，多屏用户容易漏看；现在**每块屏都渲染完整
`ScreenNotificationView`**，任意一块屏点 Close / Esc 都会关闭全部窗口。
`ScreenNotificationPresenter.targetScreens(for:)` 是唯一的选屏入口。

### 14.2 P2 一致性与死代码

- **本地化源语言统一**：`Localizable.xcstrings` 的 `sourceLanguage` 与
  `project.xcproj` 的 `localizations.development` 都改回 `en`，
  `supported` 加回 `zh-Hans`。之前是「源语言 zh-Hans + 只支持 en」的自相矛盾配置。
- **`audioHapticsEnabled`**：get 从 `playDragSound || hapticFeedback` 改成 `&&`。
  单独关掉声音后，总开关应显示为关，而不是「显示开、实际只响一半」。
- **删死代码**：`WidgetBridge.openSettings` / `openHistory` 两个属性与
  `AnchorApp` 里对应的赋值（全库无调用点）。
- **`HotKeyBinding.keyName` 重写**：旧实现把 keyCode 49-57 当数字键（49 实际是空格），
  真正的数字键 18-29 反而显示 `Key N`。改成完整的 keyCode → 名称字典，
  覆盖字母 / 数字 / 标点 / 方向键 / F1-F15。
- **调试环境变量**：`ANCHOR_WIDGET_TOPLEFT` 用 `#if DEBUG` 包裹，Release 不再生效。
- **Swift 6 捕获警告清零**：`TimerManager` 的 ticker 闭包改走
  `TimerManager.shared.tick()` 不捕获 self；`WidgetWindowController` 的失焦观察
  把 `[weak self]` 放进 `Task` 捕获列表。两条 `#SendableClosureCaptures` 消失。

### 14.3 P3 优化

- **tick 降频**：0.25s 轮询仍保留（及时触发完成），但 `now` 只在秒变化时发布，
  widget 视图树从每秒 4 次重算降到 1 次。
- **dismiss 连点冷却**：0.25s 内重复 `dismiss()` 只认一次，避免连点 Close 时
  把队列里的下一条也跳过去；`dismissAll` 会绕过冷却。
- **同步状态更诚实**：`perform` 里任何 save / complete / remove / commit 失败
  都会置 `hadError`，末尾改显示「无法同步」而不是「Synced N」。
- **PlusButton 辅助标签**：跟随 `defaultCreationType` 显示 New Task / New Reminder，
  不再固定 New Reminder。

**未做 / 待确认**：没有新增测试 target 与 CI（xcodeproj 是 Xcode 27 新格式，
手改 target 风险高）；`DEVELOPMENT_TEAM = 8B2KFNZMZG` 是否拥有
`com.virtheart.anchor` 这个 App ID 需要账号侧确认；免费额度仍按 `active.count`
（含草稿）计算。

验证：`xcodebuild ... build` → **BUILD SUCCEEDED**，**零 Swift 编译警告**
（只剩 AppIntents metadata）。xcstrings 143 → 148 条，`sourceLanguage = en`。
多屏三种策略、秒级 tick、dismiss 冷却均未在多显示器环境实测。

---

## 15. 设置界面按 macOS 27 风格改版（第十六轮）

第十五轮是自绘卡片（SettingsCard / SettingsRow / SettingsSwitch），只做到「像」。
本轮全部换成原生组件，把「像」变成「就是」：窗口结构、侧栏、分组卡片、行、
开关、弹出菜单、前进后退都交给系统，自绘替代品删净。

### 15.1 取证：真实系统设置的规格

来源：用户提供的两张 1480x1296 参考图 + 本机「系统设置」的实时 AX / 窗口几何。
真实系统设置窗口 = **740x648pt**，正好是参考图的 1/2，所以参考图像素值 /2 即 pt。

| 项 | 值 | 取证方式 |
|---|---|---|
| 窗口 | 740x648pt | CGWindowList |
| 侧栏宽 | 231.5pt | AX「分离器」值 |
| 侧栏图标格 | 20x20pt，圆角 6 | 像素 |
| 侧栏行距 | 31.5pt（同组）/ 45.5pt（跨组） | 像素 |
| 卡片底色 / 详情底色 | #f7f7f7 / #ffffff，无描边 | 像素 |
| 卡片左右内缩 / 圆角 | 20pt / 10pt | 像素 |
| 卡片间距 / 带标题的段间距 | 10pt / 56pt | 像素 |
| 行高 / 分隔线 | 38pt / #ebebeb 1pt，左右缩进 10pt | 像素 |
| 选中胶囊 | #0070f5（系统蓝，不自绘） | 像素（转 sRGB 后取色） |
| 弹出菜单高 | 20pt → `.controlSize(.small)` | 像素 |

AX 结构：`SidebarNavigationSplitView` → 列表 + 搜索文本栏 + `分离器 231.5` +
详情滚动区（`标题` 与 `container` 平级）。说明 Apple 自己也是原生侧栏 + 分组列表。

### 15.2 换成了什么

- 窗口：`NavigationSplitView`，用 `contentViewController = NSHostingController(...)`
  —— 之前是 NSGlassEffectView + NSHostingView，SwiftUI 工具栏落不成真 NSToolbar。
- 侧栏：`List(selection:)` + `.searchable(placement: .sidebar)` +
  `.toolbar(removing: .sidebarToggle)`；选中胶囊、行高、滚动条、强调色全交给系统。
- 详情：`Form { Section } .formStyle(.grouped)` —— 卡片底色、圆角、分隔线缩进、
  section 标题与 footer 都由系统画。
- 行：`LabeledContent` / `Toggle` / `Picker(.segmented)` / `Picker(.menu)`。
- 工具栏：`ToolbarItemGroup(placement: .navigation)` 放返回/前进，`.navigationTitle`
  驱动窗口标题；导航历史是真栈，前后按钮按栈可用性启用。
- 文件拆分：`SettingsTab` / `SettingsSidebar` / `SettingsRootView` / 6 个 Pane /
  `AppGlyph` / `ProPaywallView`。
- 删除：`SettingsCard` / `SettingsRow` / `SettingsDivider` / `SettingsMetrics` /
  `MutedLabel` / `RowHint` / `SettingsSwitch` / `SettingsCheckbox` / `LabelledSlider`。
- `DMDesign` 设置段只留 `settingsSize 740x648`、`settingsSidebarWidth 231.5`、
  `settingsCardRadius 10`（仅 Focus 页四张自绘音效卡需要）；
  行高 / 间距 / 底色不再落第二份。

### 15.3 实机对拍查出的两个真问题

1. **侧栏列宽被静默忽略**：`navigationSplitViewColumnWidth` 写在 `.searchable` /
   `.toolbar(removing:)` 之前时不吃，实测侧栏只有 143.5pt（AX 分离器值）。
   逐档剥修饰器的探针确认：链上它之后再叠任一修饰器就失效。
   → 把它放到修饰器链**最后**。修后像素边界 463px = 231.5pt，与参考图一致。
2. **声音开关退化成复选框**：`LabeledContent` 内容位里的 `Toggle` 默认不是开关
   （AX 报「复选框」）。→ 显式 `.toggleStyle(.switch)`。

### 15.4 已接受的差异（不修）

- `Form` 自带 8pt 顶部内缩，卡片顶边 71.5pt vs 系统设置 64pt。属于平台间距，
  不写负偏移硬掰。
- `LabeledContent` + small Picker 的行比系统设置高约 2pt。

### 15.5 验证

- `xcodebuild` → BUILD SUCCEEDED，零 Swift 警告。
- 实机截图（`screencapture -x -o -l<windowID>`，转 sRGB 后取色）：详情 #ffffff、
  卡片 #f7f7f7、选中 #0070f5 —— 与参考图同一组值；侧栏 231.5pt 逐像素对齐。
  六个页面全部走查：General / Widget / Notifications / Focus / Shortcuts / About。
- 取色必须先把截图转到 sRGB：screencapture 带显示器 ICC，参考图是 sRGB，
  未转换时同一块蓝会读成 #2f6eed，转完才是 #0070f5。
- 深色未截图：需要改系统外观，本轮没动。自绘色只剩品牌色与
  `DMDesign.widgetFill`（widget 本体就是固定深色），其余全走 `.primary` /
  `.tint` / 系统材质，随外观切换。
- 遗留（行为问题，不属样式，本轮未改）：`AnchorApp` 的 `Settings { EmptyView() }`
  占位会让 ⌘, 打开一个空白「Anchor设置」窗口，与菜单栏入口的真设置窗口并存。
