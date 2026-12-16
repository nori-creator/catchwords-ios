"""Does the 変調の練習's spoken step agree with teachers on real learners? (2026-12-08, OMPAL)

The practice for 3rd + 3rd (`ToneRuleDrill.spoken`) tells, from the voice, whether the first 3rd was changed to a 2nd:
heard as a 2nd → made; heard as a 3rd with the 2nd's chance under 0.2 → not made; otherwise unclear. It was set on
Common Voice natives (who make the change) and on synthetic voices said as written (`extract-written`), never on
learners. OMPAL's teachers marked every learner syllable's tone right or wrong (`ompal_prepare.py`; CC BY 4.0; the clips
stay in the lab, only totals leave it): on the first 3rd of a 3 + 3, a tone marked right is the change made, one marked
wrong by most teachers is mostly the change not made (or another slip). Same tokens as `ompal_eval.py tones` (the first
and last 1–3 syllables of each sentence), the app's judge (`ToneJudge.json`, no dip rule: the practice reads the plain
chances).

    python -I ompal_sandhi.py <layout dir> <aligned.jsonl> <labels.json> [workers]     # results/ompal_sandhi.json
"""
from __future__ import annotations

import json
import sys
from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
from citation_eval import AppJudge  # noqa: E402
from cv_gate_eval import speaker_pass  # noqa: E402
from cv_tone_judge import features  # noqa: E402
from ompal_eval import tone_tokens  # noqa: E402

APP = HERE.parents[1] / "ios" / "CatchWords" / "Resources" / "Pronunciation"
RESULTS = HERE / "results" / "ompal_sandhi.json"
NOT_MADE_LINE = 0.2     # ToneRuleDrill.spokenLine


def verdict(p: dict) -> str:
    heard = max(p, key=p.get)
    if heard == 2:
        return "made"
    if heard == 3 and p[2] < NOT_MADE_LINE:
        return "not_made"
    return "unclear"


def main():
    root, aligned, labels = Path(sys.argv[1]), Path(sys.argv[2]), json.loads(Path(sys.argv[3]).read_text())
    workers = int(sys.argv[4]) if len(sys.argv) > 4 else 4
    by = defaultdict(list)
    for line in aligned.open():
        u = json.loads(line)
        lab = labels.get(u["utt"][:-4])
        if lab and len(lab["syllables"]) == len(u["syllables"]):
            by[u["spk"]].append(u)
    with ProcessPoolExecutor(workers) as ex:
        ranges = {s: rg for s, rg, _ in ex.map(speaker_pass, [(s, us, root) for s, us in by.items()]) if rg}
        tokens = [t for ts in ex.map(tone_tokens, [(s, by[s], root, ranges[s]) for s in sorted(ranges)]) for t in ts]
    judge = AppJudge(APP / "ToneJudge.json")
    seen = set()
    groups = defaultdict(list)
    for t in tokens:
        said = E.surface(t["tones"])
        ks = [k for k in range(len(said)) if t["tones"][k] == 3 and said[k] == 2]
        if not ks:
            continue
        nz = E.normalize(t["take"], ranges[t["spk"]])
        for k in ks:
            at = (t["utt"], t["first"] + k)
            if at in seen:          # the same syllable in a 2- and a 3-syllable window: count it once (the first)
                continue
            seen.add(at)
            lab = labels[t["utt"]]
            share = lab["syllables"][t["first"] + k]["tone"]
            group = "native" if lab["native"] else "right" if share == 0 else "wrong" if share >= 2 / 3 else "split"
            groups[group].append(verdict(judge.chances(features(nz, t["tones"], k, t["pos"]))))
    out = dict(line=NOT_MADE_LINE, groups={})
    print("first 3rd of 3 + 3: the practice's verdict (made / not made / unclear)")
    for g in ("native", "right", "split", "wrong"):
        v = groups.get(g, [])
        shares = {x: round(100 * v.count(x) / len(v), 1) if v else None for x in ("made", "not_made", "unclear")}
        out["groups"][g] = dict(n=len(v), **shares)
        print(f"  {g:7s} n={len(v):4d}  made {shares['made']} %  not made {shares['not_made']} %  unclear {shares['unclear']} %")
    RESULTS.write_text(json.dumps(out, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
