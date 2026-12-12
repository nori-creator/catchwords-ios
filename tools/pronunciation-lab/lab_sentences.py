"""The lab's 「文」 tab (2026-12-12): what a helper's sentences say about the app's sentence fluency measures.

The export (発音ラボ › 書き出し, format `catchwords-pronunciation-lab-1` with `sentenceTakes` / `sentenceRatings`)
carries, per sentence, the phone's own measure (`SentenceProsody`: speed, pauses inside the sentence, pitch range), the
reading style (natural / careful, or disfluent on purpose: verySlow, oneByOne, brokenWord), a native's own marks on
the spaces between characters (where they broke and breathed), and natives' ratings of learners' sentences
(understood 1–5, natural 1–5, speed, odd and wanted breaks, characters off in tone or sound).

Printed (aggregates only — no text, no audio, nothing written to disk):

1. natives' fluent readings: how often the app's lines (speed under the natives' 5th percentile, more than one pause
   per 12 syllables) flag a native — the false alarm;
2. the readings made disfluent on purpose: how often each is flagged — what the app catches;
3. a native's own breaks: how many of the marked breaks and breaths the phone found as a pause, and how many pauses
   it found that the reader did not mark;
4. learners' sentences rated by a native: Spearman of each measure with the ratings, and the speed rating against the
   measured speed.

    python -I lab_sentences.py pronunciation-lab-….json
"""
from __future__ import annotations

import json
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np

RATE_P5 = 3.353          # `SentenceNorms.rate[0]`
PAUSES_P95 = 0.083       # `SentenceNorms.pausesPerSyllable95`
RANGE_P5 = 4.624         # `SentenceNorms.range[0]` (shown, not scored: 2026-12-08)
PUNCT = set("，。？！、；：")


def is_han(c: str) -> bool:
    o = ord(c)
    return 0x4E00 <= o <= 0x9FFF or 0x3400 <= o <= 0x4DBF or 0xF900 <= o <= 0xFAFF or 0x20000 <= o <= 0x2FA1F


def flags(m: dict) -> dict:
    return dict(slow=m["rate"] < RATE_P5, pauses=len(m["pauses"]) / max(m["syllables"], 1) > PAUSES_P95,
                narrow=m.get("range") is not None and m["range"] < RANGE_P5)


def spearman(a, b) -> float | None:
    a, b = np.asarray(a, float), np.asarray(b, float)
    if len(a) < 4 or a.std() == 0 or b.std() == 0:
        return None
    ra, rb = np.argsort(np.argsort(a)), np.argsort(np.argsort(b))
    return float(np.corrcoef(ra, rb)[0, 1])


def main(path: Path):
    d = json.loads(path.read_text(encoding="utf-8"))
    takes = [e["take"] for e in d.get("sentenceTakes") or []]
    ratings = d.get("sentenceRatings") or []
    measured = [t for t in takes if t.get("measure")]
    print(f"sentences {len(takes)} (measured {len(measured)}), ratings {len(ratings)}")

    # 1–2: the lines on natives' readings, by style
    by_style = defaultdict(list)
    for t in measured:
        if t["role"] == "native":
            by_style[t["style"]].append(flags(t["measure"]))
    print("\nnatives' readings flagged by the app's lines (share):")
    for style in ("natural", "careful", "verySlow", "oneByOne", "brokenWord"):
        f = by_style.get(style)
        if not f:
            continue
        line = "  ".join(f"{k} {np.mean([x[k] for x in f]):.0%}" for k in ("slow", "pauses", "narrow"))
        caught = np.mean([x["slow"] or x["pauses"] for x in f])
        print(f"  {style:11s} n={len(f):3d}  {line}  speed-or-pauses {caught:.0%}")

    # 3: a native's own breaks against the pauses the phone found
    marked = found_marked = pauses = unmarked_pauses = 0
    breaths = found_breaths = 0
    for t in measured:
        if t["role"] != "native" or not t.get("gaps"):
            continue
        g = t["gaps"]
        n_marks = sum(x != "none" for x in g)
        n_breath = sum(x == "breath" for x in g)
        p = len(t["measure"]["pauses"])
        marked += n_marks
        breaths += n_breath
        pauses += p
        # Without syllable times the phone's pauses cannot be placed on a space; counted per sentence instead.
        found_marked += min(n_marks, p)
        found_breaths += min(n_breath, p)
        unmarked_pauses += max(0, p - n_marks)
    if marked or pauses:
        print(f"\nnatives' own marks: breaks+breaths {marked} (breaths {breaths}), pauses found {pauses}")
        if marked:
            print(f"  marks the phone had a pause for (per sentence, by count): {found_marked}/{marked}"
                  f" = {found_marked / marked:.0%}; breaths {found_breaths}/{max(breaths, 1)}")
        print(f"  pauses beyond the reader's marks: {unmarked_pauses}")

    # 4: learners' sentences rated by ear
    by_id = {t["id"]: t for t in measured}
    rows = [(r, by_id[r["takeID"]]) for r in ratings if r["takeID"] in by_id]
    if rows:
        print(f"\nlearners' sentences rated: {len(rows)} (raters {len({r['rater'] for r, _ in rows})})")
        rate = [t["measure"]["rate"] for _, t in rows]
        pps = [len(t["measure"]["pauses"]) / max(t["measure"]["syllables"], 1) for _, t in rows]
        for key in ("understood", "natural"):
            v = [r[key] for r, _ in rows]
            print(f"  {key:10s} mean {np.mean(v):.2f}   Spearman with speed {spearman(v, rate)}, with pauses/syll"
                  f" {spearman(v, pps)}")
        by_speed = defaultdict(list)
        for (r, _), x in zip(rows, rate):
            by_speed[r["speed"]].append(x)
        print("  speed rating → measured speed (median syll/s): "
              + ", ".join(f"{k} {np.median(v):.2f} (n={len(v)})" for k, v in by_speed.items()))
        odd = sum(g == "odd" for r, _ in rows for g in r["gaps"])
        wanted = sum(g == "wanted" for r, _ in rows for g in r["gaps"])
        tone = sum(s == "tone" for r, _ in rows for s in r["spots"])
        sound = sum(s == "sound" for r, _ in rows for s in r["spots"])
        chars = sum(len(r["spots"]) for r, _ in rows)
        print(f"  marks: odd breaks {odd}, wanted breaks {wanted}; characters off in tone {tone}, in sound {sound}"
              f" (of {chars})")
        flagged = [flags(t["measure"]) for _, t in rows]
        nat = [r["natural"] for r, _ in rows]
        hit = [f["slow"] or f["pauses"] for f in flagged]
        lo = [h for h, n in zip(hit, nat) if n <= 2]
        hi = [h for h, n in zip(hit, nat) if n >= 4]
        if lo or hi:
            print(f"  flagged by speed-or-pauses: natural ≤2 {np.mean(lo) if lo else float('nan'):.0%} (n={len(lo)}),"
                  f" natural ≥4 {np.mean(hi) if hi else float('nan'):.0%} (n={len(hi)})")


def selftest():
    m = dict(syllables=12, rate=4.5, pauses=[], range=8.0, start=0.1, end=2.8)
    assert not any(flags(m).values())
    assert flags(dict(m, rate=3.0))["slow"]
    assert flags(dict(m, pauses=[[1.0, 1.3], [1.6, 1.9]]))["pauses"]
    assert not flags(dict(m, syllables=13, pauses=[[1.0, 1.3]]))["pauses"]   # 1 in 12 is already over 0.083, as on the phone
    assert spearman([1, 2, 3, 4], [2, 4, 6, 8]) == 1.0
    print("selftest ok")


if __name__ == "__main__":
    if sys.argv[1:] == ["--selftest"]:
        selftest()
    else:
        main(Path(sys.argv[1]))
