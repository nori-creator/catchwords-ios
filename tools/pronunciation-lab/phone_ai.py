"""The AI layer for consonants and vowels: does a frozen Chinese HuBERT with a small judge tell apart the sounds
Japanese speakers mix up, on voices it never heard?

The app measures one consonant feature today (the breath of p/t/k/q/ch/c, `ConsonantMeasure`) and shows vowels as
「準備中」. Top pronunciation apps judge every sound with a speech model (GOP: how likely the model thinks the sound is
the one the word wants). This measures that for Mandarin initials (声母) and finals (韻母), with the syllables of
`tone_ai.py extract` (AISHELL-3, 212 native speakers, the 3 thirds of a HuBERT layer).

The test, as in the vowel lab and `tone_ai.py`: per wanted sound, the line where 5 % of natives' correct syllables
fall under it; then the share of syllables with the sound a learner says instead (a native's z judged as if the word
wanted zh) that falls under it — the confusions learners from Japan make most (Tsukada et al., Chen 2013, Hao 2012):

- 声母: zh/ch/sh ↔ z/c/s and ↔ j/q/x, r ↔ l, f ↔ h, n ↔ l, and the breath pairs b/p, d/t, g/k, j/q, zh/ch, z/c.
- 韻母: ü ↔ u / i, e [ɤ] ↔ o / uo, -n ↔ -ng (en/eng, in/ing, an/ang, ian/iang, uan/uang), ou ↔ uo, the two -i.

AISHELL-3 is mainland read speech: the zh/z and -n/-ng contrasts are kept there, while everyday Taiwanese speech
often softens them. What the app should accept is decided on Taiwanese voices (Common Voice zh-TW, the lab's native
ear), not here — this only asks whether the AI can hear the difference at all.

    python -I phone_ai.py <features.npz> [results.json]
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import tone_ai as T  # noqa: E402

INITIALS = ["zh", "ch", "sh", "b", "p", "m", "f", "d", "t", "n", "l", "g", "k", "h", "j", "q", "x", "r", "z", "c", "s"]
GLIDES = {"yi": "i", "ya": "ia", "ye": "ie", "yao": "iao", "you": "iou", "yan": "ian", "yin": "in", "yang": "iang",
          "ying": "ing", "yong": "iong", "yu": "v", "yue": "ve", "yuan": "van", "yun": "vn", "wu": "u", "wa": "ua",
          "wo": "uo", "wai": "uai", "wei": "uei", "wan": "uan", "wen": "uen", "wang": "uang", "weng": "ueng"}

INITIAL_PAIRS = [("zh", "z"), ("z", "zh"), ("ch", "c"), ("c", "ch"), ("sh", "s"), ("s", "sh"),
                 ("zh", "j"), ("j", "zh"), ("ch", "q"), ("q", "ch"), ("sh", "x"), ("x", "sh"),
                 ("r", "l"), ("l", "r"), ("f", "h"), ("h", "f"), ("n", "l"), ("l", "n"),
                 ("p", "b"), ("b", "p"), ("t", "d"), ("d", "t"), ("k", "g"), ("g", "k"),
                 ("q", "j"), ("j", "q"), ("ch", "zh"), ("zh", "ch"), ("c", "z"), ("z", "c")]
FINAL_PAIRS = [("v", "u"), ("u", "v"), ("v", "i"), ("i", "v"), ("e", "o"), ("o", "e"), ("e", "uo"), ("uo", "e"),
               ("en", "eng"), ("eng", "en"), ("in", "ing"), ("ing", "in"), ("an", "ang"), ("ang", "an"),
               ("ian", "iang"), ("iang", "ian"), ("uan", "uang"), ("uang", "uan"), ("ou", "uo"), ("uo", "ou"),
               ("-i(zh)", "-i(z)"), ("-i(z)", "-i(zh)"), ("ve", "ie"), ("van", "ian"), ("vn", "in")]


def split(pinyin: str) -> tuple[str, str]:
    """Numbered pinyin → (initial, final) with ü written v, the glides y/w folded into the final, the two -i apart."""
    s = pinyin.rstrip("012345").replace("ü", "v")
    if s in ("er", "r"):
        return "∅", "er"
    if s[:1] in "yw":
        if s in GLIDES:
            return "∅", GLIDES[s]
        return "∅", s[1:] if s[0] == "y" else "u" + s[1:]
    ini = next((i for i in INITIALS if s.startswith(i)), "")
    fin = s[len(ini):]
    if ini in ("j", "q", "x") and fin.startswith("u"):
        fin = "v" + fin[1:]
    fin = {"iu": "iou", "ui": "uei", "un": "uen" if ini not in ("j", "q", "x") else "vn"}.get(fin, fin)
    if fin == "i" and ini in ("zh", "ch", "sh", "r"):
        fin = "-i(zh)"
    elif fin == "i" and ini in ("z", "c", "s"):
        fin = "-i(z)"
    return ini or "∅", fin


def gop_numbers(P: np.ndarray, y: np.ndarray, classes: list[str], pairs, min_n: int = 25) -> dict:
    """Accuracy, and per (wanted, said) pair the share of `said` syllables under the wanted sound's native-5 % line."""
    index = {c: i for i, c in enumerate(classes)}
    logp = np.log(P + 1e-9)
    acc = float((np.array(classes)[P.argmax(1)] == y).mean())
    caught = {}
    for want, said in pairs:
        if want not in index or said not in index:
            continue
        right, other = y == want, y == said
        if right.sum() < min_n or other.sum() < min_n:
            continue
        line = np.quantile(logp[right, index[want]], 0.05)
        caught[f"{want}<-{said}"] = dict(caught=round(float((logp[other, index[want]] < line).mean()), 3),
                                         n=int(other.sum()))
    return dict(accuracy=round(acc, 4), caught=caught)


def main():
    from sklearn.linear_model import LogisticRegression
    from sklearn.pipeline import make_pipeline
    from sklearn.preprocessing import StandardScaler

    d = np.load(sys.argv[1])
    out = Path(sys.argv[2]) if len(sys.argv) > 2 else None
    parts = [split(p) for p in d["pinyin"]]
    ini = np.array([a for a, _ in parts])
    fin = np.array([b for _, b in parts])
    spk = d["spk"]
    fold = T.folds(spk)
    print(f"{len(ini)} syllables, {len(set(spk))} speakers; {len(set(ini))} initials, {len(set(fin))} finals", flush=True)
    results = {}
    for L in (6, 8, 10):
        H = d[f"hubert{L}"].astype(np.float32)
        for name, y, pairs, cols in (("initial", ini, INITIAL_PAIRS, slice(0, 2 * 768)),
                                     ("final", fin, FINAL_PAIRS, slice(0, 3 * 768))):
            keep = np.isin(y, [c for c in set(y) if (y == c).sum() >= 30])
            classes = sorted(set(y[keep]))
            make = lambda: make_pipeline(StandardScaler(), LogisticRegression(C=0.02, max_iter=1000))  # noqa: E731
            P = np.zeros((keep.sum(), len(classes)))
            Xk, yk, fk = H[keep][:, cols], y[keep], fold[keep]
            for f in range(5):
                m = make().fit(Xk[fk != f], yk[fk != f])
                P[fk == f] = m.predict_proba(Xk[fk == f])
            r = gop_numbers(P, yk, classes, pairs)
            results[f"{name} layer {L}"] = r
            avg = np.mean([v["caught"] for v in r["caught"].values()]) if r["caught"] else float("nan")
            print(f"{name:7s} layer {L:2d}  accuracy {r['accuracy']:.3f}  mean caught {avg:.3f}  "
                  + "  ".join(f"{k} {v['caught']:.2f}" for k, v in r["caught"].items()), flush=True)
            if out:
                out.write_text(json.dumps(results, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
