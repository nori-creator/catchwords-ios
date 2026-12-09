"""How often does the tone judge change its mind about the same syllable when it is cut alone or inside a longer
stretch? (OMPAL, 2026-12-09)

The carry-over check (`ToneCarry`, 「つなげても崩れない？」) compares a word's syllable said alone with the same syllable
said inside one of the word's chunks. Part of any difference is the judge, not the learner: the judge sees the place
in what was said (first / last) and its neighbours. Here the same recording is judged twice — the sentence's first (or
last) syllable cut alone and inside its first (last) 3 syllables (2 when 3 are not judged), from the gate's cut cached
by `ompal_eval.py tones` — so every change of verdict is the judge's own. A syllable is broken when another tone is
heard and the chance of the one wanted is under the line (the gate's 0.05; also 0.1 and 0.2).

Reported per group (natives, learners' syllables every teacher marked right / most marked wrong / split): the share
broken alone, broken in the longer cut, and the share broken in the longer cut of those that held alone (the false
"breaks when connected" floor). Totals only (`results/ompal_cut_flips.json`). OMPAL: CC BY 4.0.

    OMPAL_EDGES=<edge tokens.pkl> python -I ompal_cut_flips.py <labels.json>
"""
from __future__ import annotations

import json
import os
import pickle
import sys
from collections import defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
from careful_third import with_dip  # noqa: E402
from citation_eval import AppJudge  # noqa: E402
from cv_tone_judge import features, judged_syllables  # noqa: E402
from ompal_eval import APP  # noqa: E402

RESULTS = HERE / "results" / "ompal_cut_flips.json"


def broken(want: float, heard: int, said: int, line: float) -> bool:
    return heard != said and want < line


def main():
    labels = json.loads(Path(sys.argv[1]).read_text())
    ranges, tokens = pickle.loads(Path(os.environ["OMPAL_EDGES"]).read_bytes())
    judge = AppJudge(APP / "ToneJudge.json")
    by = defaultdict(dict)  # (utt, syllable) → {cut length: (chance wanted, tone heard, tone wanted)}
    for t in tokens:
        nz = E.normalize(t["take"], ranges[t["spk"]])
        said = E.surface(t["tones"])
        for k in judged_syllables(t["tones"], said):
            p = judge.chances(features(nz, t["tones"], k, t["pos"]))
            by[(t["utt"], t["first"] + k)][len(t["tones"])] = (with_dip(p[said[k]], nz[k].levels, said[k]),
                                                               max(p, key=p.get), said[k])
    out = {}
    for line in (0.05, 0.1, 0.2):
        n = defaultdict(lambda: defaultdict(int))
        for (utt, i), cuts in by.items():
            if 1 not in cuts:
                continue
            longer = cuts.get(3) or cuts.get(2)
            if longer is None:
                continue
            lab = labels[utt]
            votes = round(lab["syllables"][i]["tone"] * 3)
            g = "native" if lab["native"] else "teachers_right" if votes == 0 else "teachers_wrong" if votes >= 2 else "split"
            a, b = broken(*cuts[1], line), broken(*longer, line)
            n[g]["n"] += 1
            n[g]["broken_alone"] += a
            n[g]["broken_longer"] += b
            n[g]["held_alone"] += not a
            n[g]["held_alone_broken_longer"] += (not a) and b
        out[str(line)] = {g: dict(n=v["n"], broken_alone=round(v["broken_alone"] / v["n"], 4),
                                  broken_longer=round(v["broken_longer"] / v["n"], 4),
                                  broken_longer_when_held_alone=round(v["held_alone_broken_longer"] / max(1, v["held_alone"]), 4))
                          for g, v in n.items()}
        for g, r in out[str(line)].items():
            print(f"line {line}: {g:15s} n {r['n']:5d}  broken alone {100 * r['broken_alone']:5.1f}%  longer "
                  f"{100 * r['broken_longer']:5.1f}%  longer when held alone {100 * r['broken_longer_when_held_alone']:5.1f}%")
    RESULTS.parent.mkdir(exist_ok=True)
    RESULTS.write_text(json.dumps(out, indent=1))


if __name__ == "__main__":
    main()
