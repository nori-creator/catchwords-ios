"""Where a 2nd is wanted, how deep a dip should the gate hear as a 3rd? (2026-12-08)

`careful_third.py` stops a 2nd that dips deep and rises (a learner saying the textbook 3rd, 214, for a 2nd). On real
learners (OMPAL, CC BY 4.0: teachers' marks per syllable, the first and last 1–3 syllables of each sentence, each
syllable once) that rule's extra stops fell almost all on 2nds the teachers accepted: at the end of what was said a 2nd
often falls and comes back only a little. Each candidate line on every population: the stops (chance under 0.05 or the
dip) on the real careful 3rds said for a 2nd (全字庫, should be caught), on natives' 2nds (should not), and on OMPAL's
learners (teacher-right / split / wrong) and natives. Totals only.

    python -I dip_second_check.py <lab dir> <data dir with cvgate3_deep.pkl, cns_records.pkl, cvgate3_w.pkl> \
        <OMPAL edge tokens.pkl (ompal_teacher_ear.py)> <labels.json> results/dip_second_check.json
"""
import json, pickle, sys
from collections import defaultdict
from pathlib import Path
import numpy as np
LAB = Path(sys.argv[1]); sys.path.insert(0, str(LAB))
import engine as E
import careful_third as C
from citation_eval import AppJudge, APP_JUDGE
from cv_tone_judge import features, judged_syllables
D = Path(sys.argv[2])
judge = AppJudge(APP_JUDGE)
two = C.collect_second(D / "cvgate3_deep.pkl", D / "cns_records.pkl", D / "cvgate3_w.pkl", judge)
# OMPAL learners' 2nd tones at sentence edges
labels = json.loads(Path(sys.argv[4]).read_text())
ranges, tokens = pickle.loads(Path(sys.argv[3]).read_bytes())
seen = set()
for t in tokens:
    lab = labels[t["utt"]]
    nz = E.normalize(t["take"], ranges[t["spk"]])
    said = E.surface(t["tones"])
    for k in judged_syllables(t["tones"], said):
        if said[k] != 2:
            continue
        key = (t["utt"], t["first"] + k)
        if key in seen:          # a syllable in several edge windows counts once (its first window)
            continue
        seen.add(key)
        q = judge.chances(features(nz, t["tones"], k, t["pos"]))[2]
        share = lab["syllables"][t["first"] + k]["tone"]
        grp = "ompal_native" if lab["native"] else ("ompal_right" if share == 0 else "ompal_wrong" if share >= 2 / 3 else "ompal_split")
        two[grp].append((t["spk"], q, C.shape(nz[k].levels)))
def rule(low, drop, rise, end=None, first=0.2):
    def f(s):
        return C.dip(s, low, drop, rise, first) and (end is None or s["end"] >= end)
    return f
rules = {"none": lambda s: False, "before 1.4/1.2/0.5": rule(1.4, 1.2, 0.5),
         "rise≥0.8": rule(1.4, 1.2, 0.8), "rise≥1.0": rule(1.4, 1.2, 1.0), "rise≥1.2": rule(1.4, 1.2, 1.2),
         "end≥2.0": rule(1.4, 1.2, 0.5, 2.0), "app: end≥2.2": rule(1.4, 1.2, 0.5, 2.2), "end≥2.5": rule(1.4, 1.2, 0.5, 2.5),
         "1.6/1.0 rise≥1.0": rule(1.6, 1.0, 1.0), "1.6/1.0 end≥2.2": rule(1.6, 1.0, 0.5, 2.2)}
names = ["cns_3_as_2", "careful_3_for_2", "cns_2", "native_alone", "native_first", "native_last", "cv_clear_2", "cv_near_2",
         "ompal_right", "ompal_split", "ompal_wrong", "ompal_native"]
print(f"{'rule':18s} " + " ".join(f"{n[:12]:>12s}" for n in names))
print(f"{'n':18s} " + " ".join(f"{len(two[n]):12d}" for n in names))
out = {}
for rn, f in rules.items():
    vals = {}
    for n in names:
        rows = two[n]
        vals[n] = float(np.mean([q < 0.05 or (s is not None and f(s)) for _, q, s in rows])) if rows else float("nan")
    out[rn] = vals
    print(f"{rn:18s} " + " ".join(f"{100 * vals[n]:11.2f}%" for n in names))
json.dump(dict(n={n: len(two[n]) for n in names}, stopped=out), open(sys.argv[5], "w"), indent=1)
