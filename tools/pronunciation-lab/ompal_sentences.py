"""Do the sentence measures follow teachers' ratings of real learners? (2026-12-08, OMPAL)

`sentence_score.py` checked each sentence measure (speed, pauses, rhythm, the pitch's width) against held-out Taiwanese
and against natives' sentences changed to sound like a learner's (WORLD). This checks them on real learners: OMPAL's
46 French-speaking learners and 3 natives read the same 84 sentences, and three teachers rated each learner sentence
1–5 for fluency, prosody and accuracy (`ompal_prepare.py`; CC BY 4.0; the clips stay in the lab, only totals leave it).

For each learner sentence: the measures of `sentence_norms.per_sentence` (each speaker's pitch against their own middle),
the same measures against the OMPAL natives' median on the same sentence (so a long sentence is not "slow"), and the
lines from Common Voice's Taiwanese (`sentence_score.json` → exact.lines; a learner goes under rate / npvi / varco /
range, over pauses / particle). The app's own three (`SentenceProsody`: speed, pauses and the pitch's width from the
recording alone, `sentence_score.from_voice`, lines from_voice.lines) are `voice_*`. Reported: the rank correlation (Spearman) of each measure with each rating, and the
share of sentences each line flags for sentences rated high (≥ 4.5), middle (3.5–4.5) and low (< 3.5) on fluency /
prosody — a measure worth showing a learner flags more as the rating falls, and few of the natives.

    python -I ompal_sentences.py <layout dir> <aligned.jsonl> <labels.json> [workers]     # results/ompal_sentences.json
"""
from __future__ import annotations

import json
import os
import pickle
import sys
from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np
from scipy.stats import spearmanr

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from cv_gate_eval import load  # noqa: E402
from sentence_norms import per_sentence  # noqa: E402
from sentence_score import from_voice, measure as measure_sentence  # noqa: E402

RESULTS = HERE / "results" / "ompal_sentences.json"
SCORE = json.loads((HERE / "sentence_score.json").read_text())
LINES = dict(SCORE["exact"]["lines"])
# the app's own measures (`SentenceProsody`, the recording alone) and their lines (`SentenceNorms`)
LINES.update({f"voice_{k}": v for k, v in SCORE["from_voice"]["lines"].items()})
WIDE = SCORE["from_voice"]["norms"]["range"]["p95"]     # natives' 95th percentile of the pitch's width
LOW_SIDE = {"rate", "npvi", "varco", "range", "voice_rate", "voice_range"}   # a learner goes under these
HIGH_SIDE = {"pauses_per_syl", "particle", "voice_pauses_per_syl"}          # and over these
MEASURES = ["rate", "pauses_per_syl", "npvi", "varco", "final", "pre_pause", "particle", "range", "declination",
            "voice_rate", "voice_pauses_per_syl", "voice_range"]
RATINGS = ["fluency", "prosody", "accuracy"]


def speaker_pass(args):
    root, spk, utts = args
    out = []
    for u in utts:
        try:
            x = load(root / "test" / "wav" / spk / u["utt"])
        except (OSError, ValueError, AssertionError):
            continue
        if len(u["syllables"]) < 4:
            continue
        m = measure_sentence(x, u["syllables"])
        m["voice"] = from_voice(m) or {}
        del m["raw"]
        out.append((u["utt"][:-4], m))
    return spk, out


def flagged(name: str, v: float) -> bool | None:
    if name in LOW_SIDE:
        return v < LINES[name]
    if name in HIGH_SIDE:
        return v > LINES[name]
    return None


def main():
    root, aligned, labels = Path(sys.argv[1]), Path(sys.argv[2]), json.loads(Path(sys.argv[3]).read_text())
    workers = int(sys.argv[4]) if len(sys.argv) > 4 else 4
    by = defaultdict(list)
    for line in aligned.open():
        u = json.loads(line)
        by[u["spk"]].append(u)
    rows = []                                             # (utt, native, sentence text, ratings, measures)
    cache = Path(os.environ["OMPAL_SENT_CACHE"]) if os.environ.get("OMPAL_SENT_CACHE") else None
    if cache and cache.exists():
        rows = pickle.loads(cache.read_bytes())
    else:
        rows = measure(root, by, labels, workers)
        if cache:
            cache.write_bytes(pickle.dumps(rows))
    report(rows)


def measure(root, by, labels, workers):
    rows = []
    with ProcessPoolExecutor(workers) as ex:
        for spk, sents in ex.map(speaker_pass, [(root, s, v) for s, v in by.items()]):
            voiced = [p for _, s in sents for p in s["voiced"]]
            if not voiced:
                continue
            ref = float(np.median(voiced))
            for utt, s in sents:
                lab = labels.get(utt)
                if lab is None:
                    continue
                m = per_sentence(s, ref)
                m.update({f"voice_{k}": v for k, v in s["voice"].items() if v is not None})
                rows.append(dict(native=lab["native"], text=lab["text"], ratings={k: lab.get(k) for k in RATINGS}, m=m))
    return rows


def partial(x, y, z) -> float:
    """Spearman of x and y with z's (rank) part taken out of both."""
    rx, ry, rz = (np.argsort(np.argsort(v)).astype(float) for v in (x, y, z))
    res = [a - np.polyval(np.polyfit(rz, a, 1), rz) for a in (rx, ry)]
    return float(np.corrcoef(*res)[0, 1])


def report(rows):
    # the natives' median of each measure on the same sentence
    native_on = defaultdict(lambda: defaultdict(list))
    for r in rows:
        if r["native"]:
            for k, v in r["m"].items():
                native_on[r["text"]][k].append(v)
    for r in rows:
        r["rel"] = {k: v - float(np.median(native_on[r["text"]][k])) for k, v in r["m"].items()
                    if native_on[r["text"]].get(k)}
    learners = [r for r in rows if not r["native"]]
    natives = [r for r in rows if r["native"]]
    out = dict(learner_sentences=len(learners), native_sentences=len(natives), lines=LINES,
               spearman={}, spearman_same_sentence={}, flagged={}, medians={})
    print(f"learner sentences {len(learners)}, native sentences {len(natives)}")
    print("\n Spearman with the teachers' ratings (learners): measure / against natives on the same sentence")
    for name in MEASURES:
        cells, cells_rel = {}, {}
        for rating in RATINGS:
            pairs = [(r["m"][name], r["ratings"][rating]) for r in learners if name in r["m"] and r["ratings"][rating] is not None]
            rel = [(r["rel"][name], r["ratings"][rating]) for r in learners if name in r["rel"] and r["ratings"][rating] is not None]
            if len(pairs) >= 30:
                cells[rating] = round(float(spearmanr(*zip(*pairs)).statistic), 3)
            if len(rel) >= 30:
                cells_rel[rating] = round(float(spearmanr(*zip(*rel)).statistic), 3)
        out["spearman"][name], out["spearman_same_sentence"][name] = cells, cells_rel
        n = sum(name in r["m"] for r in learners)
        print(f"  {name:15s} n={n:4d}  " + "  ".join(f"{k} {cells.get(k, float('nan')):+.2f} / {cells_rel.get(k, float('nan')):+.2f}"
                                                for k in RATINGS))
        out["medians"][name] = dict(
            natives=round(float(np.median([r["m"][name] for r in natives if name in r["m"]] or [np.nan])), 3),
            learners=round(float(np.median([r["m"][name] for r in learners if name in r["m"]] or [np.nan])), 3))
    print("\n share flagged by the Common Voice line: natives | learners rated high (≥4.5) / middle / low (<3.5)")
    for rating in ("fluency", "prosody"):
        out["flagged"][rating] = {}
        for name in MEASURES:
            if flagged(name, 0.0) is None:
                continue
            def share(rs):
                f = [flagged(name, r["m"][name]) for r in rs if name in r["m"]]
                return (round(100 * float(np.mean(f)), 1), len(f)) if f else (None, 0)
            bands = dict(
                natives=share(natives),
                high=share([r for r in learners if (r["ratings"][rating] or 0) >= 4.5]),
                middle=share([r for r in learners if 3.5 <= (r["ratings"][rating] or 0) < 4.5]),
                low=share([r for r in learners if r["ratings"][rating] is not None and r["ratings"][rating] < 3.5]))
            out["flagged"][rating][name] = bands
            print(f"  {rating:8s} {name:15s} " + "  ".join(f"{b} {v[0]}% ({v[1]})" for b, v in bands.items()))
    # Does a measure tell the ratings anything once speed is known? (slow readers may also say each tone bigger)
    print("\n Spearman with the rating, speed (rate) taken out")
    out["spearman_without_speed"] = {}
    for name in MEASURES:
        if name == "rate":
            continue
        cells = {}
        for rating in RATINGS:
            rs = [r for r in learners if name in r["m"] and r["ratings"][rating] is not None]
            if len(rs) >= 30:
                cells[rating] = round(partial([r["m"][name] for r in rs], [r["ratings"][rating] for r in rs],
                                              [r["m"]["rate"] for r in rs]), 3)
        out["spearman_without_speed"][name] = cells
        print(f"  {name:15s} " + "  ".join(f"{k} {v:+.2f}" for k, v in cells.items()))
    # the pitch's width by rating band: median semitones, natives for comparison
    out["range_by_prosody"] = {}
    for band, lo, hi in (("high", 4.5, 9), ("middle", 3.5, 4.5), ("low", 0, 3.5)):
        v = [r["m"]["range"] for r in learners if "range" in r["m"] and lo <= (r["ratings"]["prosody"] or -1) < hi]
        out["range_by_prosody"][band] = dict(median=round(float(np.median(v)), 2), n=len(v))
    v = [r["m"]["range"] for r in natives if "range" in r["m"]]
    out["range_by_prosody"]["natives"] = dict(median=round(float(np.median(v)), 2), n=len(v))
    print("\n pitch width (semitones, 5–95 %) by prosody rating:", out["range_by_prosody"])
    # the app's width over the natives' 95th percentile (too wide), by prosody rating
    out["too_wide"] = {}
    for band, rs in (("natives", natives),
                     ("high", [r for r in learners if (r["ratings"]["prosody"] or 0) >= 4.5]),
                     ("middle", [r for r in learners if 3.5 <= (r["ratings"]["prosody"] or 0) < 4.5]),
                     ("low", [r for r in learners if r["ratings"]["prosody"] is not None and r["ratings"]["prosody"] < 3.5])):
        f = [r["m"]["voice_range"] > WIDE for r in rs if "voice_range" in r["m"]]
        out["too_wide"][band] = (round(100 * float(np.mean(f)), 1) if f else None, len(f))
    print(" app's width over the natives' 95th percentile, by prosody rating:", out["too_wide"])
    RESULTS.write_text(json.dumps(out, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
