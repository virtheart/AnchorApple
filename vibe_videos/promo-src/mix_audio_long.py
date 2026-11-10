#!/usr/bin/env python3
"""Anchor 30s promo — soundtrack & sound-design mixer.

Reads audio_events.json (emitted by scene.js / render.mjs), synthesizes a 30 s
music bed, layers the App's real sound assets and UI foley, and writes a
44.1 kHz stereo WAV. Pure standard library; ffmpeg is used only to decode the
.aiff/.m4a assets.

Usage: python3 mix_audio.py [out.wav] [events.json] [assets_dir]
"""
import array
import io
import json
import math
import os
import random
import struct
import subprocess
import sys
import tempfile
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, 'assets', 'score-long.wav')
EVENTS = sys.argv[2] if len(sys.argv) > 2 else os.path.join(HERE, 'audio_events_long.json')
ASSET_DIR = sys.argv[3] if len(sys.argv) > 3 else os.path.join(HERE, 'assets')

SR = 44100
DUR = 90.0
N = int(SR * DUR)
random.seed(20261110)

# sine lookup: phase is a float in [0,1)
TAB = 8192
SIN = array.array('f', [math.sin(2 * math.pi * i / TAB) for i in range(TAB)])
MASK = TAB - 1


def tone(ph):
    return SIN[int(ph * TAB) & MASK]


L = array.array('f', [0.0]) * N
R = array.array('f', [0.0]) * N


def put(start, samples, gain=1.0, pan=0.0):
    """Mix a mono or (L,R) sample array into the master at time `start`."""
    is_stereo = isinstance(samples, tuple)
    if is_stereo:
        sl, sr = samples
        gl = gr = gain
    else:
        sl = sr = samples
        gl = gain * math.sqrt((1 - pan) / 2)
        gr = gain * math.sqrt((1 + pan) / 2)
    i0 = max(0, int(start * SR))
    i1 = min(N, i0 + len(sl))
    if i1 <= i0:
        return
    for k in range(i1 - i0):
        L[i0 + k] += sl[k] * gl
        R[i0 + k] += sr[k] * gr


def env_exp(n, tau, floor=0.0):
    return [math.exp(-k / (SR * tau)) if not floor else floor + (1 - floor) * math.exp(-k / (SR * tau))
            for k in range(n)]


def adsr(n, a=0.005, d=0.08, s=0.0, r=0.05):
    ia, idr = int(a * SR), int(d * SR)
    out = array.array('f', [0.0]) * n
    for k in range(n):
        t = k / SR
        if t < a:
            v = t / max(a, 1e-6)
        elif t < a + d:
            v = 1 - (1 - s) * (t - a) / max(d, 1e-6)
        elif t < n / SR - r:
            v = s
        else:
            v = s * max(0.0, (n / SR - t) / max(r, 1e-6))
        out[k] = v
    return out


def noise(n):
    return [random.uniform(-1, 1) for _ in range(n)]


def lowpass(src, cutoff):
    """One-pole low-pass; cutoff in Hz."""
    a = 1 - math.exp(-2 * math.pi * cutoff / SR)
    y = 0.0
    out = array.array('f', [0.0]) * len(src)
    for i, x in enumerate(src):
        y += a * (x - y)
        out[i] = y
    return out


def highpass(src, cutoff):
    lp = lowpass(src, cutoff)
    return [src[i] - lp[i] for i in range(len(src))]


# ---------------------------------------------------------------- music bed
# Am7 - Fmaj7 - Cmaj7 - G, 4 s per chord, 120 BPM (beat = 0.5 s)
CHORDS = [
    (220.00, 261.63, 329.63, 110.00),  # Am
    (174.61, 220.00, 261.63, 87.31),   # F
    (261.63, 329.63, 392.00, 130.81),  # C
    (196.00, 246.94, 293.66, 98.00),   # G
]
CHORD_LEN = 4.0
BEAT = 0.5


def pad_template(freqs, length=CHORD_LEN):
    """Warm detuned pad: 3 voices + root sub, slow chorus LFO."""
    n = int(length * SR)
    a = array.array('f', [0.0]) * n
    b = array.array('f', [0.0]) * n
    phases = [0.0] * 6
    incs = [f * 1.002 / SR for f in freqs[:3]] + [f * 0.998 / SR for f in freqs[:3]]
    root_inc = freqs[3] / SR
    rp = 0.0
    for k in range(n):
        lfo = tone(k * 2.3 / SR)
        vl = vr = 0.0
        for j in range(6):
            s = tone(phases[j])
            if j % 3 == 0:
                s += 0.16 * tone(phases[j] * 3)
            if j < 3:
                vl += s
            else:
                vr += s
            phases[j] += incs[j]
        sub = tone(rp)
        rp += root_inc
        amt = 0.105 * (1 + 0.12 * lfo)
        a[k] = (vl * amt + sub * 0.075) / 3
        b[k] = (vr * amt + sub * 0.075) / 3
    # 0.12 s fade in/out at chord boundaries
    f = int(0.12 * SR)
    for k in range(f):
        e = k / f
        a[k] *= e
        b[k] *= e
        a[n - 1 - k] *= e
        b[n - 1 - k] *= e
    return (a, b)


PADS = [pad_template(c) for c in CHORDS]


def bass_hit(f):
    n = int(0.42 * SR)
    ph = 0.0
    e = env_exp(n, 0.13)
    out = array.array('f', [0.0]) * n
    for k in range(n):
        out[k] = (tone(ph) + 0.22 * tone(ph * 2)) * e[k] * 0.28
        ph += f / SR
    return lowpass(out, 420)


def arp_hit(f, tick):
    n = int(0.22 * SR)
    ph = 0.0
    e = env_exp(n, 0.055)
    out = array.array('f', [0.0]) * n
    for k in range(n):
        # triangle-ish: fundamental + negative 3rd harmonic
        out[k] = (tone(ph) - 0.22 * tone(ph * 3)) * e[k] * 0.095
        ph += f / SR
    return out


def kick():
    n = int(0.32 * SR)
    ph = 0.0
    out = array.array('f', [0.0]) * n
    for k in range(n):
        f = 48 + 95 * math.exp(-k / (SR * 0.028))
        ph += f / SR
        out[k] = tone(ph) * math.exp(-k / (SR * 0.095)) * 0.52
    return out


def hat(open_=False):
    n = int((0.11 if open_ else 0.045) * SR)
    raw = highpass(noise(n), 6500)
    tau = 0.032 if open_ else 0.011
    return [raw[k] * math.exp(-k / (SR * tau)) * 0.085 for k in range(n)]


def clap():
    n = int(0.16 * SR)
    raw = highpass(lowpass(noise(n), 4800), 1100)
    out = array.array('f', [0.0]) * n
    for k in range(n):
        t = k / SR
        burst = max(math.exp(-t / 0.022), 0.65 * math.exp(-(t - 0.018) / 0.02) if t > 0.018 else 0,
                    0.4 * math.exp(-(t - 0.036) / 0.05) if t > 0.036 else 0)
        out[k] = raw[k] * burst * 0.16
    return out


KICK, HAT, OHAT, CLAP = kick(), hat(), hat(True), clap()


def section(t):
    """(pad, drums, arp) gains by section — 90s cut."""
    if t < 5.5:                       # cold open / pain point
        return 0.55, 0.0, 0.0
    if t < 11:                        # fragmented time
        return 0.75, 0.35, 0.25
    if t < 18:                        # product reveal
        return 0.90, 0.60, 0.50
    if t < 31.8:                      # core interaction demo
        return 1.00, 1.00, 1.00
    if t < 35.0:                      # focus moment inside the demo
        return 0.86, 0.20, 0.45
    if t < 39:                        # full-screen reminder climax
        return 1.12, 1.20, 1.10
    if t < 77:                        # feature tour
        return 1.00, 0.90, 1.00
    if t < 83:                        # capability matrix
        return 1.05, 1.00, 1.10
    return max(0.0, 1.0 - (t - 83) / 5.5), 0.0, 0.0   # end card tail


# pad chords
for ci in range(math.ceil(DUR / CHORD_LEN)):
    t = ci * CHORD_LEN
    if t >= DUR:
        break
    pg, _, _ = section(t)
    put(t, PADS[ci % 4], gain=0.95 * pg)

# bass + arp + drums, beat by beat for 15 bars
for bar in range(math.ceil(DUR / 2)):
    t0 = bar * 2.0
    chord = CHORDS[(bar // 2) % 4]
    root = chord[3]
    for b in range(4):
        t = t0 + b * BEAT
        if t >= DUR:
            break
        pg, dg, ag = section(t)
        if pg > 0 and t >= 5.5:
            put(t, bass_hit(root), gain=0.9 * min(1.0, pg))
        if dg > 0:
            if b % 2 == 0:
                put(t, KICK, gain=dg)
            else:
                put(t, CLAP, gain=dg)
            for h in range(2):
                put(t + h * 0.25, OHAT if (b == 3 and h == 1) else HAT, gain=dg * (0.8 + 0.2 * h))
        if ag > 0 and t >= 5.5:
            for h in range(2):
                f = chord[(b * 2 + h) % 3] * 2
                put(t + h * 0.25, arp_hit(f, h), gain=ag, pan=(-0.35 if (b * 2 + h) % 2 else 0.35))

# ---------------------------------------------------------------- foley synth
def click(g=1.0):
    n = int(0.045 * SR)
    raw = highpass(noise(n), 2200)
    ph = 0.0
    out = array.array('f', [0.0]) * n
    for k in range(n):
        e = math.exp(-k / (SR * 0.007))
        out[k] = (raw[k] * 0.55 * e + tone(ph) * 0.42 * math.exp(-k / (SR * 0.012)))
        ph += 2300 / SR
    return out


def whoosh(dur=0.62, gain=0.34):
    n = int(dur * SR)
    raw = noise(n)
    out = array.array('f', [0.0]) * n
    y = 0.0
    for k in range(n):
        p = k / n
        cut = 380 + 4200 * (p ** 1.6)
        a = 1 - math.exp(-2 * math.pi * cut / SR)
        y += a * (raw[k] - y)
        hp = raw[k] - lowpass1(y, raw[k], 220)
        e = math.sin(math.pi * p) ** 1.3
        out[k] = hp * e * gain
    pan = [-1 + 2 * k / n for k in range(n)]
    return ([out[k] * math.sqrt((1 - pan[k]) / 2) * 1.4 for k in range(n)],
            [out[k] * math.sqrt((1 + pan[k]) / 2) * 1.4 for k in range(n)])


def lowpass1(y, x, cutoff):
    a = 1 - math.exp(-2 * math.pi * cutoff / SR)
    return y + a * (x - y)


def riser(dur, f0, f1, gain=0.25, noise_amt=0.4):
    n = int(dur * SR)
    ph = 0.0
    out = array.array('f', [0.0]) * n
    nz = noise(n)
    for k in range(n):
        p = k / n
        f = f0 * (f1 / f0) ** p
        ph += f / SR
        e = (p ** 1.8) * (1 - p * 0.15)
        out[k] = (tone(ph) * (1 - noise_amt) + nz[k] * noise_amt * 0.35) * e * gain
    return out


def boom(f=62, dur=0.8, gain=0.6):
    n = int(dur * SR)
    ph = 0.0
    out = array.array('f', [0.0]) * n
    for k in range(n):
        fr = f + 70 * math.exp(-k / (SR * 0.03))
        ph += fr / SR
        out[k] = tone(ph) * math.exp(-k / (SR * (dur * 0.22))) * gain
    return out


def ping(f0, f1, dur=0.14, gain=0.3, tri=False):
    n = int(dur * SR)
    ph = 0.0
    out = array.array('f', [0.0]) * n
    for k in range(n):
        p = k / n
        f = f0 + (f1 - f0) * p
        ph += f / SR
        s = tone(ph) - (0.2 * tone(ph * 3) if tri else 0)
        out[k] = s * math.exp(-k / (SR * (dur * 0.28))) * gain
    return out


def chime():
    n = int(1.9 * SR)
    a = array.array('f', [0.0]) * n
    b = array.array('f', [0.0]) * n
    partials = [(880, 0.30, 0.9), (1320, 0.18, 0.7), (1760, 0.16, 0.55), (2640, 0.09, 0.38), (3520, 0.05, 0.28)]
    for f, g, tau in partials:
        ph = 0.04 if f > 2000 else 0.0
        for k in range(n):
            a[k] += tone(ph) * math.exp(-k / (SR * tau)) * g
            ph += f / SR
        ph = 0.0
        for k in range(n):
            b[k] += tone(ph) * math.exp(-k / (SR * tau * 0.92)) * g * 0.9
            ph += (f * 1.003) / SR
    return (a, b)


def shimmer():
    n = int(0.5 * SR)
    a = array.array('f', [0.0]) * n
    for f, g in ((1200, 0.13), (1800, 0.1), (2700, 0.07)):
        ph = 0.0
        for k in range(n):
            p = k / n
            ph += (f * (1 + 0.45 * p)) / SR
            a[k] += tone(ph) * math.sin(math.pi * p) ** 2 * g
    return a


def keycap():
    n = int(0.07 * SR)
    raw = highpass(noise(n), 1400)
    return [raw[k] * math.exp(-k / (SR * 0.009)) * 0.5 + tone(k * 190 / SR) * math.exp(-k / (SR * 0.02)) * 0.22
            for k in range(n)]


def type_tick():
    n = int(0.022 * SR)
    raw = highpass(noise(n), 3000)
    return [raw[k] * math.exp(-k / (SR * 0.004)) * 0.22 for k in range(n)]


# ---------------------------------------------------------------- real assets
def load_asset(name):
    path = os.path.join(ASSET_DIR, name)
    with tempfile.NamedTemporaryFile(suffix='.wav', delete=False) as tmp:
        tmp_path = tmp.name
    try:
        subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', path, '-ac', '2', '-ar', str(SR),
                        '-c:a', 'pcm_s16le', tmp_path], check=True)
        w = wave.open(tmp_path, 'rb')
        raw = array.array('h')
        raw.frombytes(w.readframes(w.getnframes()))
        w.close()
        left = [raw[i] / 32768.0 for i in range(0, len(raw), 2)]
        right = [raw[i] / 32768.0 for i in range(1, len(raw), 2)]
        return (left, right)
    finally:
        os.unlink(tmp_path)


DRAG = load_asset('drag-sound.aiff')
PONG = load_asset('Pong.aiff')
FUNKY = load_asset('Funky.m4a')

# ---------------------------------------------------------------- event mix
events = json.load(open(EVENTS, encoding='utf-8'))
cache = {}
CACHEABLE = ('click', 'whoosh', 'pop', 'keycap', 'type', 'softpop', 'focustick', 'blip', 'hover')


def sfx_for(kind, key):
    if kind in cache:
        return cache[kind]
    if kind == 'riserSoft':
        s = riser(1.25, 180, 900, 0.16, 0.5)
    elif kind == 'hookHit':
        s = ([x + y for x, y in zip(boom(78, 0.6, 0.42), ping(1500, 2400, 0.6, 0.11))],) * 1
        s = (s[0], list(s[0]))
    elif kind == 'whoosh':
        s = whoosh()
    elif kind == 'click':
        s = click()
    elif kind == 'expand':
        s = ping(380, 880, 0.26, 0.26, True)
    elif kind == 'grab':
        s = boom(150, 0.13, 0.24)
    elif kind == 'tick':
        s = DRAG
    elif kind == 'pong':
        s = PONG
    elif kind == 'type':
        s = type_tick()
    elif kind == 'shimmer':
        s = shimmer()
    elif kind == 'pop':
        s = ping(620, 1320, 0.14, 0.28, True)
    elif kind == 'keycap':
        s = keycap()
    elif kind == 'hover':
        s = ping(880, 1180, 0.12, 0.14)
    elif kind == 'softpop':
        s = ping(480, 820, 0.17, 0.19, True)
    elif kind == 'focustick':
        s = ping(1180, 1180, 0.055, 0.09)
    elif kind == 'ffriser':
        s = ([x + y for x, y in zip(riser(0.85, 260, 2600, 0.3, 0.55), boom(90, 0.85, 0.1))],) * 1
        s = (s[0], list(s[0]))
    elif kind == 'blip':
        s = ping(1500, 2100, 0.09, 0.2, True)
    elif kind == 'funky':
        s = FUNKY
    elif kind == 'impact':
        body = boom(58, 1.1, 0.62)
        crack = highpass(noise(int(0.32 * SR)), 900)
        s = [body[k] + (crack[k] * math.exp(-k / (SR * 0.055)) * 0.22 if k < len(crack) else 0) for k in range(len(body))]
    elif kind == 'chime':
        s = chime()
    else:
        s = None
    if kind in CACHEABLE:
        cache[kind] = s
    return s


GAIN = {
    'riserSoft': 0.9, 'hookHit': 0.85, 'whoosh': 0.85, 'click': 0.85, 'expand': 0.9,
    'grab': 0.8, 'tick': 0.34, 'pong': 0.55, 'type': 0.8, 'shimmer': 0.8,
    'pop': 0.9, 'keycap': 0.75, 'hover': 0.7, 'softpop': 0.8, 'focustick': 0.65,
    'ffriser': 0.85, 'blip': 0.8, 'funky': 0.62, 'impact': 0.9, 'chime': 0.9,
}

for ev in events:
    kind, t = ev['type'], ev['t']
    s = sfx_for(kind, ev.get('m'))
    if s is None:
        print('unknown sfx:', kind)
        continue
    g = GAIN.get(kind, 0.8)
    if kind == 'tick':
        g *= 0.72 + 0.28 * min(1.0, (ev.get('m', 1) - 1) / 24)   # grows while dragging
    if kind == 'type':
        g *= 0.75 + 0.05 * ((int(t * 100)) % 4)
    put(t, s, gain=g)
    # short slap-back for spaciousness on the big hits
    if kind in ('hookHit', 'impact', 'chime', 'pong', 'funky'):
        put(t + 0.13, s, gain=g * 0.16)

# ---------------------------------------------------------------- master
peak = max(max(abs(x) for x in L), max(abs(x) for x in R))
norm = 0.89 / max(peak, 1e-6)
fi = int(0.06 * SR)
fo = int(0.45 * SR)
out = bytearray()
for k in range(N):
    fade = min(1.0, k / fi, (N - 1 - k) / fo)
    fade = max(0.0, fade)
    l = L[k] * norm * fade
    r = R[k] * norm * fade
    # soft clip
    l = math.tanh(l * 1.12) / math.tanh(1.12)
    r = math.tanh(r * 1.12) / math.tanh(1.12)
    out += struct.pack('<hh', int(max(-1, min(1, l)) * 32767), int(max(-1, min(1, r)) * 32767))

with wave.open(OUT, 'wb') as w:
    w.setnchannels(2)
    w.setsampwidth(2)
    w.setframerate(SR)
    w.writeframes(bytes(out))

print(f'wrote {OUT}  {DUR:.2f}s  {SR}Hz stereo  peak={peak:.3f} -> 0.89  events={len(events)}')
