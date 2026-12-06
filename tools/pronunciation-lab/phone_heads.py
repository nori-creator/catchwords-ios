"""The consonant (声母) and vowel (韻母) judges for the phone: the logistic heads of `phone_ai.py` on Chinese HuBERT
layer 10, trained on every speaker, with each sound's line set on speakers held out — written for the app.

  <out>       PhoneEar.json — per head (initial: the syllable's first two thirds, final: all three) its classes, the
              scaler (mean, scale), the weights and biases (float32, base64, little-endian), and per class the line
              of log P(that sound) under which 5 % of natives' right syllables fall (null with fewer than 25 natives).
  <fixture>   PhoneEarFixture.json — for `PhoneEarTests`: a few syllables' inputs and the log-probabilities this
              script gives for them, frames cut into thirds the way `tone_ai.extract` cuts them, and every pinyin
              syllable of the data with its (initial, final) as `phone_ai.split` names them (the app's spelling: ü).

The frames come from `build_hubert_coreml.py` (ChineseHuBERT10) on the phone; the heads are the same numbers either
side, so `PhoneEarTests` checks the arithmetic, and the lab (「音を変える」) checks the judgement on Taiwanese voices.

With `--taiwan <cv tone_features.npz>` (Common Voice zh-TW, speakers born in Taiwan, CC0; `cv_prepare.py`) the heads
learn from both, and each sound's line is set on the held-out Taiwanese natives (5 folds by speaker on each side; a
sound with fewer than 25 Taiwanese natives takes its line from all held-out natives). Trained on mainland voices only,
the heads told 11–13 % of Taiwanese natives' right syllables they were wrong (zh/ch/sh 18 %, -eng/-ing 22 %, o 21 %;
`cv_phones.py`). The fixture's syllables stay AISHELL-3's: nothing taken from one Common Voice clip is written out.

    python -I phone_heads.py <tone_features.npz> <PhoneEar.json> <PhoneEarFixture.json> [--taiwan <cv features.npz>]
"""
from __future__ import annotations

import base64
import json
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import phone_ai as P  # noqa: E402
import tone_ai as T  # noqa: E402

LAYER = 10
DIMS = 768
C = 0.02
HEADS = {"initial": 2, "final": 3}
MIN_CLASS = 30
MIN_LINE = 25


def b64(a) -> str:
    return base64.b64encode(np.ascontiguousarray(a, dtype="<f4").tobytes()).decode()


def app_base(pinyin: str) -> str:
    """AISHELL's spelling → the app's: v is ü (lü, nüe), and after j/q/x/y it is written u (ju, yue)."""
    s = pinyin.rstrip("012345")
    if s[:1] in "jqxy":
        return s.replace("v", "u")
    return s.replace("v", "ü")


def make():
    from sklearn.linear_model import LogisticRegression
    from sklearn.pipeline import make_pipeline
    from sklearn.preprocessing import StandardScaler

    return make_pipeline(StandardScaler(), LogisticRegression(C=C, max_iter=2000))


def log_probs(model, X: np.ndarray) -> np.ndarray:
    """The same arithmetic as `PhoneEar.logProbabilities` (float64 here, float32 weights there)."""
    sc, lr = model.named_steps["standardscaler"], model.named_steps["logisticregression"]
    z = (X - sc.mean_) / sc.scale_
    logits = z @ lr.coef_.T + lr.intercept_
    logits -= logits.max(axis=1, keepdims=True)
    return logits - np.log(np.exp(logits).sum(axis=1, keepdims=True))


def main():
    d = np.load(sys.argv[1])
    out, fixture_path = Path(sys.argv[2]), Path(sys.argv[3])
    taiwan = np.load(sys.argv[sys.argv.index("--taiwan") + 1]) if "--taiwan" in sys.argv else None
    H = d[f"hubert{LAYER}"].astype(np.float32)
    fold = T.folds(d["spk"])
    mainland = len(H)
    pinyin = list(d["pinyin"])
    if taiwan is not None:
        H = np.vstack([H, taiwan[f"hubert{LAYER}"].astype(np.float32)])
        fold = np.concatenate([fold, T.folds(taiwan["spk"])])
        pinyin += list(taiwan["pinyin"])
    is_tw = np.arange(len(H)) >= mainland
    parts = [P.split(p) for p in pinyin]
    rng = np.random.default_rng(3)
    heads, fixture = {}, {"syllables": [], "parts": []}
    seen = {}
    for p, (ini, fin) in zip(d["pinyin"], parts[:mainland]):
        seen.setdefault(app_base(p), (ini, fin))
    fixture["parts"] = [[b, i, f] for b, (i, f) in sorted(seen.items())]
    picks = rng.choice(mainland, 6, replace=False)
    for name, n in HEADS.items():
        y = np.array([a if name == "initial" else b for a, b in parts])
        keep = np.isin(y, [c for c in set(y) if (y == c).sum() >= MIN_CLASS])
        classes = sorted(set(y[keep]))
        X, yk, fk, tk = H[keep][:, : n * DIMS], y[keep], fold[keep], is_tw[keep]
        held = np.zeros((len(yk), len(classes)))
        for f in range(5):
            m = make().fit(X[fk != f], yk[fk != f])
            assert list(m.classes_) == classes
            held[fk == f] = m.predict_proba(X[fk == f])
        logp = np.log(held + 1e-9)
        lines, natives = [], []
        for i, c in enumerate(classes):
            right = yk == c
            if tk.any() and (right & tk).sum() >= MIN_LINE:
                right = right & tk
            natives.append(int(right.sum()))
            lines.append(round(float(np.quantile(logp[right, i], 0.05)), 4) if right.sum() >= MIN_LINE else None)
        judged = tk if tk.any() else np.ones(len(yk), bool)
        accuracy = float((np.array(classes)[held[judged].argmax(1)] == yk[judged]).mean())
        print(f"{name}: {len(classes)} sounds, held-out accuracy {accuracy:.3f}"
              + (" (Taiwanese speakers)" if tk.any() else ""), flush=True)
        model = make().fit(X, yk)
        assert list(model.classes_) == classes
        sc, lr = model.named_steps["standardscaler"], model.named_steps["logisticregression"]
        heads[name] = dict(thirds=n, classes=classes, mean=b64(sc.mean_), scale=b64(sc.scale_),
                           weights=b64(lr.coef_), bias=[round(float(v), 6) for v in lr.intercept_], lines=lines,
                           natives=natives, heldOutAccuracy=round(accuracy, 4))
        for k in picks:
            x = H[k][: n * DIMS].astype(np.float64)
            fixture["syllables"].append(dict(head=name, pinyin=str(d["pinyin"][k]), input=b64(H[k][: n * DIMS]),
                                             logProbabilities=[round(float(v), 4) for v in log_probs(model, x[None])[0]]))
    ear = dict(model=f"ChineseHuBERT{LAYER}", layer=LAYER, dims=DIMS, frameSeconds=0.02, frameOffset=0.0125,
               source="AISHELL-3 (Apache-2.0)"
               + (", Common Voice zh-TW speakers born in Taiwan (CC0)" if taiwan is not None else "")
               + ", TencentGameMate/chinese-hubert-base (MIT)", heads=heads)
    out.write_text(json.dumps(ear, ensure_ascii=False, separators=(",", ":")))
    # Thirds: random frames, a span, and the 3 means `tone_ai.extract` would take.
    frames = rng.normal(size=(30, 4)).astype(np.float32)
    centers = 0.02 * np.arange(len(frames)) + 0.0125
    spans = []
    for start, end in [(0.11, 0.47), (0.0, 0.05), (0.3, 0.33), (0.5, 0.9)]:
        sel = np.where((centers >= start) & (centers < end))[0]
        spans.append(dict(start=start, end=end,
                          thirds=None if len(sel) < 2 else [round(float(v), 6) for v in T.thirds(frames[sel])]))
    fixture["frames"] = [[round(float(v), 6) for v in row] for row in frames]
    fixture["spans"] = spans
    fixture_path.write_text(json.dumps(fixture, ensure_ascii=False, separators=(",", ":")))
    print(f"wrote {out} ({out.stat().st_size / 1e3:.0f} kB) and {fixture_path} ({fixture_path.stat().st_size / 1e3:.0f} kB)")


if __name__ == "__main__":
    main()
