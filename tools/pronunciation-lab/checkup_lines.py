"""Lines for the pronunciation health check's 「言う」 map (発音の健康診断, 2026-12-08, a lab step).

The check has the learner read eight two-syllable words without hearing them first, each tone twice as the first
syllable and twice as the second (no 3 + 3, no 一 / 不), and colours one cell per tone: 言える (green), 惜しい (yellow),
苦手 (red). A cell rests on just four syllables, and the judge (`ToneJudge.json`) is not certain even on natives —
Taiwanese reading a short utterance whole pass the review's line (0.05) only 76–80 % of the time (README, 文の最後の音節).
So before any rule ships: how often would it paint a native's cell red or yellow, and how often does it catch a learner
who says that tone wrong every time, or half the time?

Per syllable the app's judge gives the chance of the tone the word wants (`p`). A syllable counts 1 when p ≥ `SURE`
(0.5, the gate's sure line), ½ when `LINE` ≤ p < `SURE`, 0 under `LINE` (0.05). A cell's score is the mean of its four;
rules compared: thresholds on the mean.

Populations (Common Voice zh-TW natives born in Taiwan, the app's weights, each speaker on their speech range):
- natives reading a short utterance whole (`alone`), and the two-syllable word that starts a sentence (`first`);
- the same voices with every syllable re-said clearly (`word_right`), a near miss on one syllable (`word_near`, a
  Japanese speaker's typical shape) and one syllable said in another tone (`word_wrong`) — those two: that syllable only.
The app's weights learned these speakers, so native numbers are a little better than they would be for a stranger.

Writes totals only (`checkup_lines.json`).

    python -I checkup_lines.py <cv gate cache.pkl> [ToneJudge.json]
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
from citation_eval import AppJudge  # noqa: E402
from cv_tone_judge import features, judged_syllables  # noqa: E402
from range_sensitivity import APP, Batch  # noqa: E402
from careful_third import with_dip  # noqa: E402

LINE, SURE = 0.05, 0.5
CELL = 4                       # syllables per tone in the check
RULES = [(0.75, 0.4), (0.7, 0.35), (0.65, 0.3), (0.8, 0.5), (0.6, 0.25)]   # (green at or over, red under)
DRAWS = 20000
#: With the app's dip rule (`ToneJudge.withDip`, 2026-12-08; `--no-dip` for the network alone).
DIP = "--no-dip" not in sys.argv


def credit(p: float) -> float:
    return 1.0 if p >= SURE else 0.5 if p >= LINE else 0.0


def syllable_chances(records, ranges, judge: AppJudge):
    """Per population and tone: the right tone's chance of every judged syllable (word_wrong: the changed one only),
    with the speaker."""
    batch = Batch(judge)
    idx = {t: i for i, t in enumerate(judge.tones)}
    feats, where = [], []
    for i, rec in enumerate(records):
        rng = ranges[rec["spk"]]
        said = E.surface(rec["tones"])
        ks = judged_syllables(rec["tones"], said)
        items = [("native", rec["take"])] + [(k, rec["variants"].get(k)) for k in ("word_right", "word_near", "word_wrong")]
        for name, take in items:
            if take is None:
                continue
            nz = E.normalize(take, rng)
            place = "alone" if name.startswith("word_") else rec.get("pos", "alone")
            for j in ks:
                feats.append(features(nz, rec["tones"], j, place))
                where.append((i, name, j))
    P = batch.chances(np.array(feats, float))
    out = defaultdict(lambda: defaultdict(list))
    for k, ((i, name, j), row) in enumerate(zip(where, P)):
        rec = records[i]
        said = E.surface(rec["tones"])
        if name in ("word_wrong", "word_near") and rec.get("at") != j:
            continue        # only the syllable the WORLD version moved
        if name == "native":
            name = f"native_{rec.get('pos', 'alone')}"
        p = float(row[idx[said[j]]]) if said[j] in idx else 0.0
        out[name][said[j]].append((rec["spk"], with_dip(p, feats[k][:10], said[j]) if DIP else p))
    return out


def colours(pool: list[float], rule, rng, draws=DRAWS) -> tuple[float, float, float]:
    """Shares of green / yellow / red cells when the cell's four syllables are drawn from `pool` (credits)."""
    green, red = rule
    s = rng.choice(np.array(pool), size=(draws, CELL)).mean(1)
    return float(np.mean(s >= green)), float(np.mean((s < green) & (s >= red))), float(np.mean(s < red))


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    cache = Path(args[0])
    judge = AppJudge(Path(args[1]) if len(args) > 1 else APP)
    data = pickle.loads(cache.read_bytes())
    ranges = data["ranges"]
    records = [r for r in data["records"] if r["spk"] in ranges and (r["pos"] == "alone" or r["n"] == 2)]
    print(f"{len(records)} records", flush=True)
    ch = syllable_chances(records, ranges, judge)
    result = dict(line=LINE, sure=SURE, cell=CELL, dip_rule=DIP, populations={}, rules={})
    print("\nper syllable: share p ≥ 0.5 / 0.05 ≤ p < 0.5 / p < 0.05 (n)")
    credits = {}
    for name in sorted(ch):
        for tone in sorted(ch[name]):
            p = np.array([x for _, x in ch[name][tone]])
            row = dict(sure=float(np.mean(p >= SURE)), mid=float(np.mean((p >= LINE) & (p < SURE))),
                       under=float(np.mean(p < LINE)), n=int(len(p)))
            result["populations"][f"{name} tone {tone}"] = row
            credits[(name, tone)] = [credit(x) for x in p]
            print(f"  {name:14s} 第{tone}声  {100 * row['sure']:5.1f}  {100 * row['mid']:5.1f}  {100 * row['under']:5.1f}  ({row['n']})")
    rng = np.random.default_rng(5)
    print("\ncells of 4 syllables: green / yellow / red")
    for rule in RULES:
        key = f"green ≥ {rule[0]}, red < {rule[1]}"
        result["rules"][key] = {}
        print(f"  rule {key}")
        for tone in (1, 2, 3, 4):
            line = {}
            for name in ("native_alone", "native_first", "word_right", "word_near"):
                if (name, tone) in credits and credits[(name, tone)]:
                    line[name] = colours(credits[(name, tone)], rule, rng)
            wrong = credits.get(("word_wrong", tone), [])
            right = credits.get(("word_right", tone), [])
            if wrong:
                line["wrong_every_time"] = colours(wrong, rule, rng)
                # half the time: two wrong, two right (natives re-said clearly)
                if right:
                    w = rng.choice(np.array(wrong), size=(DRAWS, 2))
                    r = rng.choice(np.array(right), size=(DRAWS, 2))
                    s = np.concatenate([w, r], 1).mean(1)
                    line["wrong_half"] = (float(np.mean(s >= rule[0])), float(np.mean((s < rule[0]) & (s >= rule[1]))),
                                          float(np.mean(s < rule[1])))
            result["rules"][key][f"tone {tone}"] = {k: dict(green=v[0], yellow=v[1], red=v[2]) for k, v in line.items()}
            print(f"    第{tone}声 " + "  ".join(f"{k} {100 * v[0]:4.0f}/{100 * v[1]:3.0f}/{100 * v[2]:3.0f}" for k, v in line.items()))
    HERE.joinpath("checkup_lines.json").write_text(json.dumps(result, ensure_ascii=False, indent=1) + "\n")


if __name__ == "__main__":
    main()
