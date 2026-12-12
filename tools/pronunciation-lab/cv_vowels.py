"""Does the vowel judge (VowelJudge, learned on mainland voices) hold on Taiwanese voices?

Trained on AISHELL-3 (mainland, Apache 2.0) exactly as `vowel_ai.py export` ships it, then run on Common Voice zh-TW
syllables of speakers born in Taiwan (`cv_prepare.py`, aligned by `align_aishell.py`). The questions, in the order
that decides whether 母音 can leave 「準備中」:

1. Natives: what share of Taiwanese natives' right vowels falls under the shipped line (5 % on mainland voices)?
   A judge that tells Taiwanese people their own vowels are wrong cannot ship.
2. Mistakes: of Taiwanese natives' syllables with the vowel a learner says instead (a native's ü scored as if the word
   wanted i), what share falls under the line — the mistakes it would catch.
3. Adapted: the same network trained on AISHELL-3 plus Taiwanese speakers (5-fold by Taiwanese speaker: the judged
   speaker is never in training), with the line set on held-out Taiwanese natives.

    python -I cv_vowels.py <aishell3 dir> <aishell aligned.jsonl> <cv dir> <cv aligned.jsonl>
"""
from __future__ import annotations

import json
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import vowel_ai as A  # noqa: E402
import vowel_real as R  # noqa: E402

VOWELS = A.VOWELS


def make():
    from sklearn.neural_network import MLPClassifier
    return MLPClassifier((64,), alpha=1e-3, max_iter=600, random_state=0)


def proba_of(model, scaler, X):
    p = np.zeros((len(X), len(VOWELS)))
    p[:, model.classes_] = model.predict_proba(scaler.transform(X))
    return p


def rates(p, y, line):
    native = p[np.arange(len(y)), y]
    per_vowel = {v: float(np.mean(native[y == i] < line)) for i, v in enumerate(VOWELS) if np.any(y == i)}
    caught = {}
    for target, said in R.MISTAKES:
        ti, si = VOWELS.index(target), VOWELS.index(said)
        if np.any(y == si):
            caught[f"{target}←{said}"] = float(np.mean(p[y == si, ti] < line))
    return dict(accuracy=float(np.mean(p.argmax(1) == y)), natives_flagged=float(np.mean(native < line)),
                natives_flagged_by_vowel=per_vowel, caught=caught,
                mean_caught=float(np.mean(list(caught.values()))) if caught else None)


def main():
    from sklearn.model_selection import GroupKFold
    from sklearn.preprocessing import StandardScaler

    a_root, a_aligned, c_root, c_aligned = (Path(p) for p in sys.argv[1:5])
    Xa, ya, sa, _ = A.collect(a_root, a_aligned)
    Xc, yc, sc_, _ = A.collect(c_root, c_aligned)
    Xa, Xc = Xa[:, :121], Xc[:, :121]
    count = lambda y: {v: int((y == i).sum()) for i, v in enumerate(VOWELS)}  # noqa: E731
    print("mainland", len(ya), "syllables", len(set(sa)), "speakers", count(ya))
    print("Taiwan  ", len(yc), "syllables", len(set(sc_)), "speakers", count(yc))

    # 1–2. The shipped judge: the line from mainland held-out natives, the network from every mainland syllable.
    held = np.zeros((len(ya), len(VOWELS)))
    for tr, te in GroupKFold(5).split(Xa, ya, sa):
        s = StandardScaler().fit(Xa[tr])
        held[te] = proba_of(make().fit(s.transform(Xa[tr]), ya[tr]), s, Xa[te])
    line = float(np.quantile(held[np.arange(len(ya)), ya], 0.05))
    s = StandardScaler().fit(Xa)
    shipped = make().fit(s.transform(Xa), ya)
    out = {"line": line, "mainland_held_out": rates(held, ya, line),
           "shipped_on_taiwan": rates(proba_of(shipped, s, Xc), yc, line)}

    # 3. Adapted: mainland + other Taiwanese speakers; line from the held-out Taiwanese natives.
    p = np.zeros((len(yc), len(VOWELS)))
    for tr, te in GroupKFold(5).split(Xc, yc, sc_):
        X = np.vstack([Xa, Xc[tr]])
        y = np.concatenate([ya, yc[tr]])
        s2 = StandardScaler().fit(X)
        p[te] = proba_of(make().fit(s2.transform(X), y), s2, Xc[te])
    line_tw = float(np.quantile(p[np.arange(len(yc)), yc], 0.05))
    out["adapted_on_taiwan"] = dict(line=line_tw, **rates(p, yc, line_tw))
    out["adapted_at_shipped_line"] = rates(p, yc, line)

    for k in ("mainland_held_out", "shipped_on_taiwan", "adapted_at_shipped_line", "adapted_on_taiwan"):
        r = out[k]
        print(f"{k:26s} vowel right {r['accuracy'] * 100:5.1f}%  natives flagged {r['natives_flagged'] * 100:5.1f}%  "
              f"mistakes caught {(r['mean_caught'] or 0) * 100:5.1f}%  "
              + " ".join(f"{v}:{x * 100:.0f}%" for v, x in r["natives_flagged_by_vowel"].items())
              + "  | " + " ".join(f"{m} {x * 100:.0f}%" for m, x in r["caught"].items()))
    (HERE / "results").mkdir(exist_ok=True)
    (HERE / "results" / "cv_vowels.json").write_text(json.dumps(out, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
