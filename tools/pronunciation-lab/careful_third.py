"""Does a learner who says the textbook 3rd tone (下がって上がる, 214) get full credit? (2026-12-08, a lab step)

The review's line (0.05) lets a careful 3rd through (98.7 % of the 全字庫 syllables, README), but the app's judge
(`ToneJudge.json`) learned the low falling 3rd of Taiwanese speech, and on a careful 3rd its most likely tone is the
2nd (507 of 748). Two newer places read the chance itself, not just the line:
- the health check's 言う map gives a syllable 1 only when the chance is 0.5 or more (½ from 0.05);
- the 声の動かし方 practice asks for another try under 0.2.
Learners taught from textbooks say the dip. If they get ½ or「もう一度」for it, the check and the practice punish a
right reading.

A fix that cannot hurt natives' 2nd tones: only where the word wants a 3rd, read the syllable's own pitch shape and
count a clear dip (low enough, a level or more under its start, rising back) as a 3rd. Retraining the judge with
careful 3rds was tried twice and turned the woman's careful 2nd into a 3rd (README); this rule never looks at a
syllable that should be a 2nd.

Populations (each speaker on their range):
- `careful_3`: Common Voice words whose last syllable is re-said as a careful 3rd (WORLD, the two 全字庫 voices'
  measured spread, `cv_gate_eval.py extract-dip … deep`) — should get full credit;
- `careful_2_for_3`: the same words' last syllable re-said as a careful 2nd where the word wants a 3rd (a learner
  mixing them up) — should not;
- `cns_3`, `cns_2_as_3`: the two 全字庫 voices (real, careful syllables said alone; 數位發展部，CNS11643中文標準交換碼
  全字庫網站): their 3rds, and their 2nds scored as if a 3rd were wanted;
- `cv_wrong_1/2/4`, `cv_near_3`: Common Voice words with a 3rd re-said as an ordinary 1st, 2nd or 4th, or as a
  Japanese speaker's typical near miss (a 3rd that does not go low enough) — the rule must not credit these;
- `native_*`: the natives' own 3rds in those words (the rule can only raise their credit).

Writes totals only (`careful_third.json`).

    python -I careful_third.py <deep.pkl> <cns_records.pkl> <cvgate3_w.pkl> [ToneJudge.json]
"""
from __future__ import annotations

import json
import pickle
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
from citation_eval import APP_JUDGE, AppJudge  # noqa: E402
from cv_tone_judge import features  # noqa: E402
from range_sensitivity import Batch  # noqa: E402

SURE, SAY_AGAIN = 0.5, 0.2


def shape(levels: list[float]) -> dict | None:
    """The dip of one syllable's ten pitch levels (1–5 scale): start, lowest point and where, end."""
    v = [x for x in levels if x is not None]
    if len(v) < 6:
        return None
    a = np.array(v, float)
    start, end = float(a[:2].mean()), float(a[-2:].mean())
    i = int(np.argmin(a[1:-1])) + 1
    return dict(start=start, low=float(a[i]), end=end, at=i / (len(a) - 1))


def dip(s: dict | None, low: float, drop: float, rise: float, first: float = 0.2) -> bool:
    """A clear 3rd: the lowest point at `low` or under, `drop` or more under the start, `rise` back up, turning between
    `first` and 0.8 of the way. A larger fall before the turn and a later turn are what make listeners hear a 3rd
    rather than a 2nd (Shen & Lin 1991, Language and Speech 34(2); Moore & Jongman 1997, JASA)."""
    return (s is not None and s["low"] <= low and s["start"] - s["low"] >= drop and s["end"] - s["low"] >= rise
            and first <= s["at"] <= 0.8)


RULES = [(1.6, 1.0, 0.5), (1.8, 1.0, 0.5), (1.6, 0.8, 0.5), (1.4, 1.0, 0.5), (1.6, 1.2, 0.6), (1.8, 0.8, 0.4),
         (1.6, 1.0, 0.5, 0.3), (1.8, 1.0, 0.5, 0.3)]


#: The app's two lines (`ToneDip.creditsThird`, `ToneDip.stopsSecond`).
CREDIT_THIRD, STOP_SECOND = (1.6, 1.0, 0.5), (1.4, 1.2, 0.5)
#: ...and a dip stops a 2nd only when it comes back up to here (`ToneDip.stopsSecond`, `dip_second_check.py`).
STOP_SECOND_END = 2.2


def with_dip(p: float, levels, said: int) -> float:
    """The app's chance of the wanted tone after the dip rule (`ToneJudge.withDip`): a clear dip where a 3rd is wanted
    counts as one (at least 0.5); a deep dip that comes back up where a 2nd is wanted is heard as a 3rd (0.01)."""
    s = shape(list(levels))
    if said == 3 and dip(s, *CREDIT_THIRD):
        return max(p, 0.5)
    if said == 2 and dip(s, *STOP_SECOND) and s["end"] >= STOP_SECOND_END:
        return min(p, 0.01)
    return p


def collect(deep: Path, cns: Path, cvw: Path, judge: AppJudge):
    batch = Batch(judge)
    i3 = judge.tones.index(3)
    feats, where = [], []

    def add(name, take, rng, tones, k, place, spk):
        nz = E.normalize(take, rng)
        if k >= len(nz):
            return
        feats.append(features(nz, tones, k, place))
        where.append((name, spk, shape(nz[k].levels)))

    d = pickle.loads(deep.read_bytes())
    for rec in d["records"]:
        said = E.surface(rec["tones"])
        k = rec["at"]
        for kind, take in rec["variants"].items():
            if take is None:
                continue
            if kind == "word_right" and rec["said"] == 3:
                add("careful_3", take, d["ranges"][rec["spk"]], rec["tones"], k, "alone", rec["spk"])
            elif kind == "word_wrong" and rec["said"] == 2 and said[k] == 3:
                add("careful_2_for_3", take, d["ranges"][rec["spk"]], rec["tones"], k, "alone", rec["spk"])
    c = pickle.loads(cns.read_bytes())
    for rec in c["records"]:
        t = rec["tones"][0]
        if rec["take"] is None or t not in (2, 3):
            continue
        add("cns_3" if t == 3 else "cns_2_as_3", rec["take"], c["ranges"][rec["spk"]], [3], 0, "alone", rec["spk"])
    w = pickle.loads(cvw.read_bytes())
    for rec in w["records"]:
        said = E.surface(rec["tones"])
        k = rec.get("at")
        if k is None or k >= len(said) or said[k] != 3:
            continue
        v = rec["variants"]
        if v.get("word_wrong") is not None and rec.get("said") in (1, 2, 4):
            add(f"cv_wrong_{rec['said']}", v["word_wrong"], w["ranges"][rec["spk"]], rec["tones"], k, "alone",
                rec["spk"])
        if rec.get("take") is not None:
            add(f"native_{rec.get('pos', 'alone')}", rec["take"], w["ranges"][rec["spk"]], rec["tones"], k,
                rec.get("pos", "alone"), rec["spk"])
        if v.get("word_near") is not None:
            add("cv_near_3", v["word_near"], w["ranges"][rec["spk"]], rec["tones"], k, "alone", rec["spk"])
    P = batch.chances(np.array(feats, float))
    out = defaultdict(list)
    for (name, spk, s), row in zip(where, P):
        out[name].append((spk, float(row[i3]), s))
    return out


def collect_second(deep: Path, cns: Path, cvw: Path, judge: AppJudge):
    """Where the word wants a 2nd: the judge's chance of the 2nd, and the syllable's dip."""
    batch = Batch(judge)
    i2 = judge.tones.index(2)
    feats, where = [], []

    def add(name, take, rng, tones, k, place, spk):
        nz = E.normalize(take, rng)
        if k >= len(nz):
            return
        feats.append(features(nz, tones, k, place))
        where.append((name, spk, shape(nz[k].levels)))

    d = pickle.loads(deep.read_bytes())
    for rec in d["records"]:
        said = E.surface(rec["tones"])
        k = rec["at"]
        for kind, take in rec["variants"].items():
            if take is None:
                continue
            if kind == "word_wrong" and rec["said"] == 3 and said[k] == 2:
                add("careful_3_for_2", take, d["ranges"][rec["spk"]], rec["tones"], k, "alone", rec["spk"])
            elif kind == "word_right" and rec["said"] == 2:
                add("careful_2", take, d["ranges"][rec["spk"]], rec["tones"], k, "alone", rec["spk"])
    c = pickle.loads(cns.read_bytes())
    for rec in c["records"]:
        t = rec["tones"][0]
        if rec["take"] is None or t not in (2, 3):
            continue
        add("cns_3_as_2" if t == 3 else "cns_2", rec["take"], c["ranges"][rec["spk"]], [2], 0, "alone", rec["spk"])
    w = pickle.loads(cvw.read_bytes())
    for rec in w["records"]:
        said = E.surface(rec["tones"])
        rng, v, k = w["ranges"][rec["spk"]], rec["variants"], rec.get("at")
        for j, t in enumerate(said):
            if t != 2 or rec["tones"][j] != 2:
                continue
            if rec.get("take") is not None:
                add(f"native_{rec.get('pos', 'alone')}", rec["take"], rng, rec["tones"], j, rec.get("pos", "alone"),
                    rec["spk"])
            if v.get("word_right") is not None:
                add("cv_clear_2", v["word_right"], rng, rec["tones"], j, "alone", rec["spk"])
            if j == k and v.get("word_near") is not None:
                add("cv_near_2", v["word_near"], rng, rec["tones"], j, "alone", rec["spk"])
    P = batch.chances(np.array(feats, float))
    out = defaultdict(list)
    for (name, spk, s), row in zip(where, P):
        out[name].append((spk, float(row[i2]), s))
    return out


#: Dips deep enough to call a 3rd where a 2nd is wanted (the reverse use: stop the 3rd said for a 2nd).
STOP_RULES = [(1.6, 1.0, 0.5), (1.4, 1.0, 0.5), (1.4, 1.2, 0.5), (1.2, 1.2, 0.5), (1.6, 1.2, 0.5, 0.3),
              (1.4, 1.2, 0.5, 0.3), (1.2, 1.5, 0.5)]


def stopped(rows, rule=None, line=0.05) -> dict:
    n = len(rows)
    if not n:
        return {}
    hit = np.array([q < line or bool(rule and dip(s, *rule)) for _, q, s in rows])
    return dict(n=n, stopped=round(float(hit.mean()) * 100, 2))


def rates(rows, rule=None) -> dict:
    n = len(rows)
    if not n:
        return {}
    p = np.array([q if not (rule and dip(s, *rule)) else max(q, 1.0) for _, q, s in rows])
    return dict(n=n, full=round(float((p >= SURE).mean()) * 100, 1), say_again=round(float((p < SAY_AGAIN).mean()) * 100, 1),
                zero=round(float((p < 0.05).mean()) * 100, 1))


def main():
    args = [Path(a) for a in sys.argv[1:]]
    judge = AppJudge(args[3] if len(args) > 3 else APP_JUDGE)
    rows = collect(args[0], args[1], args[2], judge)
    res = dict(populations={k: len(v) for k, v in rows.items()}, now={}, rules={}, by_voice={})
    for name, r in rows.items():
        res["now"][name] = rates(r)
        meas = [s for _, _, s in r if s is not None]
        if meas:
            res.setdefault("shape", {})[name] = {f: [round(float(np.percentile([m[f] for m in meas], q)), 2)
                                                     for q in (5, 50, 95)] for f in ("start", "low", "end", "at")}
    for rule in RULES:
        key = f"low≤{rule[0]} drop≥{rule[1]} rise≥{rule[2]} turn≥{rule[3] if len(rule) > 3 else 0.2}"
        res["rules"][key] = {name: rates(r, rule) for name, r in rows.items()}
    for name in ("cns_3", "cns_2_as_3"):
        by = defaultdict(list)
        for row in rows.get(name, []):
            by[row[0]].append(row)
        res["by_voice"][name] = {spk: dict(now=rates(r), **{f"rule {i}": rates(r, rule) for i, rule in enumerate(RULES)})
                                 for spk, r in by.items()}
    two = collect_second(args[0], args[1], args[2], judge)
    res["second"] = dict(populations={k: len(v) for k, v in two.items()}, now={k: stopped(v) for k, v in two.items()},
                         rules={})
    for rule in STOP_RULES:
        key = f"low≤{rule[0]} drop≥{rule[1]} rise≥{rule[2]} turn≥{rule[3] if len(rule) > 3 else 0.2}"
        res["second"]["rules"][key] = {name: stopped(r, rule) for name, r in two.items()}
    for name in ("cns_3_as_2", "cns_2"):
        by = defaultdict(list)
        for row in two.get(name, []):
            by[row[0]].append(row)
        res["second"].setdefault("by_voice", {})[name] = {
            spk: dict(now=stopped(r), **{f"rule {i}": stopped(r, rule) for i, rule in enumerate(STOP_RULES)})
            for spk, r in by.items()}
    (HERE / "careful_third.json").write_text(json.dumps(res, ensure_ascii=False, indent=1) + "\n")
    print(json.dumps(res, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
