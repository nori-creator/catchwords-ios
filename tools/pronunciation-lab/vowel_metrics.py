"""Which way of comparing a learner's vowel with the model's catches wrong vowels without telling natives they are
wrong? (After vowel_check.py found the app's tongue estimate flags 23 % of natives.)

Every metric is judged the same way: its tolerance is set so that natives compared with other natives (same vowel,
same tone) are flagged at most 5 % of the time, and at that tolerance we count how often a wrong vowel is flagged —
the pairs Japanese learners mix up (ü→i, ü→u, u→o, o→u, e→o, i→ü).

Metrics:
- ratio: the app's VowelPlace — log2(F3/F1), log2(F3/F2) from the syllable's own F3 (the weak formant in back vowels).
- nearey2 / nearey3: Nearey's log-mean normalisation — log2 Fi minus the speaker's mean log2 formant over all their
  syllables (Adank et al. 2004 found log-mean and Lobanov the best at removing speaker differences while keeping
  vowel differences); 2 = F1, F2; 3 = F1, F2, F3.

    python -I tools/pronunciation-lab/vowel_metrics.py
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
import vowel_check as V  # noqa: E402

MISTAKES = [("ü", "i"), ("ü", "u"), ("u", "o"), ("o", "u"), ("e", "o"), ("i", "ü"), ("u", "ü")]   # (target, said)
FALSE_ALARM = 0.05


def vectors(rows, metric):
    """Each take's vector under `metric` (rows of one variant)."""
    g = defaultdict(list)
    for r in rows:
        if r["f"]:
            g[r["spk"]].append(np.mean([math.log2(v) for v in r["f"]]))
    mean = {s: float(np.mean(v)) for s, v in g.items()}
    out = []
    for r in rows:
        if not r["f"]:
            continue
        f1, f2, f3 = (math.log2(v) for v in r["f"])
        if metric == "ratio":
            v = (f3 - f1, f3 - f2)
        elif metric == "nearey2":
            v = (f1 - mean[r["spk"]], f2 - mean[r["spk"]])
        else:
            v = (f1 - mean[r["spk"]], f2 - mean[r["spk"]], f3 - mean[r["spk"]])
        out.append(dict(r, v=np.array(v)))
    return out


def flagged(a, b, tol):
    """The app's rule: any dimension further off than the tolerance."""
    return bool(np.any(np.abs(a - b) > tol))


def evaluate(rows, metric):
    takes = vectors(rows, metric)
    by = defaultdict(list)
    for t in takes:
        by[(t["vowel"], t["tone"])].append(t)
    natives, mistakes = [], defaultdict(list)
    for t in takes:
        for m in by[(t["vowel"], t["tone"])]:
            if m["spk"] != t["spk"]:
                natives.append(np.abs(t["v"] - m["v"]))
        for target, said in MISTAKES:
            if t["vowel"] != said:
                continue
            for m in by[(target, t["tone"])]:
                if m["spk"] != t["spk"]:
                    mistakes[(target, said)].append(np.abs(t["v"] - m["v"]))
    nat = np.array([d.max() for d in natives])
    tol = float(np.quantile(nat, 1 - FALSE_ALARM))      # the tolerance that flags 5 % of natives
    det = {f"{k[0]}←{k[1]}": float(np.mean([d.max() > tol for d in v])) for k, v in mistakes.items()}
    flag_at_03 = float(np.mean(nat > 0.3))
    return dict(tolerance=tol, natives_flagged_at_0_3=flag_at_03, detect=det, mean_detect=float(np.mean(list(det.values()))))


def main():
    variants = {"app order 14": {}, "order 18": {"order": 18}}
    rows = V.measure(variants=variants)
    out = {}
    for name in variants:
        sub = [r for r in rows if r["variant"] == name]
        for metric in ("ratio", "nearey2", "nearey3"):
            e = evaluate(sub, metric)
            out[f"{name} / {metric}"] = e
            print(f"{name:13s} {metric:8s} tolerance for ≤5 % natives flagged: {e['tolerance']:.2f}  "
                  f"(natives flagged at the app's 0.3: {e['natives_flagged_at_0_3'] * 100:4.1f}%)  "
                  f"wrong vowel caught: mean {e['mean_detect'] * 100:4.1f}%  "
                  + "  ".join(f"{k} {v * 100:.0f}%" for k, v in e["detect"].items()))
    (HERE / "results" / "vowel_metrics.json").write_text(json.dumps(out, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
