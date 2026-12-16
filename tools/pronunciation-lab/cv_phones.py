"""Does the AI ear (Chinese HuBERT + the heads of `phone_heads.py`, learned on mainland voices) hold on Taiwanese
voices — and the tone judges with it?

Trained on AISHELL-3 (mainland, Apache 2.0) the way `phone_heads.py` ships it (layer 10, logistic, C = 0.02; the
initial reads the syllable's first two thirds, the final all three; each sound's line where 5 % of held-out natives'
right syllables fall), then run on Common Voice zh-TW syllables of speakers born in Taiwan (`cv_prepare.py`,
`align_aishell.py`, `tone_ai.py extract`). Per head:

1. Natives: the share of Taiwanese natives' right syllables under the line, per sound. Taiwanese speakers often say
   zh/ch/sh close to z/c/s and -ing/-eng close to -in/-en (the review gate already lets those pass), so those sounds
   are reported apart: a judge that marks them wrong would tell Taiwanese people their own speech is wrong.
2. Mistakes: of Taiwanese natives' syllables with the sound a learner says instead, the share under the wanted
   sound's line (`phone_ai.INITIAL_PAIRS` / `FINAL_PAIRS`).
3. Adapted: AISHELL-3 plus the other Taiwanese speakers (5 folds by Taiwanese speaker), the line set on held-out
   Taiwanese natives — what training on Taiwanese voices buys.

Tones: a HuBERT judge (layer 10, logistic) and a pitch judge (the app's pitch track, `tone_ai.pitch_features`), the
same three questions. 一 and 不 are left out (the readings write their dictionary tone, speakers say the changed one),
as are the 3 + 3 pairs `tone_ai.syllables` drops.

    python -I cv_phones.py <aishell tone_features.npz> <cv tone_features.npz>
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import phone_ai as P  # noqa: E402
import tone_ai as T  # noqa: E402

LAYER, DIMS, C = 10, 768, 0.02
HEADS = {"initial": 2, "final": 3}
MERGED = {"initial": ["zh", "ch", "sh", "z", "c", "s", "r", "l", "n", "f", "h"],
          "final": ["eng", "en", "ing", "in", "ang", "an", "e", "uo", "o", "v", "-i(zh)", "-i(z)"]}


def make_lr(c):
    from sklearn.linear_model import LogisticRegression
    from sklearn.pipeline import make_pipeline
    from sklearn.preprocessing import StandardScaler
    return lambda: make_pipeline(StandardScaler(), LogisticRegression(C=c, max_iter=2000))


def make_mlp():
    from sklearn.neural_network import MLPClassifier
    from sklearn.pipeline import make_pipeline
    from sklearn.preprocessing import StandardScaler
    return make_pipeline(StandardScaler(), MLPClassifier((128,), alpha=1e-3, max_iter=300, early_stopping=True,
                                                        random_state=0))


def proba(model, X, classes):
    out = np.zeros((len(X), len(classes)))
    idx = [classes.index(c) for c in model.classes_]
    out[:, idx] = model.predict_proba(X)
    return out


def lines_of(logp, y, classes, min_n=25):
    return {c: float(np.quantile(logp[y == c, i], 0.05)) for i, c in enumerate(classes) if (y == c).sum() >= min_n}


def numbers(Pr, y, classes, lines, pairs, min_n=25):
    logp = np.log(Pr + 1e-9)
    index = {c: i for i, c in enumerate(classes)}
    have = np.isin(y, list(lines))
    flagged = {c: dict(share=round(float(np.mean(logp[y == c, index[c]] < lines[c])), 3), n=int((y == c).sum()))
               for c in classes if c in lines and (y == c).sum() >= min_n}
    overall = float(np.mean([logp[k, index[y[k]]] < lines[y[k]] for k in np.where(have)[0]])) if have.any() else None
    heard_as = {}
    for c in classes:
        if (y == c).sum() >= min_n:
            top = np.array(classes)[Pr[y == c].argmax(1)]
            vals, cnt = np.unique(top, return_counts=True)
            order = np.argsort(-cnt)[:3]
            heard_as[c] = {str(vals[k]): round(float(cnt[k] / cnt.sum()), 3) for k in order}
    caught = {}
    for want, said in pairs:
        if want in lines and said in index and (y == said).sum() >= min_n:
            caught[f"{want}<-{said}"] = dict(share=round(float(np.mean(logp[y == said, index[want]] < lines[want])), 3),
                                             n=int((y == said).sum()))
    known = np.isin(y, classes)
    acc = float(np.mean(np.array(classes)[Pr[known].argmax(1)] == y[known]))
    mean_caught = float(np.mean([v["share"] for v in caught.values()])) if caught else None
    return dict(accuracy=round(acc, 4), natives_flagged=round(overall, 4) if overall is not None else None,
                mean_caught=round(mean_caught, 4) if mean_caught is not None else None,
                flagged=flagged, heard_as=heard_as, caught=caught)


def judge(name, Xa, ya, sa, Xc, yc, sc, classes, pairs, make):
    """Mainland held-out, shipped (all mainland) on Taiwan, and adapted (mainland + other Taiwanese speakers)."""
    fa = T.folds(sa)
    held = np.zeros((len(ya), len(classes)))
    for f in range(5):
        held[fa == f] = proba(make().fit(Xa[fa != f], ya[fa != f]), Xa[fa == f], classes)
    line = lines_of(np.log(held + 1e-9), ya, classes)
    shipped = make().fit(Xa, ya)
    out = {"mainland_held_out": numbers(held, ya, classes, line, pairs),
           "shipped_on_taiwan": numbers(proba(shipped, Xc, classes), yc, classes, line, pairs)}
    fc = T.folds(sc)
    adapted = np.zeros((len(yc), len(classes)))
    for f in range(5):
        X = np.vstack([Xa, Xc[fc != f]])
        y = np.concatenate([ya, yc[fc != f]])
        adapted[fc == f] = proba(make().fit(X, y), Xc[fc == f], classes)
    line_tw = lines_of(np.log(adapted + 1e-9), yc, classes)
    out["adapted_at_mainland_line"] = numbers(adapted, yc, classes, line, pairs)
    out["adapted_on_taiwan"] = numbers(adapted, yc, classes, line_tw, pairs)
    for k, r in out.items():
        print(f"{name:8s} {k:26s} right {r['accuracy'] * 100:5.1f}%  natives flagged "
              f"{(r['natives_flagged'] or 0) * 100:5.1f}%  mistakes caught {(r['mean_caught'] or 0) * 100:5.1f}%",
              flush=True)
    return out


def main():
    a, c = np.load(sys.argv[1]), np.load(sys.argv[2])
    results = {}
    for name, n in HEADS.items():
        ya = np.array([p[0] if name == "initial" else p[1] for p in map(P.split, a["pinyin"])])
        yc = np.array([p[0] if name == "initial" else p[1] for p in map(P.split, c["pinyin"])])
        classes = sorted(k for k in set(ya) if (ya == k).sum() >= 30)
        ka, kc = np.isin(ya, classes), np.isin(yc, classes)
        Xa = a[f"hubert{LAYER}"][ka][:, : n * DIMS].astype(np.float32)
        Xc = c[f"hubert{LAYER}"][kc][:, : n * DIMS].astype(np.float32)
        pairs = P.INITIAL_PAIRS if name == "initial" else P.FINAL_PAIRS
        r = judge(name, Xa, ya[ka], a["spk"][ka], Xc, yc[kc], c["spk"][kc], classes, pairs, make_lr(C))
        for k, v in r.items():
            print(f"   {k}: " + " ".join(f"{s}:{v['flagged'][s]['share'] * 100:.0f}%" for s in MERGED[name]
                                         if s in v["flagged"]), flush=True)
        results[name] = r

    # Tones: leave out 一 and 不 (dictionary tone written, changed tone said) and syllables without a pitch track.
    def tone_rows(d):
        ok = ~np.isnan(d["pitch"]).any(axis=1) & ~np.isin(d["char"], ["一", "不"])
        return ok, d["tone"][ok].astype(str), d["spk"][ok]
    oa, ta, sa = tone_rows(a)
    oc, tc, sc = tone_rows(c)
    tones = ["1", "2", "3", "4", "5"]
    pairs = [(w, s) for w in tones for s in tones if w != s]
    print("tones mainland", {t: int((ta == t).sum()) for t in tones}, "Taiwan", {t: int((tc == t).sum()) for t in tones})
    results["tone HuBERT"] = judge("tone HuB", a[f"hubert{LAYER}"][oa].astype(np.float32), ta, sa,
                                   c[f"hubert{LAYER}"][oc].astype(np.float32), tc, sc, tones, pairs, make_lr(C))
    results["tone pitch"] = judge("tone pit", a["pitch"][oa], ta, sa, c["pitch"][oc], tc, sc, tones, pairs, make_mlp)
    for k in ("tone HuBERT", "tone pitch"):
        for s, v in results[k].items():
            print(f"   {k} {s}: " + " ".join(f"{t}:{v['flagged'][t]['share'] * 100:.0f}%" for t in tones
                                             if t in v["flagged"]), flush=True)
    (HERE / "results").mkdir(exist_ok=True)
    (HERE / "results" / "cv_phones.json").write_text(json.dumps(results, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
