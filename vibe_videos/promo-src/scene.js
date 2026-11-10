/* Anchor 30s promo — deterministic scene. window.renderAt(t) paints the frame at time t (s). */
'use strict';
const $ = (id) => document.getElementById(id);
const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x));
const lerp = (a, b, t) => a + (b - a) * t;
const prog = (t, a, b) => clamp((t - a) / (b - a));
const eIO = (x) => (x < 0.5 ? 4 * x * x * x : 1 - Math.pow(-2 * x + 2, 3) / 2);
const eOut = (x) => 1 - Math.pow(1 - x, 3);
const eIn = (x) => x * x * x;
const eSine = (x) => -(Math.cos(Math.PI * x) - 1) / 2;
const eBack = (x, s = 1.7) => 1 + (s + 1) * Math.pow(x - 1, 3) + s * Math.pow(x - 1, 2);
function bezier(x1, y1, x2, y2) {
  const cx = 3 * x1, bx = 3 * (x2 - x1) - cx, ax = 1 - cx - bx;
  const cy = 3 * y1, by = 3 * (y2 - y1) - cy, ay = 1 - cy - by;
  const sx = (t) => ((ax * t + bx) * t + cx) * t, sy = (t) => ((ay * t + by) * t + cy) * t;
  return (x) => {
    if (x <= 0) return 0; if (x >= 1) return 1;
    let lo = 0, hi = 1, t = x;
    for (let i = 0; i < 40; i++) { if (sx(t) < x) lo = t; else hi = t; t = (lo + hi) / 2; }
    return sy(t);
  };
}
// curves measured in DESIGN_SPEC.md
const expandCurve = bezier(0.34, 1.62, 0.64, 1);   // 「+」展开 0.40s
const closeCurve = bezier(0.25, 1.15, 0.35, 1);    // 关闭/提交 0.52s
const arcCurve = bezier(0.30, 0.12, 0.55, 1);      // 圆环上凸让位 0.28s
function spring(t, response = 0.32, damping = 0.78) {
  if (t <= 0) return 0;
  const w = (2 * Math.PI) / response, z = damping, wd = w * Math.sqrt(1 - z * z);
  return 1 - Math.exp(-z * w * t) * (Math.cos(wd * t) + ((z * w) / wd) * Math.sin(wd * t));
}

/* ------------------------------------------------------------------ timeline */
const T = {
  hookOut: 2.7, click1: 5.55, expand: 5.6, grab: 6.9, dragA: 6.95, dragB: 8.85, release: 9.1,
  typeStart: 9.75, typeStep: 0.19, toggle: 11.4, submit: 12.4,
  key1: 14.4, ring5: 14.75, key2: 15.4, ring15: 15.75, tipIn: 16.2, tipOut: 16.95,
  fullText: 17.05, focusIn: 17.35, focusOut: 20.1, ff: 20.3, ffEnd: 21.15, reminder: 21.2, close: 23.95,
  feat: 24.25, end: 27.55, total: 30,
};
const TITLE = '写新视频脚本';
const DRAG_DX = 166;          // pt → 25 min (minutes = 1 + round(dx / 6.8))
const WS = 1.27;              // world px per pt
const WX = 960, WY = 130;     // widget row centre in world px
const BASE_MIN = 30;          // desktop clock 14:30

/* ------------------------------------------------------------------ measure */
const mcache = new Map();
function mw(text, size, weight = 400) {
  const k = text + '|' + size + '|' + weight;
  if (!mcache.has(k)) {
    const m = $('measure'); m.style.fontSize = size + 'px'; m.style.fontWeight = weight; m.textContent = text;
    mcache.set(k, m.getBoundingClientRect().width);
  }
  return mcache.get(k);
}

/* ------------------------------------------------------------------ widget model */
const dragDX = (t) => (t < T.dragA ? 0 : DRAG_DX * eSine(prog(t, T.dragA, T.dragB)));
const dragMin = (t) => clamp(1 + Math.round(dragDX(t) / 6.8), 1, 99);
const minutesAt = (t) => (t < T.release ? dragMin(t) : 25);
const hhmm = (m) => { const tot = 14 * 60 + m; return `${Math.floor(tot / 60)}:${String(tot % 60).padStart(2, '0')}`; };

function draftE(t) {
  if (t < T.expand) return 0;
  if (t < T.submit) return expandCurve(prog(t, T.expand, T.expand + 0.4));
  return 1 - closeCurve(prog(t, T.submit, T.submit + 0.52));
}
const editing = (t) => (t < T.release ? 0 : eOut(prog(t, T.release, T.release + 0.18)));
function typedCount(t) { return clamp(Math.floor((t - T.typeStart) / T.typeStep) + 1, 0, TITLE.length); }
const tbWidth = (m) => 8 + 17 + 6 + mw(`${m} 分钟`, 11.5) + 10;
function fieldWidth(t) {
  const n = typedCount(t);
  const w0 = n === 0 ? mw('提醒…', 12.5) : mw(TITLE.slice(0, n), 12.5);
  if (n === 0 || n === TITLE.length) return Math.max(w0, mw('提醒…', 12.5)) + 3;
  const wPrev = n === 1 ? mw('提醒…', 12.5) : mw(TITLE.slice(0, n - 1), 12.5);
  const f = eOut(clamp(((t - T.typeStart) % T.typeStep) / 0.08));
  return Math.max(lerp(wPrev, w0, f), mw('提醒…', 12.5)) + 3;
}
const editWidth = (t) => 6 + tbWidth(25) + 10 + fieldWidth(t) + 10 + 24 + 6;
function draftWidth(t) {
  if (t < T.grab) return 140;
  if (t < T.release) return 140 + 0.48 * dragDX(t);
  const wRel = 140 + 0.48 * dragDX(T.release);
  return editWidth(t) + (wRel - editWidth(T.release)) * (1 - spring(t - T.release, 0.32, 0.78));
}
const pinchAt = (t) => (t >= T.grab && t < T.release ? Math.min(0.31, dragDX(t) / 1100) : 0);

const ffP = (t) => prog(t, T.ff, T.ffEnd);
const RINGS = [
  { id: 'A', m: 25, ins: T.submit, order: 2 },
  { id: 'B', m: 5, ins: T.ring5, order: 0 },
  { id: 'C', m: 15, ins: T.ring15, order: 1 },
].map((r) => ({ ...r, fire: T.ff + (T.ffEnd - T.ff) * (r.m / 25) }));
const ringAppear = (r, t) => (t < r.ins ? 0 : expandCurve(prog(t, r.ins, r.ins + 0.42)));
const ringVanish = (r, t) => 1 - eIO(prog(t, r.fire, r.fire + 0.3));
function ringLift(r, t) {
  let lift = 0;
  for (const o of RINGS) if (o.ins > r.ins) { const u = arcCurve(prog(t, o.ins, o.ins + 0.28)); lift += 3.2 * 4 * u * (1 - u); }
  return lift;
}
const roF = (t) => (t < T.fullText ? 0 : expandCurve(prog(t, T.fullText, T.fullText + 0.4))) * ringVanish(RINGS[0], t);

function layout(t) {
  const e = draftE(t), ce = clamp(e);
  const btn = { w: lerp(42, 40, ce), h: lerp(36, 34, ce), r: lerp(16, 13, ce), rot: 45 * ce };
  const rings = RINGS.filter((r) => t >= r.ins).sort((a, b) => a.order - b.order).map((r) => ({ r, f: ringAppear(r, t) * ringVanish(r, t) }));
  let dW = 0, dLead = 0, dRender = 0;
  if (e > 0.0001 || (t >= T.expand && t < T.submit)) {
    const base = draftWidth(t);
    if (t < T.submit) { dW = base * e; dRender = dW; } else { const k = Math.pow(Math.max(0, e), 3); dW = base * k; dRender = dW; }
    dLead = 11.5 * ce;
  }
  const rf = roF(t);
  let total = btn.w;
  for (const it of rings) total += (11.5 + 34) * it.f;
  total += dLead + dW + (rf > 0 ? (11.5 + 190) * rf : 0);
  let x = -total / 2;
  btn.x = x; x += btn.w;
  for (const it of rings) { x += 11.5 * it.f; it.x = x + (34 * it.f) / 2; x += 34 * it.f; }
  const draft = { x: x + dLead, w: dRender, e, base: draftWidth(t) }; x += dLead + dW;
  const ro = { x: x + 11.5 * rf, f: rf };
  return { btn, rings, draft, ro };
}

/* ------------------------------------------------------------------ camera */
const CAM = [ // t, cx, cy, z, easing to next
  [0, 960, 540, 1.08, 'h'], [2.75, 960, 540, 1.08, 'io'], [3.9, 960, 540, 1.0, 'h'], [4.05, 960, 540, 1.0, 'io'],
  [5.15, 960, 130, 2.15, 'lin'], [16.95, 960, 130, 2.3, 'io'], [17.7, 960, 130, 1.8, 'lin'], [20.25, 960, 130, 1.84, 'io'],
  [21.1, 960, 540, 1.0, 'lin'], [24.4, 960, 540, 1.04, 'h'], [30, 960, 540, 1.04, 'h'],
];
function camera(t) {
  let i = 0; while (i < CAM.length - 2 && t >= CAM[i + 1][0]) i++;
  const a = CAM[i], b = CAM[i + 1];
  let p = prog(t, a[0], b[0]);
  p = a[4] === 'io' ? eIO(p) : a[4] === 'h' ? 0 : p;
  if (a[4] === 'h') return clampCam(a[1], a[2], a[3]);
  return clampCam(lerp(a[1], b[1], p), lerp(a[2], b[2], p), lerp(a[3], b[3], p));
}
function clampCam(cx, cy, z) {
  const hx = 960 / z, hy = 540 / z;
  return { cx: clamp(cx, hx, 1920 - hx), cy: clamp(cy, hy, 1080 - hy), z };
}
const project = (wx, wy, c) => [(wx - c.cx) * c.z + 960, (wy - c.cy) * c.z + 540];
const ptToScreen = (x, y, c) => project(WX + x * WS, WY + y * WS, c);

/* ------------------------------------------------------------------ cursor */
const P_btn = (t) => { const L = layout(t); return ptToScreen(L.btn.x + L.btn.w / 2, 0, camera(t)); };
const P_handle = (t) => { const L = layout(t); return ptToScreen(L.draft.x + L.draft.w - 14.25, 0, camera(t)); };
const P_icon = (t) => { const L = layout(t); return ptToScreen(L.draft.x + 6 + 8 + 8.5, 0, camera(t)); };
const P_submit = (t) => { const L = layout(t); return ptToScreen(L.draft.x + L.draft.w - 18, 0, camera(t)); };
const P_ringA = (t) => { const L = layout(t); const it = L.rings.find((q) => q.r.id === 'A'); return ptToScreen(it.x, 0, camera(t)); };
let P_close = [880, 640];
const add = (p, dx, dy) => [p[0] + dx, p[1] + dy];
let CUR = [];
function buildCursor() {
  const k = [];
  const push = (t, fn, follow = false) => { const prev = k[k.length - 1]; k.push({ t, pos: fn ? fn(t) : prev.pos, fn, follow }); };
  push(4.65, () => [1500, 820]);
  push(5.42, P_btn);
  push(5.95);
  push(6.68, P_handle);
  push(6.9);
  push(T.release, P_handle, true);
  push(9.3);
  push(9.9, () => add(k[k.length - 1].pos, 46, 78));
  push(10.85);
  push(11.3, P_icon);
  push(11.62);
  push(12.25, P_submit);
  push(12.6);
  push(13.3, () => add(k[k.length - 1].pos, 70, 120));
  push(15.75, () => add(P_ringA(16.2), 150, 170));
  push(16.2, P_ringA);
  push(17.0);
  push(22.7, () => [1620, 930]);
  push(23.78, () => P_close);
  push(24.4);
  CUR = k;
}
const CLICKS = [5.55, 6.9, 11.4, 12.4, 23.95];
function cursorAt(t) {
  let i = 0; while (i < CUR.length - 2 && t >= CUR[i + 1].t) i++;
  const a = CUR[i], b = CUR[i + 1];
  let pos;
  if (t <= a.t) pos = a.pos;
  else if (t >= b.t) pos = b.pos;
  else if (b.follow) pos = b.fn(t);
  else { const p = eIO(prog(t, a.t, b.t)); pos = [lerp(a.pos[0], b.pos[0], p), lerp(a.pos[1], b.pos[1], p) - Math.sin(Math.PI * p) * 18 * (Math.hypot(b.pos[0] - a.pos[0], b.pos[1] - a.pos[1]) > 120 ? 1 : 0)]; }
  const vis = Math.max(
    prog(t, 4.65, 4.85) * (1 - prog(t, 12.9, 13.3)),
    prog(t, 15.75, 15.95) * (1 - prog(t, 16.8, 17.0)),
    prog(t, 22.7, 22.9) * (1 - prog(t, 24.1, 24.3)),
  );
  return { pos, vis };
}

/* ------------------------------------------------------------------ static DOM */
const ringEls = {};
function buildRings() {
  for (const r of RINGS) {
    const el = document.createElement('div'); el.className = 'ring';
    el.innerHTML = `<svg viewBox="0 0 34 34"><circle cx="17" cy="17" r="15.5" fill="rgba(14,14,18,.88)"/><circle cx="17" cy="17" r="15.5" fill="none" stroke="rgba(255,255,255,.16)" stroke-width="3"/><circle class="arc" cx="17" cy="17" r="15.5" fill="none" stroke="#fff" stroke-width="3" stroke-linecap="round" transform="rotate(-90 17 17)" stroke-dasharray="97.4 97.4"/></svg><div class="num">${r.m}</div>`;
    $('rings').appendChild(el); ringEls[r.id] = el;
  }
}
function buildHook() {
  const mk = (html, top, cls) => {
    const d = document.createElement('div'); d.className = 'line ' + cls; d.style.top = top + 'px';
    d.innerHTML = [...html].map((c) => (c === '5' || c === '1' ? `<span class="ch grad">${c}</span>` : `<span class="ch">${c === ' ' ? '&nbsp;' : c}</span>`)).join('');
    $('hook').appendChild(d); return [...d.children];
  };
  ['#2347ff', '#6a35ff'].forEach((c, i) => {
    const b = document.createElement('div'); b.className = 'blob hb'; b.style.cssText = `position:absolute;width:900px;height:700px;background:${c};opacity:.22;filter:blur(120px);border-radius:50%`;
    $('hook').appendChild(b);
  });
  HOOK.l1 = mk('说好的 5 分钟，', 372, 'l1');
  HOOK.l2 = mk('怎么又过去了 1 小时？', 528, 'l2');
}
const HOOK = {};
const CAPS = [
  { t0: 3.25, t1: 5.45, kicker: 'ANCHOR', main: '常驻桌面顶部的<span class="grad">极简计时器</span>' },
  { t0: 5.65, t1: 6.9, main: '点一下 <span class="grad">+</span>，立即开始' },
  { t0: 6.95, t1: 9.55, main: '向右一拉，<span class="grad">时长随心</span>', second: '1–99 分钟，每跨一格都有声音与触感反馈' },
  { t0: 9.6, t1: 11.3, main: '写下<span class="grad">要做的事</span>' },
  { t0: 11.32, t1: 12.5, main: '提醒 / 任务，<span class="grad">一键切换</span>' },
  { t0: 12.6, t1: 14.3, main: '提交后，化作一枚<span class="grad">进度圆环</span>' },
  { t0: 14.35, t1: 17.0, main: '全局快捷键，<span class="grad">一键开新计时</span>', second: '多个计时并行，剩余时间一眼看清' },
  { t0: 17.1, t1: 20.2, kicker: 'FOCUS MODE', main: '专注模式，<span class="grad">背景声陪你进入心流</span>', second: '尤其适合注意力不易集中的人' },
  { t0: 21.55, t1: 23.9, main: '到点全屏提醒，<span class="grad">再忙也不会错过</span>' },
];
const capEls = [];
function buildCaptions() {
  for (const c of CAPS) {
    const d = document.createElement('div'); d.className = 'cap';
    d.innerHTML = `${c.kicker ? `<div class="kicker">${c.kicker}</div>` : ''}<div class="main">${c.main}</div>${c.second ? `<div class="second">${c.second}</div>` : ''}`;
    if (c.kicker) d.style.top = '800px';
    $('captions').appendChild(d); capEls.push(d);
  }
}
const ICONS = {
  metro: '<svg width="36" height="36" viewBox="0 0 36 36"><path d="M12 31h12l-3.5-25h-5z" fill="none" stroke="#fff" stroke-width="2.6" stroke-linejoin="round"/><path d="M18 24l7-13" stroke="#fff" stroke-width="2.6" stroke-linecap="round"/><circle cx="23.3" cy="14.2" r="2.4" fill="#fff"/></svg>',
  heart: '<svg width="36" height="36" viewBox="0 0 36 36"><path d="M18 30S5 22.5 5 13.6A6.6 6.6 0 0 1 18 11a6.6 6.6 0 0 1 13 2.6C31 22.5 18 30 18 30z" fill="#fff"/></svg>',
  phones: '<svg width="36" height="36" viewBox="0 0 36 36"><path d="M7 22v-4a11 11 0 0 1 22 0v4" fill="none" stroke="#fff" stroke-width="2.8"/><rect x="5" y="20" width="7" height="11" rx="3" fill="#fff"/><rect x="24" y="20" width="7" height="11" rx="3" fill="#fff"/></svg>',
  wave: '<svg width="36" height="36" viewBox="0 0 36 36"><path d="M5 14c4-4 7 4 13 0s9 4 13 0M5 22c4-4 7 4 13 0s9 4 13 0" fill="none" stroke="#fff" stroke-width="2.8" stroke-linecap="round"/></svg>',
  sync: '<svg width="42" height="42" viewBox="0 0 42 42"><path d="M33 17a12.5 12.5 0 0 0-23-3M9 25a12.5 12.5 0 0 0 23 3" fill="none" stroke="#fff" stroke-width="3.2" stroke-linecap="round"/><path d="M33 8v9h-9M9 34v-9h9" fill="none" stroke="#fff" stroke-width="3.2" stroke-linecap="round" stroke-linejoin="round"/></svg>',
  key: '<svg width="42" height="42" viewBox="0 0 42 42"><rect x="5" y="11" width="32" height="21" rx="5" fill="none" stroke="#fff" stroke-width="3"/><path d="M11 18h2M17 18h2M23 18h2M29 18h2M14 25h14" stroke="#fff" stroke-width="3" stroke-linecap="round"/></svg>',
  hist: '<svg width="42" height="42" viewBox="0 0 42 42"><path d="M8 21a13 13 0 1 0 4-9.4" fill="none" stroke="#fff" stroke-width="3.2" stroke-linecap="round"/><path d="M8 7v6h6" fill="none" stroke="#fff" stroke-width="3.2" stroke-linecap="round" stroke-linejoin="round"/><path d="M21 14v8l5 3" fill="none" stroke="#fff" stroke-width="3.2" stroke-linecap="round"/></svg>',
  glass: '<svg width="42" height="42" viewBox="0 0 42 42"><circle cx="21" cy="21" r="14" fill="none" stroke="#fff" stroke-width="3.2"/><path d="M13 19a8.5 8.5 0 0 1 7-6" fill="none" stroke="#fff" stroke-width="3.2" stroke-linecap="round"/><path d="M7 21h28" stroke="#fff" stroke-opacity=".5" stroke-width="2"/></svg>',
};
function buildFocus() {
  const items = [['滴答', 'metro', '#4f7cff,#7b5cff', 1], ['心跳', 'heart', '#ff5f7a,#ff8a5c'], ['双耳节拍', 'phones', '#2fb8ff,#4f7cff'], ['放松节拍', 'wave', '#25d095,#1aa7a0']];
  $('focus').innerHTML = items.map(([n, ic, g, sel]) => `<div class="fcard${sel ? ' sel' : ''}"><div class="fi" style="background:linear-gradient(135deg,${g})">${ICONS[ic]}</div><div class="fl">${n}</div>${sel ? '<div class="eq"><i></i><i></i><i></i><i></i></div>' : ''}</div>`).join('');
}
function buildFeatures() {
  const items = [
    ['sync', '#3b82ff,#6b5cff', '同步 Apple 提醒事项', '提醒推送到 iPhone、iPad<br>与 Apple Watch'],
    ['key', '#8b5cff,#c058ff', '全局快捷键', '热键随时唤出<br>预设时长一键开始'],
    ['hist', '#1fb6ff,#2f7bff', '完整历史记录', '每一段专注<br>都有迹可循'],
    ['glass', '#25c9a0,#2f8bff', '液态玻璃 · 中英双语', '原生系统质感<br>跟随系统语言'],
  ];
  $('features').innerHTML = `<div class="head"><div class="h1">小而完整，<span class="grad">双端随行</span></div><div class="h2">轻到忘记它的存在，准到不错过任何一分钟</div></div><div class="row">${items.map(([ic, g, t, s]) => `<div class="feat"><div class="fi" style="background:linear-gradient(135deg,${g})">${ICONS[ic]}</div><div class="ft">${t}</div><div class="fs">${s}</div></div>`).join('')}</div>`;
}
function buildDock() {
  const icons = [
    ['#2f9bff,#1c5cff', '<rect x="16" y="20" width="32" height="24" rx="4" fill="#fff" opacity=".95"/><rect x="16" y="16" width="14" height="8" rx="3" fill="#fff" opacity=".95"/>'],
    ['#4fd2ff,#2b7bff', '<circle cx="32" cy="32" r="15" fill="none" stroke="#fff" stroke-width="3.4"/><path d="M17 32h30M32 17c-6 8-6 22 0 30M32 17c6 8 6 22 0 30" fill="none" stroke="#fff" stroke-width="2.6"/>'],
    ['#ffd75e,#ffb020', '<rect x="18" y="16" width="28" height="32" rx="4" fill="#fff"/><path d="M23 26h18M23 32h18M23 38h11" stroke="#d99a10" stroke-width="2.6" stroke-linecap="round"/>'],
    ['#ff5a8a,#ff2d55', '<path d="M27 40V22l16-4v18" fill="none" stroke="#fff" stroke-width="3.4" stroke-linejoin="round"/><circle cx="24" cy="41" r="4.5" fill="#fff"/><circle cx="40" cy="37" r="4.5" fill="#fff"/>'],
    ['#ffffff,#e9e9ee', '<rect x="14" y="14" width="36" height="12" rx="3" fill="#ff3b30"/><text x="32" y="47" text-anchor="middle" font-size="20" font-weight="700" fill="#222">10</text>'],
    ['ANCHOR', ''],
    ['#9aa0ad,#5d6370', '<circle cx="32" cy="32" r="9" fill="none" stroke="#fff" stroke-width="4"/><circle cx="32" cy="32" r="17" fill="none" stroke="#fff" stroke-width="4" stroke-dasharray="6 5.2"/>'],
  ];
  $('dock').innerHTML = icons.map(([g, svg]) => g === 'ANCHOR'
    ? '<div class="dicon" style="background:none"><img src="assets/appicon.png" style="width:64px;height:64px"></div>'
    : `<div class="dicon" style="background:linear-gradient(160deg,${g})"><svg width="64" height="64" viewBox="0 0 64 64">${svg}</svg></div>`).join('');
}

/* ------------------------------------------------------------------ helpers */
function rubberPath(w, h, pinch) {
  w = Math.max(w, 0.01);
  const r = Math.min(h / 2, w / 2), inset = pinch * r;
  if (w <= 2 * r + 0.5 || inset < 0.01) return `M${r},0 H${w - r} A${r},${r} 0 0 1 ${w - r},${h} H${r} A${r},${r} 0 0 1 ${r},0 Z`;
  const mid = w / 2, k = (mid - r) * 0.55;
  return `M${r},0 C${r + k},0 ${mid - k},${inset} ${mid},${inset} C${mid + k},${inset} ${w - r - k},0 ${w - r},0 A${r},${r} 0 0 1 ${w - r},${h} C${w - r - k},${h} ${mid + k},${h - inset} ${mid},${h - inset} C${mid - k},${h - inset} ${r + k},${h} ${r},${h} A${r},${r} 0 0 1 ${r},0 Z`;
}
function paintPill(el, x, w, pinch, opacity, scale) {
  const d = rubberPath(w, 36, pinch);
  el.style.left = x + 'px'; el.style.top = '-18px'; el.style.width = w + 'px';
  el.style.opacity = opacity; el.style.transform = `scale(${scale})`; el.style.transformOrigin = '50% 50%';
  el.style.display = opacity > 0.001 && w > 0.5 ? 'block' : 'none';
  const sh = el.querySelector('.shadow'); sh.setAttribute('width', w); sh.setAttribute('height', 36);
  sh.querySelector('path').setAttribute('d', d); sh.querySelector('path').setAttribute('transform', 'translate(0,6)');
  const gl = el.querySelector('.glass'); gl.style.width = w + 'px'; gl.style.clipPath = `path('${d}')`;
  const st = el.querySelector('.stroke'); st.setAttribute('width', w); st.setAttribute('height', 36); st.querySelector('path').setAttribute('d', d);
}
const fx = (el, o = {}) => {
  if (o.op !== undefined) { el.style.opacity = o.op; el.style.visibility = o.op <= 0.001 ? 'hidden' : 'visible'; }
  if (o.tf !== undefined) el.style.transform = o.tf;
  if (o.blur !== undefined) el.style.filter = o.blur > 0.05 ? `blur(${o.blur}px)` : 'none';
};
function inOut(t, t0, t1, din = 0.4, dout = 0.3) {
  const i = eOut(prog(t, t0, t0 + din)), o = eIn(prog(t, t1 - dout, t1));
  return { i, o, v: i * (1 - o) };
}

/* ------------------------------------------------------------------ render */
let lastField = '', lastKeys = '';
function renderAt(t) {
  const cam = camera(t);
  $('world').style.transform = `translate(960px,540px) scale(${cam.z}) translate(${-cam.cx}px,${-cam.cy}px)`;
  const reveal = prog(t, T.hookOut, T.hookOut + 0.55);
  $('world').style.filter = reveal < 1 ? `blur(${(1 - reveal) * 14}px)` : 'none';
  // Chapter change: clear the desktop before the feature / end cards dissolve in,
  // otherwise their headlines stack on top of the windows and dock at ~40% alpha.
  $('world').style.opacity = 1 - eOut(prog(t, T.feat - 0.12, T.feat + 0.22));

  // desktop clock
  const clockMin = t < T.ff ? 0 : Math.min(25, Math.floor(25 * ffP(t)));
  $('clock').textContent = `11月10日 周二 ${hhmm(BASE_MIN + clockMin)}`;

  /* ---- widget ---- */
  $('widget').style.transform = `scale(${WS})`;
  const L = layout(t);
  const b = $('btn');
  Object.assign(b.style, { left: L.btn.x + 'px', top: -L.btn.h / 2 + 'px', width: L.btn.w + 'px', height: L.btn.h + 'px', borderRadius: L.btn.r + 'px' });
  const ce = clamp(L.draft.e);
  b.style.background = `rgb(${lerp(12, 30, ce)},${lerp(12, 31, ce)},${lerp(12, 36, ce)})`;
  $('glyph').setAttribute('transform', `rotate(${L.btn.rot}) scale(${lerp(1, 0.82, ce)})`);
  const pressBtn = 1 - 0.08 * Math.sin(Math.PI * prog(t, T.click1 - 0.04, T.click1 + 0.12));
  b.style.transform = `scale(${pressBtn})`;

  for (const r of RINGS) {
    const el = ringEls[r.id]; const it = L.rings.find((q) => q.r === r);
    if (!it || it.f <= 0.001) { el.style.display = 'none'; continue; }
    el.style.display = 'block';
    const app = clamp(ringAppear(r, t)), van = ringVanish(r, t);
    const sc = lerp(0.35, 1, app) * lerp(0.5, 1, van);
    el.style.left = it.x - 17 + 'px'; el.style.top = -17 - ringLift(r, t) + 'px';
    el.style.transform = `scale(${sc})`; el.style.opacity = clamp(app * 1.6) * clamp(van * 1.3);
    const p = ffP(t), rem = t < T.ff ? r.m : Math.max(0, r.m - 25 * p);
    el.querySelector('.num').textContent = Math.max(0, Math.ceil(rem - 1e-6));
    const frac = rem / r.m;
    el.querySelector('.arc').setAttribute('stroke-dasharray', `${97.4 * frac} 97.4`);
    el.querySelector('.arc').style.opacity = frac > 0.005 ? 1 : 0;
  }

  // draft pill
  const D = L.draft, dEl = $('draft');
  const opening = t < T.submit;
  const ed = editing(t);
  if (D.w > 0.3) {
    const scale = opening ? lerp(0.62, 1, clamp(D.e)) : 1;
    paintPill(dEl, D.x, D.w, pinchAt(t), 1, scale);
    const cO = opening ? clamp((clamp(D.e) - 0.3) / 0.7) : Math.pow(clamp(D.e), 3);
    const content = dEl.querySelector('.content');
    content.style.opacity = cO; content.style.transform = `scale(${lerp(0.9, 1, cO)})`; content.style.transformOrigin = '50% 50%';
    const m = minutesAt(t), tbW = tbWidth(m), w = D.w;
    $('dmins').textContent = `${m} 分钟`;
    const tb = $('dtb'); tb.style.left = '6px'; tb.style.width = tbW + 'px'; tb.style.background = `rgba(255,255,255,${0.1 * ed})`;
    const sub = $('dsub'); sub.textContent = `· ${hhmm(BASE_MIN + m)}`; sub.style.left = 6 + tbW - 4 + 'px';
    sub.style.opacity = clamp((D.base - 182) / 14) * (1 - ed);
    const h = $('dhandle'); h.style.left = w - 21 + 'px'; h.style.opacity = 1 - ed;
    const s = $('dsubmit'); s.style.left = w - 30 + 'px'; s.style.opacity = ed;
    const pressSub = 1 - 0.12 * Math.sin(Math.PI * prog(t, T.submit - 0.05, T.submit + 0.1));
    s.style.transform = `scale(${pressSub})`;
    // field
    const f = $('dfield'); f.style.left = 6 + tbW + 10 + 'px'; f.style.opacity = ed;
    const n = typedCount(t);
    const sinceKey = t - (T.typeStart + (n - 1) * T.typeStep);
    const caretOn = t < T.submit && (n > 0 && n < TITLE.length ? true : Math.floor((t - T.release) * 2.4) % 2 === 0 || sinceKey < 0.5);
    const html = (n === 0 ? '<span style="color:rgba(255,255,255,.38)">提醒…</span>' : TITLE.slice(0, n)) + `<span class="caret" style="opacity:${caretOn ? 1 : 0}"></span>`;
    if (html !== lastField) { f.innerHTML = html; lastField = html; }
    // icons
    const q = t < T.toggle ? 0 : spring(t - T.toggle, 0.34, 0.66);
    fx($('icoClock'), { op: 1 - clamp(q * 1.4), tf: `rotate(${-75 * q}deg) scale(${lerp(1, 0.45, clamp(q))})` });
    fx($('icoCheck'), { op: clamp(q * 1.4), tf: `rotate(${lerp(75, 0, q)}deg) scale(${lerp(0.45, 1, q)})` });
    $('icoClock').style.transformOrigin = $('icoCheck').style.transformOrigin = '50% 50%';
    const u = eIO(prog(t, T.toggle, T.toggle + 0.4)), band = Math.max(22, tbW * 0.62);
    const sw = tb.querySelector('.sweep'); sw.style.width = band + 'px'; sw.style.left = u * (tbW + band) - band + 'px';
    sw.style.opacity = t > T.toggle && t < T.toggle + 0.42 ? 1 : 0;
    // stretch bubble
    const bub = $('dbubble'); const bv = prog(t, T.grab, T.grab + 0.15) * (1 - prog(t, T.release, T.release + 0.12));
    bub.textContent = dragMin(t); bub.style.left = w / 2 - 13 + 'px'; bub.style.top = -34 + 'px';
    bub.style.opacity = bv; bub.style.transform = `scale(${lerp(0.6, 1, eOut(bv))})`;
  } else dEl.style.display = 'none';

  // read-only full text pill
  const roEl = $('ro');
  if (L.ro.f > 0.002) {
    const w = 190 * L.ro.f;
    paintPill(roEl, L.ro.x, w, 0, clamp(L.ro.f), lerp(0.92, 1, clamp(L.ro.f)));
    const tbw = mw('25 分钟', 11.5) + 20; $('rotb').style.left = 190 - 3 - tbw + 'px'; $('rotb').style.width = tbw + 'px';
    roEl.querySelector('.content').style.width = '190px';
    roEl.querySelector('.content').style.opacity = clamp((L.ro.f - 0.4) / 0.6);
  } else roEl.style.display = 'none';

  // tooltip on ring A
  const tip = $('tip'); const tv = inOut(t, T.tipIn, T.tipOut, 0.18, 0.2).v;
  if (tv > 0.001) {
    const it = L.rings.find((q) => q.r.id === 'A');
    const tw = tip.offsetWidth;
    tip.style.left = it.x - tw / 2 + 'px'; tip.style.top = 25 + (1 - tv) * -4 + 'px'; tip.style.opacity = tv; tip.style.display = 'block';
  } else tip.style.display = 'none';

  /* ---- hook ---- */
  const hk = $('hook');
  const hookOut = prog(t, T.hookOut, T.hookOut + 0.45);
  fx(hk, { op: 1 - hookOut, tf: `scale(${1 + 0.06 * eIn(hookOut)})`, blur: 10 * hookOut });
  if (hookOut < 1) {
    const anim = (chars, start) => chars.forEach((c, i) => {
      const p = eOut(prog(t, start + i * 0.045, start + i * 0.045 + 0.5));
      c.style.opacity = p; c.style.transform = `translateY(${(1 - p) * 46}px)`; c.style.filter = p < 0.98 ? `blur(${(1 - p) * 14}px)` : 'none';
    });
    anim(HOOK.l1, 0.15); anim(HOOK.l2, 1.2);
    const dimL1 = prog(t, 1.2, 1.6);
    hk.querySelector('.l1').style.opacity = 1 - 0.45 * dimL1;
    hk.querySelectorAll('.hb').forEach((bl, i) => {
      bl.style.left = (i ? 1050 : 120) + Math.sin(t * 0.9 + i * 2) * 90 + 'px';
      bl.style.top = (i ? 380 : 120) + Math.cos(t * 0.7 + i) * 70 + 'px';
    });
  }

  /* ---- captions & vignette ---- */
  CAPS.forEach((c, i) => {
    const { i: a, o, v } = inOut(t, c.t0, c.t1, 0.42, 0.28);
    fx(capEls[i], { op: v, tf: `translateY(${(1 - a) * 34 - o * 12}px)`, blur: (1 - a) * 12 + o * 8 });
  });
  fx($('vignette'), { op: prog(t, 2.9, 3.4) * (1 - prog(t, 24.3, 24.6)) });

  /* ---- shortcut keycaps ---- */
  const seqs = [
    { t0: T.key1 - 0.05, t1: T.ring5 + 0.5, keys: ['⌥', '⌘', '5'], res: '5 分钟', press: T.key1 + 0.22 },
    { t0: T.key2 - 0.05, t1: T.ring15 + 0.45, keys: ['⌥', '⌘', '3'], res: '15 分钟', press: T.key2 + 0.22 },
  ];
  const seq = seqs.find((s) => t >= s.t0 && t < s.t1);
  const kEl = $('keys');
  if (seq) {
    const id = seq.keys.join('') + seq.res;
    if (id !== lastKeys) {
      kEl.innerHTML = seq.keys.map((k) => `<span class="key">${k}</span>`).join('') + `<span class="arrow">→</span><span class="res grad">${seq.res}</span>`;
      lastKeys = id;
    }
    const { v } = inOut(t, seq.t0, seq.t1, 0.18, 0.22);
    kEl.style.opacity = v; kEl.style.visibility = 'visible';
    [...kEl.children].forEach((c, i) => {
      const p = eBack(prog(t, seq.t0 + i * 0.05, seq.t0 + i * 0.05 + 0.3));
      const isKey = i < seq.keys.length;
      const down = isKey ? Math.sin(Math.PI * prog(t, seq.press - 0.02, seq.press + 0.16)) : 0;
      const resIn = isKey ? 1 : eOut(prog(t, seq.press + 0.05, seq.press + 0.35));
      c.style.opacity = isKey ? clamp(p) : resIn;
      c.style.transform = `translateY(${(1 - p) * 30 + down * 8}px) scale(${isKey ? 1 - down * 0.04 : lerp(0.8, 1, resIn)})`;
    });
  } else { kEl.style.opacity = 0; kEl.style.visibility = 'hidden'; }

  /* ---- focus cards ---- */
  const fo = $('focus');
  const fOut = eIn(prog(t, T.focusOut - 0.05, T.focusOut + 0.25));
  if (t > T.focusIn - 0.1 && fOut < 1) {
    fo.style.visibility = 'visible';
    [...fo.children].forEach((c, i) => {
      const p = eOut(prog(t, T.focusIn + i * 0.09, T.focusIn + i * 0.09 + 0.5));
      fx(c, { op: p * (1 - fOut), tf: `translateY(${(1 - p) * 50 + fOut * 20}px)`, blur: (1 - p) * 8 });
    });
    fo.querySelectorAll('.eq i').forEach((bar, j) => {
      const hgt = 8 + 26 * Math.abs(Math.sin(t * (5 + j * 1.7) + j * 1.3));
      bar.style.height = hgt + 'px';
    });
  } else {
    // fx() sets an explicit `visibility: visible` on each card while it fades;
    // without this, the last (~10% opacity) frame would linger as a ghost.
    fo.style.visibility = 'hidden';
    [...fo.children].forEach((c) => { c.style.visibility = 'hidden'; });
  }

  /* ---- fast forward chip ---- */
  const ffv = inOut(t, T.ff, T.ffEnd + 0.05, 0.18, 0.2);
  fx($('ff'), { op: ffv.v, tf: `scale(${lerp(0.85, 1, ffv.i)})` });
  $('ffText').textContent = `${Math.min(25, Math.floor(25 * ffP(t)))} 分钟后`;

  /* ---- full screen reminder ---- */
  const rIn = eOut(prog(t, T.reminder, T.reminder + 0.3)), rOut = prog(t, T.close, T.close + 0.22);
  const rv = rIn * (1 - rOut);
  fx($('reminder'), { op: rv });
  $('reminder').querySelector('.content').style.transform = `translateY(${(1 - rIn) * 16}px)`;
  const pressClose = 1 - 0.06 * Math.sin(Math.PI * prog(t, T.close - 0.05, T.close + 0.1));
  $('rClose').style.transform = `scale(${pressClose})`;
  $('rClose').style.background = `rgba(255,255,255,${t > 23.6 ? 0.26 : 0.17})`;

  /* ---- features ---- */
  const fe = $('features');
  const feIn = eOut(prog(t, T.feat, T.feat + 0.4)), feOut = prog(t, T.end - 0.25, T.end + 0.05);
  if (feIn > 0 && feOut < 1) {
    fx(fe, { op: feIn * (1 - feOut), tf: `scale(${1 - 0.04 * eIn(feOut)})` });
    const hp = eOut(prog(t, T.feat + 0.1, T.feat + 0.6));
    fx(fe.querySelector('.head'), { op: hp, tf: `translateY(${(1 - hp) * 30}px)`, blur: (1 - hp) * 10 });
    fe.querySelectorAll('.feat').forEach((c, i) => {
      const p = eOut(prog(t, T.feat + 0.35 + i * 0.12, T.feat + 0.35 + i * 0.12 + 0.55));
      fx(c, { op: p, tf: `translateY(${(1 - p) * 60 + Math.sin(t * 1.4 + i) * 4}px)`, blur: (1 - p) * 10 });
    });
  } else {
    fx(fe, { op: 0 });
    const head = fe.querySelector('.head');
    if (head) head.style.visibility = 'hidden';
    fe.querySelectorAll('.feat').forEach((c) => { c.style.visibility = 'hidden'; });
  }

  /* ---- end card ---- */
  const ec = $('endcard');
  const ecIn = eOut(prog(t, T.end, T.end + 0.35));
  if (ecIn > 0) {
    fx(ec, { op: ecIn });
    const lp = prog(t, T.end + 0.1, T.end + 0.75);
    const img = ec.querySelector('img');
    img.style.transform = `scale(${lerp(0.55, 1, eBack(lp, 2.2)) * (1 + 0.012 * Math.sin((t - T.end) * 2.4))})`; img.style.opacity = clamp(lp * 2.5);
    ec.querySelector('.glow').style.opacity = clamp(lp * 1.4) * (0.85 + 0.15 * Math.sin(t * 2));
    ec.querySelector('.glow').style.transform = `scale(${lerp(0.6, 1, eOut(lp))})`;
    const np = eOut(prog(t, T.end + 0.45, T.end + 1.0));
    const nm = ec.querySelector('.name'); fx(nm, { op: np, blur: (1 - np) * 12 }); nm.style.letterSpacing = lerp(36, 3, np) + 'px';
    const tp = eOut(prog(t, T.end + 0.8, T.end + 1.3)); fx(ec.querySelector('.tag'), { op: tp, tf: `translateY(${(1 - tp) * 20}px)` });
    const sp = eOut(prog(t, T.end + 1.1, T.end + 1.6)); fx(ec.querySelector('.small'), { op: sp, tf: `translateY(${(1 - sp) * 14}px)` });
  } else fx(ec, { op: 0 });

  /* ---- cursor ---- */
  const cur = cursorAt(t);
  const press = CLICKS.reduce((acc, c) => Math.max(acc, Math.sin(Math.PI * prog(t, c - 0.05, c + 0.12))), 0)
    + (t > T.grab && t < T.release ? 1 : 0) * 0.6;
  fx($('cursor'), { op: cur.vis, tf: `translate(${cur.pos[0] - 7}px,${cur.pos[1] - 3.5}px) scale(${1 - 0.12 * Math.min(1, press)})` });
  $('cursor').style.transformOrigin = '7px 3.5px';
  const rip = $('ripple'); let rp = -1;
  for (const c of CLICKS) if (t >= c && t < c + 0.45) rp = (t - c) / 0.45;
  if (rp >= 0 && cur.vis > 0.5) {
    rip.style.left = cur.pos[0] + 'px'; rip.style.top = cur.pos[1] + 'px';
    fx(rip, { op: 0.85 * (1 - rp), tf: `scale(${lerp(0.25, 1.25, eOut(rp))})` });
  } else fx(rip, { op: 0 });

  fx($('fade'), { op: prog(t, 29.6, 30) });
}

/* ------------------------------------------------------------------ audio events (for the mixer) */
function audioEvents() {
  const ev = [];
  const E = (t, type, extra = {}) => ev.push({ t: +t.toFixed(4), type, ...extra });
  E(0.15, 'riserSoft'); E(1.2, 'hookHit'); E(T.hookOut, 'whoosh');
  E(T.click1, 'click'); E(T.expand + 0.02, 'expand');
  E(T.grab, 'grab');
  let last = 1;
  for (let t = T.grab; t < T.release; t += 0.001) { const m = dragMin(t); if (m !== last) { E(t, 'tick', { m }); last = m; } }
  E(T.release, 'pong');
  for (let i = 0; i < TITLE.length; i++) E(T.typeStart + i * T.typeStep, 'type');
  E(T.toggle, 'click'); E(T.toggle + 0.02, 'shimmer');
  E(T.submit, 'click'); E(T.submit + 0.08, 'pop');
  E(T.key1 + 0.22, 'keycap'); E(T.ring5, 'pop'); E(T.key2 + 0.22, 'keycap'); E(T.ring15, 'pop');
  E(T.tipIn, 'hover');
  E(T.fullText, 'softpop');
  for (let t = T.focusIn + 0.1; t < T.focusOut; t += 0.5) E(t, 'focustick');
  E(T.ff, 'ffriser');
  for (const r of RINGS) if (r.id !== 'A') E(r.fire, 'blip');
  E(T.reminder, 'funky'); E(T.reminder, 'impact');
  E(T.close, 'click');
  E(T.feat, 'whoosh');
  [0, 1, 2, 3].forEach((i) => E(T.feat + 0.35 + i * 0.12, 'softpop'));
  E(T.end, 'whoosh'); E(T.end + 0.2, 'chime');
  return ev.sort((a, b) => a.t - b.t);
}

/* ------------------------------------------------------------------ boot */
buildRings(); buildHook(); buildCaptions(); buildFocus(); buildFeatures(); buildDock();
window.ready = Promise.all([...document.images].map((im) => (im.complete ? 1 : new Promise((r) => { im.onload = im.onerror = r; }))))
  .then(() => document.fonts.ready)
  .then(() => {
    // locate the reminder's Close button (screen space, no transforms at rest)
    const r = $('rClose').getBoundingClientRect(); P_close = [r.left + r.width * 0.42, r.top + r.height * 0.6];
    buildCursor();
    window.audioEventsList = audioEvents();
    renderAt(0);
    return true;
  });
window.renderAt = renderAt;
