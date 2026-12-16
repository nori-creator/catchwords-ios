"""Can the phone score 変調・軽声 inside a spoken sentence? (2026-12-09, OMPAL)

In a sentence the app leaves out the syllables natives change (the first 3rd of 3 + 3 → 2nd) and the neutral ones
(`SentenceEar`): the hexagon's 変調・軽声 is filled from words said alone only. The sentence judge
(`SentenceToneJudge.json`) was taught the tone natives say, the changed 3rds as 2nds and the neutral tone as its own
class — so it has a chance for both. Here: on OMPAL's sentences through the phone's own chain (the syllable places of
`ompal_align_lab.py rescore`, stretches of three inside each run of speech), the judge's chance of

- the 2nd tone on the first 3rd of a 3 + 3 (inside the stretch, and at its end when the next syllable is a 3rd),
- the neutral tone on a neutral syllable,
- the said tone on every other syllable (what the app already judges — the yardstick),

against the three teachers' mark of that syllable's tone (right: none marked it wrong; wrong: two or three did), and on
the natives. Reported per kind: how many, the AUC of right against wrong, and the share under each line for natives /
right / split / wrong. 一 and 不 are left out (their change is another rule). The clips stay in the lab (CC BY 4.0,
OMPAL); only totals leave it.

    OMPAL_MID=<mid tokens.pkl> python -I ompal_sentence_sandhi.py <labels.json> <app cache _runs.pkl> <sentence judge.json>
"""
import json
import os
import pickle
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
from citation_eval import AppJudge  # noqa: E402
from cv_tone_judge import features  # noqa: E402

RESULTS = HERE / "results" / "ompal_sentence_sandhi.json"
SKIP = set("一不")
LINES = (0.02, 0.05, 0.2, 0.5)


def auc(pos, neg) -> float | None:
    """The chance that a syllable marked right has a higher number than one marked wrong."""
    if len(pos) < 5 or len(neg) < 5:
        return None
    v = np.concatenate([pos, neg])
    r = np.argsort(np.argsort(v)).astype(float)
    # ties share a rank
    for x in np.unique(v):
        m = v == x
        r[m] = r[m].mean()
    return float((r[:len(pos)].sum() - len(pos) * (len(pos) - 1) / 2) / (len(pos) * len(neg)))


def main():
    labels = json.loads(Path(sys.argv[1]).read_text())
    app = {u: v for u, v in pickle.loads(Path(sys.argv[2]).read_bytes()).items() if v is not None}
    ranges, _ = pickle.loads(Path(os.environ["OMPAL_MID"]).read_bytes())
    judge = AppJudge(Path(sys.argv[3]))
    rows = defaultdict(lambda: defaultdict(list))            # kind → group → [chance of the tone natives say]
    heard = defaultdict(lambda: defaultdict(list))           # kind → group → [the tone it sounded most like]
    seen = set()
    for u, v in app.items():
        lab = labels[u]
        for t in v["tokens"]:
            if t["spk"] not in ranges:
                continue
            tones = list(t["tones"])
            said = list(E.surface(tones))
            nz = E.normalize(t["take"], ranges[t["spk"]])
            for k in range(len(tones)):
                at = (u, t["first"] + k)
                syl = lab["syllables"][t["first"] + k]
                if at in seen or syl["char"] in SKIP:
                    continue
                want = said[k]
                if tones[k] == 3 and said[k] == 2:
                    kind = "sandhi_inside"
                elif k == len(tones) - 1 and tones[k] == 3 and t["after"] == 3:
                    kind, want = "sandhi_end", 2
                elif tones[k] == 5:
                    kind = "neutral"
                elif said[k] == tones[k]:
                    kind = "plain"
                else:
                    continue
                seen.add(at)
                p = judge.chances(features(nz, tones, k))
                share = syl["tone"]
                group = "native" if lab["native"] else "right" if share == 0 else "wrong" if share >= 2 / 3 else "split"
                rows[kind][group].append(float(p.get(want, 0.0)))
                heard[kind][group].append(int(max(p, key=p.get)))
    out = dict(lines=list(LINES), kinds={})
    for kind in ("plain", "sandhi_inside", "sandhi_end", "neutral"):
        g = {k: np.array(v) for k, v in rows[kind].items()}
        a = auc(g.get("right", np.array([])), g.get("wrong", np.array([])))
        out["kinds"][kind] = dict(auc=None if a is None else round(a, 3), groups={})
        print(f"\n{kind}: AUC right against wrong {a if a is None else round(a, 3)}")
        for name in ("native", "right", "split", "wrong"):
            v = g.get(name, np.array([]))
            if not len(v):
                continue
            under = {str(line): round(float(np.mean(v < line)), 3) for line in LINES}
            h = heard[kind][name]
            most = {str(tone): round(h.count(tone) / len(h), 3) for tone in sorted(set(h))}
            out["kinds"][kind]["groups"][name] = dict(n=int(len(v)), median=round(float(np.median(v)), 3), under=under,
                                                      heard=most)
            print(f"  {name:7s} n={len(v):5d}  median {np.median(v):.3f}  under " +
                  "  ".join(f"{line}: {100 * np.mean(v < line):.1f}%" for line in LINES) + f"   heard as {most}")
    RESULTS.parent.mkdir(exist_ok=True)
    RESULTS.write_text(json.dumps(out, ensure_ascii=False, indent=1) + "\n")


if __name__ == "__main__":
    main()
