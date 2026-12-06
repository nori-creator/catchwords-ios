"""Near misses on real voices: does each tone judge notice a tone that is *almost* right, and does its score climb
as the learner gets closer?

The label-swap test in `tone_ai.py` only asks about whole wrong tones. Learners mostly make smaller errors (a 2nd
tone that does not rise enough, a 4th tone that falls too little, a 1st tone that sits too low, a 3rd tone that does
not go low). Here a native syllable's pitch is bent toward each error by a share `a` (0, 25, 50, 75, 100 %) with the
WORLD vocoder, everything else in the voice untouched, and both judges score the result:

- T1 too low: the syllable moves down by a × 4 semitones.
- T2 does not rise: the contour is pulled toward its own starting height (a = 1: flat at the start).
- T3 not low: the syllable moves up by a × 4 semitones.
- T4 does not fall: the contour is pulled toward its own starting height (a = 1: flat and high).

a = 0 is the same syllable through the vocoder with its own pitch: how often each judge flags it is its false alarm
on vocoded speech, so the comparison stays fair if the vocoder itself bothers one judge more than the other.

The judges are trained on the natural syllables of the other folds' speakers (they never heard these speakers), and
the line for each wanted tone is the one from the natural syllables where 5 % of correct natives fall under it.

    python -I tone_ai_morph.py <aishell3 dir> <aligned.jsonl> <hubert dir> <features.npz> <layer> [per tone] [out.json]
"""
from __future__ import annotations

import json
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np
from scipy.io import wavfile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import tone_ai as T  # noqa: E402

SR = 16_000
SHARES = [0.0, 0.25, 0.5, 0.75, 1.0]
SHIFT_ST = 4.0
PAD = 0.8          # seconds of the utterance kept on each side of the syllable


def bend(f0: np.ndarray, times: np.ndarray, start: float, end: float, tone: int, a: float) -> np.ndarray:
    out = f0.copy()
    inside = (times >= start) & (times < end) & (f0 > 0)
    if not inside.any() or a == 0:
        return out
    st = 12 * np.log2(f0[inside])
    if tone in (1, 3):
        new = st + (-SHIFT_ST if tone == 1 else SHIFT_ST) * a
    else:
        head = np.median(st[:3])
        new = head + (1 - a) * (st - head)
    # 15 ms ramps at both ends so the bend does not click at the syllable's edges.
    t = times[inside]
    w = np.clip(np.minimum(t - start, end - t) / 0.015, 0, 1)
    out[inside] = 2 ** ((st + w * (new - st)) / 12)
    return out


def main():
    import pyworld as pw
    from sklearn.linear_model import LogisticRegression
    from sklearn.neural_network import MLPClassifier
    from sklearn.pipeline import make_pipeline
    from sklearn.preprocessing import StandardScaler

    root, aligned, model_dir, feats = map(Path, sys.argv[1:5])
    layer = int(sys.argv[5])
    per_tone = int(sys.argv[6]) if len(sys.argv) > 6 else 40
    out = Path(sys.argv[7]) if len(sys.argv) > 7 else None

    d = np.load(feats)
    ok = ~np.isnan(d["pitch"]).any(axis=1)
    y, spk = d["tone"][ok], d["spk"][ok]
    fold = T.folds(spk)
    H, Pf = d[f"hubert{layer}"][ok].astype(np.float32), d["pitch"][ok]
    test_fold = 0
    tr = fold != test_fold
    judges = {
        "pitch": (make_pipeline(StandardScaler(), MLPClassifier((128,), alpha=1e-3, max_iter=300, early_stopping=True,
                                                                random_state=0)).fit(Pf[tr], y[tr]), "pitch"),
        f"HuBERT {layer}": (make_pipeline(StandardScaler(), LogisticRegression(C=0.02, max_iter=2000))
                            .fit(H[tr], y[tr]), "hubert"),
    }
    # Lines from the natural syllables (out of fold), per judge and wanted tone.
    lines = {}
    for name, (m, kind) in judges.items():
        Xall = Pf if kind == "pitch" else H
        P = T.cross_probs(Xall, y, fold, (lambda m=m: __import__("sklearn").base.clone(m)))
        lines[name] = {w: float(np.quantile(np.log(P[y == w, w - 1] + 1e-9), 0.05)) for w in T.TONES}
    print("lines", lines, flush=True)

    test_spk = set(spk[fold == test_fold])
    utts = [u for u in T.syllables(aligned) if u["spk"] in test_spk]
    run = T.hubert_runner(model_dir)

    # The speaker's own range, as in tone_ai.extract (every voiced frame of every syllable they said).
    spk_st = defaultdict(list)
    for u in utts:
        _, x = wavfile.read(root / "test" / "wav" / u["spk"] / u["utt"])
        times, hz, _ = T.pitch_track(x.astype(np.float64) / 32768)
        for k in u["keep"]:
            s = u["syllables"][k]
            v = hz[(times >= s["start"]) & (times < s["end"]) & ~np.isnan(hz)]
            spk_st[u["spk"]].extend(12 * np.log2(v / 100.0))
    ref = {s: (np.median(v), max(1.0, np.std(v))) for s, v in spk_st.items()}

    rng = np.random.default_rng(11)
    picks = defaultdict(list)
    order = rng.permutation(len(utts))
    for i in order:
        u = utts[i]
        for k in u["keep"]:
            s = u["syllables"][k]
            tone = int(s["pinyin"][-1])
            if tone in (1, 2, 3, 4) and len(picks[tone]) < per_tone and s["end"] - s["start"] >= 0.12:
                picks[tone].append((u, s))
                break

    scores = defaultdict(lambda: defaultdict(list))   # judge -> (tone, a) -> [log p(wanted)]
    for tone, items in picks.items():
        for u, s in items:
            _, x = wavfile.read(root / "test" / "wav" / u["spk"] / u["utt"])
            x = x.astype(np.float64) / 32768
            a0 = max(0, int((s["start"] - PAD) * SR))
            b0 = min(len(x), int((s["end"] + PAD) * SR))
            chunk = x[a0:b0]
            start, end = s["start"] - a0 / SR, s["end"] - a0 / SR
            f0, tpos = pw.harvest(chunk, SR, f0_floor=60, f0_ceil=650, frame_period=5)
            sp = pw.cheaptrick(chunk, f0, tpos, SR)
            ap = pw.d4c(chunk, f0, tpos, SR)
            for a in SHARES:
                y_ = pw.synthesize(bend(f0, tpos, start, end, tone, a), sp, ap, SR, frame_period=5)[:len(chunk)]
                layers = run(y_.astype(np.float32))
                L = layers[T.LAYERS.index(layer)]
                centers = 0.02 * np.arange(len(L)) + 0.0125
                sel = np.where((centers >= start) & (centers < end))[0]
                if len(sel) < 2:
                    continue
                hub = T.thirds(L[sel])[None]
                times, hz, db = T.pitch_track(y_)
                inside = (times >= start) & (times < end)
                pf = T.pitch_features(dict(t=times[inside] - start, hz=hz[inside], db=db[inside] - np.nanmax(db)),
                                      *ref[u["spk"]])[None]
                for name, (m, kind) in judges.items():
                    feat = pf if kind == "pitch" else hub
                    if np.isnan(feat).any():
                        lp = -20.0   # no pitch track at all: the pitch judge cannot pass it
                    else:
                        lp = float(np.log(m.predict_proba(feat)[0, tone - 1] + 1e-9))
                    scores[name][(tone, a)].append(lp)
        print(f"tone {tone}: {len(items)} syllables done", flush=True)

    result = {}
    for name in judges:
        result[name] = {}
        for tone in (1, 2, 3, 4):
            row = {}
            for a in SHARES:
                v = np.array(scores[name][(tone, a)])
                row[f"{int(a * 100)}%"] = dict(p_wanted=round(float(np.exp(v).mean()), 3),
                                               flagged=round(float((v < lines[name][tone]).mean()), 3), n=len(v))
            result[name][f"T{tone}"] = row
            print(f"{name:10s} T{tone}  " + "  ".join(f"{k}: p {r['p_wanted']:.2f} flag {r['flagged']:.2f}"
                                                     for k, r in row.items()), flush=True)
    if out:
        out.write_text(json.dumps(dict(lines=lines, result=result), ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
