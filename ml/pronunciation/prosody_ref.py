"""Prototype of the Swift prosody engine (same steps, same constants) to check the algorithm on synthetic speech."""
import math
import numpy as np

SR = 16000
WIN = 640
HOP = 160
MIN_F0 = 65.0
MAX_F0 = 650.0
TAU_MAX = int(SR / MIN_F0)  # 246
TAU_MIN = int(SR / MAX_F0)  # 24
W = WIN - TAU_MAX
THRESH = 0.15
POINTS = 10


def yin_frame(x, s):
    a = x[s:s + W]
    d = np.zeros(TAU_MAX + 1)
    for tau in range(1, TAU_MAX + 1):
        b = x[s + tau:s + tau + W]
        d[tau] = np.sum((a - b) ** 2)
    cm = np.ones(TAU_MAX + 1)
    run = 0.0
    for tau in range(1, TAU_MAX + 1):
        run += d[tau]
        cm[tau] = d[tau] * tau / run if run > 0 else 1.0
    tau = TAU_MIN
    best = None
    while tau <= TAU_MAX:
        if cm[tau] < THRESH:
            while tau + 1 <= TAU_MAX and cm[tau + 1] < cm[tau]:
                tau += 1
            best = tau
            break
        tau += 1
    if best is None:
        best = TAU_MIN + int(np.argmin(cm[TAU_MIN:TAU_MAX + 1]))
    ap = cm[best]
    t = float(best)
    if TAU_MIN < best < TAU_MAX:
        y0, y1, y2 = cm[best - 1], cm[best], cm[best + 1]
        den = y0 - 2 * y1 + y2
        if abs(den) > 1e-12:
            t = best + 0.5 * (y0 - y2) / den
    return SR / t, ap


def frames(x):
    out = []
    n = (len(x) - WIN) // HOP + 1
    for i in range(max(0, n)):
        s = i * HOP
        f0, ap = yin_frame(x, s)
        seg = x[s:s + WIN]
        db = 10 * math.log10(float(np.mean(seg * seg)) + 1e-10)
        out.append(dict(t=(s + WIN / 2) / SR, f0=f0, ap=ap, db=db))
    return out


def st(f):
    return 12 * math.log2(f / 100.0)


def voiced_flags(fr):
    dbs = sorted(f["db"] for f in fr)
    floor = dbs[int(0.1 * (len(dbs) - 1))]
    peak = dbs[-1]
    gate = max(floor + 10, peak - 35)
    return [f["ap"] < 0.3 and f["db"] > gate for f in fr]


def track(x):
    fr = frames(x)
    v = voiced_flags(fr)
    pitch = [st(f["f0"]) if ok else None for f, ok in zip(fr, v)]
    # octave fix inside each voiced run (never across a gap: a new syllable may jump an octave for real)
    for a, b in runs_of(pitch):
        vals = [pitch[k] for k in range(a, b + 1) if pitch[k] is not None]
        med = float(np.median(vals))
        for k in range(a, b + 1):
            p = pitch[k]
            if p is None or abs(p - med) <= 9:
                continue
            for o in (12, -12):
                if abs(p - o - med) < abs(p - med) - 6:
                    pitch[k] = p - o
                    break
    # 5-point median over voiced neighbours
    sm = list(pitch)
    for i, p in enumerate(pitch):
        if p is None:
            continue
        w = [q for q in pitch[max(0, i - 2):i + 3] if q is not None]
        sm[i] = float(np.median(w))
    # drop voiced runs shorter than 4 frames
    i = 0
    while i < len(sm):
        if sm[i] is None:
            i += 1
            continue
        j = i
        while j < len(sm) and sm[j] is not None:
            j += 1
        if j - i < 4:
            for k in range(i, j):
                sm[k] = None
        i = j
    dbs = [f["db"] for f in fr]
    return fr, sm, dbs


def runs_of(pitch, bridge=2):
    runs = []
    i = 0
    n = len(pitch)
    while i < n:
        if pitch[i] is None:
            i += 1
            continue
        j = i
        end = i
        while j < n:
            if pitch[j] is not None:
                end = j
                j += 1
                continue
            k = j
            while k < n and pitch[k] is None:
                k += 1
            if k < n and k - j <= bridge:
                j = k
                continue
            break
        runs.append([i, end])
        i = end + 1
    return runs


def smooth(v, r=2):
    return [float(np.mean(v[max(0, i - r):i + r + 1])) for i in range(len(v))]


def segment(pitch, dbs, n):
    runs = runs_of(pitch)
    if not runs:
        return []
    peak = max(dbs[a] for r in runs for a in range(r[0], r[1] + 1))
    # drop weak short blips
    runs = [r for r in runs if not (r[1] - r[0] + 1 < 6 and max(dbs[r[0]:r[1] + 1]) < peak - 25)] or runs
    while len(runs) > n:
        gaps = [runs[k + 1][0] - runs[k][1] for k in range(len(runs) - 1)]
        k = int(np.argmin(gaps))
        runs[k] = [runs[k][0], runs[k + 1][1]]
        del runs[k + 1]
    if len(runs) < n:
        sd = smooth(dbs)
        cands = []
        for ri, (a, b) in enumerate(runs):
            for i in range(a + 6, b - 5):
                if sd[i] < sd[i - 1] and sd[i] <= sd[i + 1]:
                    left = max(sd[a:i])
                    right = max(sd[i + 1:b + 1])
                    depth = min(left, right) - sd[i]
                    if depth >= 3:
                        cands.append((depth, i))
        cands.sort(reverse=True)
        cuts = sorted(i for _, i in cands[:n - len(runs)])
        out = []
        for a, b in runs:
            mine = [c for c in cuts if a < c < b]
            start = a
            for c in mine:
                out.append([start, c - 1])
                start = c + 1
            out.append([start, b])
        runs = out
        while len(runs) < n:
            k = int(np.argmax([b - a for a, b in runs]))
            a, b = runs[k]
            mid = (a + b) // 2
            runs[k:k + 1] = [[a, mid], [mid + 1, b]]
    return runs


def resample(vals, a, b):
    # values over frames a..b (None allowed) at POINTS positions in [0.05, 0.95]
    idx = [i for i in range(a, b + 1) if vals[i] is not None]
    if not idx:
        return None
    xs = np.array(idx, float)
    ys = np.array([vals[i] for i in idx], float)
    out = []
    for k in range(POINTS):
        pos = a + (b - a) * (0.05 + 0.9 * k / (POINTS - 1))
        out.append(float(np.interp(pos, xs, ys)))
    return out


def analyze(x, n):
    fr, pitch, dbs = track(x)
    segs = segment(pitch, dbs, n)
    sd = smooth(dbs)
    peak = max(sd)
    syl = []
    for a, b in segs:
        p = resample(pitch, a, b)
        i = resample([d - peak for d in sd], a, b)
        syl.append(dict(pitch=p, db=i, dur=(b - a + 1) * HOP / SR,
                        mean_db=float(np.mean([sd[k] - peak for k in range(a, b + 1)]))))
    return syl


# ---- synthetic speech ----

def synth(sylls, f_lo=110, f_hi=220, sr=SR, seed=0):
    """sylls: list of (levels: list of 1..5 contour points, dur_s, gain_db, initial_noise_s)."""
    rng = np.random.default_rng(seed)
    parts = [np.zeros(int(0.15 * sr))]
    lo, hi = st(f_lo), st(f_hi)
    for lev, dur, gain, noise in sylls:
        if noise > 0:
            parts.append(rng.normal(0, 0.02, int(noise * sr)))
        m = int(dur * sr)
        t = np.linspace(0, 1, m)
        lv = np.interp(t, np.linspace(0, 1, len(lev)), lev)
        stv = lo + (lv - 1) / 4 * (hi - lo)
        f = 100 * 2 ** (stv / 12)
        ph = 2 * np.pi * np.cumsum(f) / sr
        sig = sum((0.6 / h) * np.sin(h * ph) for h in range(1, 8))
        env = np.sin(np.pi * np.clip(t, 0, 1)) ** 0.5 * 10 ** (gain / 20)
        parts.append(sig * env * 0.3)
        parts.append(np.zeros(int(0.03 * sr)))
    parts.append(np.zeros(int(0.2 * sr)))
    x = np.concatenate(parts)
    x += rng.normal(0, 0.001, len(x))
    return x.astype(np.float32)
