"""How close is the measured breath (VOT) to the truth of the synthetic voice, for ways of finding where the voice
starts? The app uses "bounded" (consonants.onset / ConsonantMeasure.onset).

    python -I tools/pronunciation-lab/vot_accuracy.py
"""
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import consonants as C, engine as E, improvement as I, synth as S  # noqa: E402,E401
SR = 16000
KIND = {"p": "asp", "t": "asp", "k": "asp", "q": "asp", "ch": "asp", "c": "asp",
        "b": "unasp", "d": "unasp", "g": "unasp", "j": "unasp", "zh": "unasp", "z": "unasp"}
UNASPIRATE = {"t": "d", "ch": "zh", "k": "g", "p": "b", "q": "j", "c": "z"}

def periodic(x, s):
    w = x[max(0, s):max(0, s) + 400]
    if len(w) < 400: return None
    w = w - w.mean()
    ac = np.correlate(w, w, "full")[len(w) - 1:]
    if ac[0] <= 0: return 0.0
    return float((ac / ac[0])[int(SR / 400):int(SR / 65)].max())

def refine(x, coarse, earliest, centered=False, smooth=0, search=0.03):
    lo = C._envelope_db(x, (60, 500))
    if smooth:
        lo = np.array([lo[i:i + smooth + 1].max() for i in range(len(lo))])
    start = max(0, int((coarse - search) / 0.002), int(np.ceil(earliest / 0.002 - 1e-9)))
    end = min(len(lo), int((coarse + search) / 0.002))
    if end <= start: return coarse
    target = float(np.max(lo[start:min(len(lo), end + 25)]))
    for i in range(start, end):
        if lo[i] < target - 15: continue
        s = i * 32 + 40 - 200 if centered else i * 32
        p = periodic(x, s)
        if p is None: break
        if p >= 0.5: return i * 0.002
    return coarse

VARIANTS = {
    "old (no bound)": dict(bound=False),
    "bounded": dict(bound=True),
    "bounded+smooth3": dict(bound=True, smooth=3),
    "bounded+centered": dict(bound=True, centered=True),
    "bounded+centered+smooth3": dict(bound=True, centered=True, smooth=3),
}

def onset(x, window, coarse, v):
    voice = refine(x, coarse, window if v["bound"] else 0.0, v.get("centered", False), v.get("smooth", 0))
    a, b = int(max(0.0, window) * SR), int(voice * SR)
    if b - a < int(0.008 * SR): return None
    hf = C._envelope_db(np.concatenate([x[a:b], np.zeros(80)]), (1500, 7900))
    if hf.size == 0: return None
    floor, peak = float(np.percentile(hf, 10)), float(hf.max())
    if peak - floor < 10: return None
    above = np.nonzero(hf > floor + 0.5 * (peak - floor))[0]
    return (voice - (a + above[0] * 32) / SR) * 1000

def main(speakers=12, seed=5):
    rng = np.random.default_rng(seed)
    words = dict(S.WORDS)
    err = defaultdict(lambda: defaultdict(list))     # variant -> (kind,pos) -> measured - true
    meas = defaultdict(lambda: defaultdict(list))    # variant -> (kind,pos) -> measured (None kept)
    mistakes = defaultdict(list)
    for n in range(speakers):
        spk = S.random_speaker(rng, f"S{n}", n % 2 == 0)
        jobs = [(w, list(s), None) for w, s in S.WORDS]
        for w, k in [("地圖", 1), ("珍珠奶茶", 3)]:
            syls = list(words[w]); ini, fin, tone = syls[k]; syls[k] = (UNASPIRATE[ini], fin, tone)
            jobs.append((w, syls, k))
        for w, syls, mk in jobs:
            x, truth = S.synthesize(spk, syls, [t for _, _, t in syls], rng)
            take = E.analyze_frames(I.frames(x), len(syls))
            if take is None: continue
            for k, s in enumerate(take.syllables):
                ini = syls[k][0]
                if ini not in KIND: continue
                window = take.syllables[k - 1].end if k else max(0.0, s.start - 0.35)
                gap = truth.gaps[k]
                true = (gap[1] - gap[0]) * 1000 if gap else None
                pos = "medial" if k else "initial"
                for name, v in VARIANTS.items():
                    m = onset(x, window, s.start, v)
                    if mk is not None:
                        if k == mk: mistakes[name].append(m)
                        continue
                    meas[name][(KIND[ini], pos)].append(m)
                    if m is not None and true is not None:
                        err[name][(KIND[ini], pos)].append(m - true)
        print("speaker", n, file=sys.stderr)
    for name in VARIANTS:
        print(f"\n== {name}")
        for key in sorted(meas[name]):
            e = np.array(err[name][key]); ms = meas[name][key]
            none = sum(m is None for m in ms)
            print(f"  {key[0]:5s} {key[1]:7s} n={len(ms):3d} unheard={none:2d}  error median {np.median(e):+5.1f} ms  |err| p90 {np.percentile(np.abs(e), 90):5.1f}  >10ms {np.mean(np.abs(e) > 10) * 100:4.1f}%")
        asp = [m for key in meas[name] if key[0] == "asp" for m in meas[name][key]]
        un = [m for key in meas[name] if key[0] == "unasp" for m in meas[name][key]]
        def rate(t):
            a = np.mean([m is not None and m >= t for m in asp]); u = np.mean([m is None or m < t for m in un])
            return a, u
        best = max(range(15, 70), key=lambda t: sum(rate(t)))
        a, u = rate(best)
        mm = mistakes[name]
        caught = np.mean([m is None or m < best for m in mm])
        print(f"  line {best} ms: aspirated {a * 100:.1f}%  unaspirated {u * 100:.1f}%  medial mistake caught {caught * 100:.1f}% (unheard {sum(m is None for m in mm)}/{len(mm)}, measured median {np.median([m for m in mm if m is not None]):.0f} ms)")


if __name__ == "__main__":
    main()
