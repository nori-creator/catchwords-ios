"""An independent check of the app's tongue estimate (`Articulation.swift`: FormantTracker → VowelPlace → VowelGap,
the other session's stage-6/10 work, 2026-11-29) on synthetic voices whose formants are known.

The app measures F1–F3 by LPC roots on the middle 40 % of a syllable, turns them into tongue height log2(F3/F1) and
backness log2(F3/F2), and compares the learner's syllable with the model's: within 0.3 on both → no correction,
else "raise / lower the tongue, move it front / back". This port copies those steps exactly (numpy's polynomial roots
for Durand–Kerner) and asks:

1. How often is nothing measured, and how far are F1–F3 off the truth (by sex: a high voice's harmonics are far apart
   and LPC is known to lock onto them)?
2. Native against native, same vowel (the model = another speaker): how often does the app still tell the tongue to
   move? (The lab's gate for the tones: right readings in range ≥ 95 %.)
3. Is the nearest vowel the right one (against the other speakers' medians)?

    python -I tools/pronunciation-lab/vowel_check.py
"""
from __future__ import annotations

import json
import math
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
import experiments as X  # noqa: E402
import fusion  # noqa: E402
import synth as S  # noqa: E402

SR = 16_000

# MARK: - The app's FormantTracker, VowelPlace and VowelGap, step by step

ORDER, WINDOW, HOP = 14, 400, 160


def levinson(r):
    p = len(r) - 1
    a = np.zeros(p + 1)
    a[0] = 1
    err = r[0]
    if err <= 0:
        return None
    for i in range(1, p + 1):
        acc = r[i] + sum(a[j] * r[i - j] for j in range(1, i))
        k = -acc / err
        nxt = a.copy()
        for j in range(1, i):
            nxt[j] = a[j] + k * a[i - j]
        nxt[i] = k
        a = nxt
        err *= 1 - k * k
        if err <= 0:
            return None
    return a


def frame_formants(raw, sr=SR, order=ORDER, sharp_bw=600.0, preemph=0.97, f2_rescue=None):
    n = len(raw)
    if n <= order + 1:
        return None
    pre = np.empty(n)
    pre[0] = raw[0]
    pre[1:] = raw[1:] - preemph * raw[:-1]
    x = pre * (0.54 - 0.46 * np.cos(2 * np.pi * np.arange(n) / (n - 1)))
    if float(np.dot(x, x)) <= 1e-9:
        return None
    r = np.array([np.dot(x[k:], x[:n - k]) for k in range(order + 1)])
    r[0] *= 1.0001
    a = levinson(r)
    if a is None:
        return None
    roots = np.roots(a)
    cands = []
    for z in roots:
        if z.imag <= 0:
            continue
        mag = abs(z)
        f = math.atan2(z.imag, z.real) * sr / (2 * math.pi)
        bw = -math.log(max(mag, 1e-9)) * sr / math.pi
        if 150 < f < 5000:
            cands.append((f, bw))
    cands.sort()
    sharp = [f for f, bw in cands if bw < sharp_bw]
    if f2_rescue and sharp and sharp[0] < 1300:
        # A back vowel's F2 sits close above F1 and its pole comes out wide: take the first pole above F1 under
        # `f2_rescue` Hz of bandwidth instead of skipping to F3.
        f1 = sharp[0]
        f2 = next((f for f, bw in cands if f1 + 150 < f < 3200 and bw < f2_rescue), None)
        if f2 is None:
            return None
        f3 = next((f for f, bw in cands if f > f2 + 200 and bw < 1500), None)
        return (f1, f2, f3) if f3 else None
    if len(sharp) < 2 or sharp[0] >= 1300 or sharp[1] >= 3200:
        return None
    f3 = next((f for f, bw in cands if f > sharp[1] + 200 and bw < 1500), None)
    if f3 is None:
        return None
    return sharp[0], sharp[1], f3


def formants(x, start, end, rate=SR, **kw):
    """The app's steps; `rate` other than 16 kHz first resamples (Praat analyses at twice the highest formant)."""
    if rate != SR:
        from fractions import Fraction
        from scipy.signal import resample_poly
        q = Fraction(rate, SR).limit_denominator(100)
        x = resample_poly(np.asarray(x, dtype=np.float64), q.numerator, q.denominator)
    window, hop = int(0.025 * rate), int(0.010 * rate)
    a, b = max(0, int(start * rate)), min(len(x), int(end * rate))
    if b - a < window:
        return None
    found = []
    s = a
    while s + window <= b:
        f = frame_formants(np.asarray(x[s:s + window], dtype=np.float64), sr=rate, **kw)
        if f:
            found.append(f)
        s += hop
    if not found:
        return None
    arr = np.array(found)
    return tuple(float(np.sort(arr[:, k])[len(arr) // 2]) for k in range(3))


def place(f):
    f1, f2, f3 = f
    return math.log2(f3 / max(f1, 50)), math.log2(f3 / max(f2, 50))


TOL = 0.3


def soft(d, tol):
    d = abs(d)
    return 1.0 if d <= tol else max(0.0, 1 - (d - tol) / (2 * tol))


def gap(learner, model):
    dc, db = learner[0] - model[0], learner[1] - model[1]
    score = round(100 * (soft(dc, TOL) + soft(db, TOL)) / 2)
    worst = max(((dc / TOL, "lower", "raise"), (db / TOL, "front", "back")), key=lambda m: abs(m[0]))
    fix = "none" if abs(worst[0]) <= 1 else (worst[1] if worst[0] > 0 else worst[2])
    return score, fix


# MARK: - The test

VOWELS = {  # app vowel → (onset, synth final)
    "a": ("m", "a"), "o": ("m", "o"), "e": ("", "e"), "i": ("y", "i"), "u": ("w", "u"), "ü": ("yu", "v"),
}
S.FINALS.setdefault("o", ([(0, S.V["o"])], None))
S.FINALS.setdefault("e", ([(0, S.V["e"])], None))


def frames(x):
    return fusion.frames(x, X.swiftf0_detect)


def measure(speakers=24, seed=21, variants=None):
    variants = variants or {"app": {}}
    rng = np.random.default_rng(seed)
    rows = []
    for n in range(speakers):
        spk = S.random_speaker(rng, f"S{n}", n % 2 == 0)
        for vowel, (onset, final) in VOWELS.items():
            for tone in (1, 2, 3, 4):
                x, truth = S.synthesize(spk, [(onset, final, tone)], [tone], rng)
                take = E.analyze_frames(frames(x), 1)
                t1, t2, t3 = (v * spk.formant_scale for v in S.V[final])
                for name, kw in variants.items():
                    f = None
                    if take is not None:
                        s = take.syllables[0]
                        d = s.end - s.start
                        f = formants(x, s.start + 0.3 * d, s.end - 0.3 * d, **kw)
                    rows.append(dict(variant=name, spk=n, female=spk.female, vowel=vowel, tone=tone, f=f,
                                     truth=(t1, t2, t3)))
    return rows


def report(rows, label):
    print(f"\n== {label}")
    measured = [r for r in rows if r["f"]]
    print(f"  measured {len(measured)}/{len(rows)}")
    for sex in (True, False):
        sub = [r for r in measured if r["female"] == sex]
        errs = np.array([[abs(r["f"][k] / r["truth"][k] - 1) for k in range(3)] for r in sub])
        miss = sum(1 for r in rows if r["female"] == sex and not r["f"])
        print(f"  {'female' if sex else 'male  '}: not measured {miss:3d}  |F1−truth| median {np.median(errs[:, 0]) * 100:5.1f}%"
              f"  F2 {np.median(errs[:, 1]) * 100:5.1f}%  F3 {np.median(errs[:, 2]) * 100:5.1f}%"
              f"  (>20 % off: F1 {np.mean(errs[:, 0] > 0.2) * 100:4.1f}%, F2 {np.mean(errs[:, 1] > 0.2) * 100:4.1f}%)")
    places = defaultdict(list)
    for r in measured:
        places[(r["vowel"], r["female"])].append(place(r["f"]))
    print("  tongue place: closeness / backness, median (female | male)")
    for v in VOWELS:
        fm = np.median(places[(v, True)], axis=0) if places[(v, True)] else (float("nan"),) * 2
        ml = np.median(places[(v, False)], axis=0) if places[(v, False)] else (float("nan"),) * 2
        print(f"    {v}: {fm[0]:.2f} / {fm[1]:.2f}  |  {ml[0]:.2f} / {ml[1]:.2f}")
    # Native against native: each take against each other speaker's take of the same vowel and tone.
    no_fix, scores, total = 0, [], 0
    by_vowel = defaultdict(lambda: [0, 0])
    for r in measured:
        for m in measured:
            if m["spk"] == r["spk"] or m["vowel"] != r["vowel"] or m["tone"] != r["tone"]:
                continue
            sc, fix = gap(place(r["f"]), place(m["f"]))
            total += 1
            no_fix += fix == "none"
            scores.append(sc)
            by_vowel[r["vowel"]][0] += fix == "none"
            by_vowel[r["vowel"]][1] += 1
    print(f"  native vs native (same vowel): no tongue correction {no_fix / total * 100:.1f}%  "
          f"(score ≥ 85: {np.mean(np.array(scores) >= 85) * 100:.1f}%)  by vowel: "
          + "  ".join(f"{v} {a / b * 100:.0f}%" for v, (a, b) in by_vowel.items()))
    # Nearest vowel against the other speakers' medians.
    right, n = 0, 0
    confusion = defaultdict(int)
    for r in measured:
        refs = {}
        for v in VOWELS:
            others = [place(m["f"]) for m in measured if m["vowel"] == v and m["spk"] != r["spk"]]
            if others:
                refs[v] = np.median(others, axis=0)
        p = np.array(place(r["f"]))
        best = min(refs, key=lambda v: float(np.sum((p - refs[v]) ** 2)))
        n += 1
        right += best == r["vowel"]
        if best != r["vowel"]:
            confusion[(r["vowel"], best)] += 1
    top = sorted(confusion.items(), key=lambda kv: -kv[1])[:5]
    print(f"  nearest vowel right {right / n * 100:.1f}%  most confused: "
          + ", ".join(f"{a}→{b} {c}" for (a, b), c in top))
    return dict(measured=len(measured), total=len(rows), no_fix=no_fix / total, nearest=right / n)


VARIANTS = {
    "app (16 kHz, order 14)": {},
    "16 kHz, order 18": {"order": 18},
    "Praat-like 10 kHz, order 10, pre-emphasis 50 Hz": {"rate": 10000, "order": 10, "preemph": 0.9691},
    "order 14 + F2 rescue (bw < 1200)": {"f2_rescue": 1200.0},
    "order 18 + F2 rescue (bw < 1200)": {"order": 18, "f2_rescue": 1200.0},
    "order 18 + F2 rescue (bw < 2000)": {"order": 18, "f2_rescue": 2000.0},
}


def main():
    rows = measure(variants=VARIANTS)
    out = {}
    for name in VARIANTS:
        out[name] = report([r for r in rows if r["variant"] == name], name)
    (HERE / "results").mkdir(exist_ok=True)
    (HERE / "results" / "vowel_check.json").write_text(json.dumps(out, indent=1))


if __name__ == "__main__":
    main()
