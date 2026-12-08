"""Is creaky voice a clue to the 3rd tone the judge does not use? (2026-12-08)

The Taiwanese 3rd tone is low, and low voices often go creaky: the pitch tracker loses the frames (aperiodic) while the
voice is still loud. The judge (`ToneJudge.json`) reads only the pitch levels the app interpolates over such gaps, so
it cannot tell a creaky low 3rd from a smooth mid one. Per syllable (the app's cut): the share of its loud frames
(within 15 dB of its own peak) that the tracker drops or marks aperiodic, over the whole syllable and its second half.

On OMPAL (CC BY 4.0; the first and last 1–3 syllables of each sentence, `ompal_teacher_ear.py`'s token cache, each
speaker's range from their own speech):
1. how creaky each tone is, for the 3 natives and for learners' syllables every teacher marked right;
2. where a 3rd is wanted: does creak add to the judge's chance in telling teacher-wrong from teacher-right
   (logistic regression, 5 folds by learner, AUC and the share caught at the line stopping 5 % of teacher-right)?
Totals only (`results/creak_third.json`).

    python -I creak_third.py <layout dir> <aligned.jsonl> <labels.json> <edge tokens.pkl> [workers]
"""
from __future__ import annotations

import json
import pickle
import sys
from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
import improvement as I  # noqa: E402
from careful_third import with_dip  # noqa: E402
from citation_eval import AppJudge  # noqa: E402
from cv_gate_eval import cut, load  # noqa: E402
from cv_tone_judge import features, judged_syllables  # noqa: E402
from ompal_eval import APP, auc  # noqa: E402

LOUD_DB = 15.0
APERIODIC = 0.3
RESULTS = HERE / "results" / "creak_third.json"


def creak(frames, a: float, b: float) -> tuple[float, float]:
    """(share of loud frames that are unvoiced or aperiodic in [a, b], the same in its second half)."""
    inside = [f for f in frames if a <= f.time <= b]
    if len(inside) < 4:
        return float("nan"), float("nan")
    peak = max(f.db for f in inside)

    def share(fs):
        loud = [f for f in fs if f.db >= peak - LOUD_DB]
        if not loud:
            return float("nan")
        return float(np.mean([f.f0 is None or f.aperiodicity >= APERIODIC for f in loud]))
    mid = (a + b) / 2
    return share(inside), share([f for f in inside if f.time >= mid])


def utt_pass(args):
    spk, items, root, aligned = args
    out = []
    for utt, toks in items.items():
        x = load(root / "test" / "wav" / spk / (utt + ".wav"))
        syl = aligned[utt]
        for t in toks:
            n = len(t["tones"])
            window = syl[t["first"]: t["first"] + n]
            fr = I.frames(cut(x, window[0]["start"], window[-1]["end"]))
            t["creak"] = [creak(fr, s.start, s.end) for s in t["take"].syllables]
            out.append(t)
    return out


def main():
    root, aligned_path, labels = Path(sys.argv[1]), Path(sys.argv[2]), json.loads(Path(sys.argv[3]).read_text())
    ranges, tokens = pickle.loads(Path(sys.argv[4]).read_bytes())
    workers = int(sys.argv[5]) if len(sys.argv) > 5 else 4
    aligned = {}
    for u in (json.loads(l) for l in aligned_path.open()):
        aligned[u["utt"][:-4]] = u["syllables"]
    by = defaultdict(lambda: defaultdict(list))
    for t in tokens:
        by[t["spk"]][t["utt"]].append(t)
    with ProcessPoolExecutor(workers) as ex:
        tokens = [t for ts in ex.map(utt_pass, [(s, dict(it), root, {u: aligned[u] for u in it}) for s, it in by.items()])
                  for t in ts]
    judge = AppJudge(APP / "ToneJudge.json")
    rows = []    # (spk, group, said, log p said, creak, creak late)
    seen = set()
    for t in tokens:
        lab = labels[t["utt"]]
        nz = E.normalize(t["take"], ranges[t["spk"]])
        said = E.surface(t["tones"])
        for k in judged_syllables(t["tones"], said):
            key = (t["utt"], t["first"] + k)
            if key in seen:
                continue
            seen.add(key)
            c, late = t["creak"][k]
            if np.isnan(c) or np.isnan(late):
                continue
            p = judge.chances(features(nz, t["tones"], k, t["pos"]))
            want = with_dip(p[said[k]], nz[k].levels, said[k])
            share = lab["syllables"][t["first"] + k]["tone"]
            group = "native" if lab["native"] else ("right" if share == 0 else "wrong" if share >= 2 / 3 else "split")
            rows.append((t["spk"], group, said[k], float(np.log(max(want, 1e-6))), c, late, nz[k].levels))
    result = dict(by_tone={})
    print("creak share of loud frames (whole / second half), by tone:")
    for group in ("native", "right", "wrong"):
        result["by_tone"][group] = {}
        for tone in (1, 2, 3, 4):
            r = [(c, l) for _, g, s, _, c, l, _ in rows if g == group and s == tone]
            if r:
                a = np.array(r)
                result["by_tone"][group][tone] = dict(n=len(r), creak=float(a[:, 0].mean()), late=float(a[:, 1].mean()))
        print(f"  {group:6s} " + "  ".join(f"T{t}: {100 * v['creak']:4.1f}/{100 * v['late']:4.1f}% (n {v['n']})"
                                         for t, v in result["by_tone"][group].items()))
    # where a 3rd is wanted: judge alone vs judge + creak, folds by learner
    from sklearn.linear_model import LogisticRegression
    from sklearn.pipeline import make_pipeline
    from sklearn.preprocessing import StandardScaler
    three = [r for r in rows if r[2] == 3 and r[1] in ("right", "wrong")]
    y = np.array([r[1] == "wrong" for r in three])
    spk = np.array([r[0] for r in three])
    lp = np.array([r[3] for r in three])
    cr = np.array([[r[4], r[5], min(r[6])] for r in three])
    learners = np.array(sorted(set(spk)))
    fold_of = dict(zip(np.random.default_rng(3).permutation(learners), np.arange(len(learners)) % 5))
    fold = np.array([fold_of[s] for s in spk])
    out = {}
    for name, X in (("judge", lp[:, None]), ("judge + creak", np.column_stack([lp, cr[:, :2]])),
                    ("judge + creak + lowest", np.column_stack([lp, cr]))):
        s = np.zeros(len(y))
        for f in range(5):
            m = make_pipeline(StandardScaler(), LogisticRegression(max_iter=2000)).fit(X[fold != f], y[fold != f])
            s[fold == f] = m.predict_proba(X[fold == f])[:, 1]
        line = np.quantile(s[~y], 0.95)
        out[name] = dict(auc=auc(s[y], s[~y]), caught_at_5pct=float(np.mean(s[y] > line)))
        print(f"  wanted 3rd, {name:22s}: AUC {out[name]['auc']:.3f}  caught at 5 % {100 * out[name]['caught_at_5pct']:.1f}%")
    result["third"] = dict(n_right=int((~y).sum()), n_wrong=int(y.sum()), **out)
    RESULTS.parent.mkdir(exist_ok=True)
    RESULTS.write_text(json.dumps(result, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
