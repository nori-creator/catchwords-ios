"""How much does the review gate depend on the learner's voice range being measured the way the judge learned it?
(2026-12-08, a lab step)

The tone judge (`ToneJudge.json`) learned every Common Voice speaker on a range taken from their speech: the 5th…95th
percentile of their voiced pitch, widened ×1.25 around its middle (`SpeakerRange.from_speech`). The app measures a
learner's range from a glide 「あー」 from the lowest to the highest comfortable pitch (`SpeakerRange.fromGlide`) — a
different measure, and ×1.25 was a first guess at the ratio. If a learner's glide is wider than their speech ×1.25, or
sits higher or lower, every syllable they say is placed on the 1…5 levels differently from how the judge learned.

Here each judged speaker's range is moved on purpose — its width ×0.8…×2, its middle −3…+3 semitones — and the same
words (natives, the word said right / near / with a tone changed) are judged again with the app's weights. The judge has
heard these speakers in training, so the numbers at ×1.0 are a little better than the five-fold ones; what matters
here is how much they change.

Writes totals only (`range_sensitivity.json`).

    python -I range_sensitivity.py <cv gate cache.pkl> [ToneJudge.json]
    python -I range_sensitivity.py --words <cv gate cache.pkl> [ToneJudge.json]   # range from K of the speaker's words
"""
from __future__ import annotations

import json
import pickle
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
from citation_eval import AppJudge  # noqa: E402
from cv_tone_judge import WRONG, features, gate_fails  # noqa: E402

APP = HERE.parent.parent / "ios/CatchWords/Resources/Pronunciation/ToneJudge.json"
NAMES = ("native", "word_right", "word_near", "word_wrong", "native_wrong")
WIDTHS = (0.8, 1.0, 1.25, 1.5, 1.75, 2.0)
SHIFTS = (-3.0, -1.5, 0.0, 1.5, 3.0)
LINE = 0.05


def moved(r: E.SpeakerRange, width: float, shift: float) -> E.SpeakerRange:
    mid, half = (r.low + r.high) / 2 + shift, (r.high - r.low) / 2 * width
    return E.SpeakerRange(mid - half, mid + half)


class Batch:
    """The app's judge on many rows at once (same arithmetic as `AppJudge.chances`)."""

    def __init__(self, judge: AppJudge):
        self.j = judge

    def chances(self, X: np.ndarray) -> np.ndarray:
        x = (X - self.j.mean) / self.j.scale
        total = np.zeros((len(X), len(self.j.tones)))
        for w1, b1, w2, b2 in self.j.members:
            h = np.maximum(0, x @ w1.T + b1)
            z = h @ w2.T + b2
            e = np.exp(z - z.max(1, keepdims=True))
            total += e / e.sum(1, keepdims=True)
        return total / len(self.j.members)


def rows_for(records, ranges, batch: Batch, tones_idx: dict, width: float, shift: float):
    feats, where = [], []
    for i, rec in enumerate(records):
        rng = moved(ranges[rec["spk"]], width, shift)
        items = [("native", rec["take"])] + [(k, v) for k, v in rec["variants"].items() if k in NAMES]
        for name, take in items:
            if take is None:
                continue
            nz = E.normalize(take, rng)
            place = "alone" if name.startswith("word_") else rec.get("pos", "alone")
            for j in range(rec["n"]):
                feats.append(features(nz, rec["tones"], j, place))
                where.append((i, name, j))
    P = batch.chances(np.array(feats, float))
    out = [dict(tones=r["tones"], p={}, n=r["n"]) for r in records]
    for (i, name, j), row in zip(where, P):
        said = E.surface(records[i]["tones"])[j]
        if name not in out[i]["p"]:
            out[i]["p"][name] = [0.0] * records[i]["n"]
        out[i]["p"][name][j] = float(row[tones_idx[said]]) if said in tones_idx else 0.0
    return out


def rates(rows) -> dict:
    out = {}
    for name in NAMES:
        v = [gate_fails(x, name, LINE) for x in rows if name in x["p"]]
        if v:
            out[name] = float(np.mean(v) if name in WRONG else 1 - np.mean(v))
    return out


def main():
    cache = Path(sys.argv[1])
    judge = AppJudge(Path(sys.argv[2]) if len(sys.argv) > 2 else APP)
    data = pickle.loads(cache.read_bytes())
    ranges = data["ranges"]
    records = [r for r in data["records"] if r["spk"] in ranges]
    rng = np.random.default_rng(3)
    records = [records[i] for i in rng.permutation(len(records))[:6000]]
    batch = Batch(judge)
    idx = {t: i for i, t in enumerate(judge.tones)}
    spans = [ranges[s].high - ranges[s].low for s in {r["spk"] for r in records}]
    print(f"{len(records)} words; the speakers' ranges (speech ×1.25): median {np.median(spans):.1f} st, "
          f"p10 {np.percentile(spans, 10):.1f}, p90 {np.percentile(spans, 90):.1f}", flush=True)
    result = dict(words=len(records), range_semitones=dict(median=float(np.median(spans)),
                                                          p10=float(np.percentile(spans, 10)),
                                                          p90=float(np.percentile(spans, 90))), line=LINE, grid={})
    print(f"\nline {LINE}: " + "  ".join(f"{n}({'止める' if n in WRONG else '通す'})" for n in NAMES))
    for width in WIDTHS:
        for shift in SHIFTS:
            if width != 1.0 and shift != 0.0:
                continue
            r = rates(rows_for(records, ranges, batch, idx, width, shift))
            result["grid"][f"width {width} shift {shift:+.1f}"] = r
            print(f"  width ×{width:<4} middle {shift:+.1f} st: " + "  ".join(f"{100 * r[n]:5.1f}%" for n in NAMES if n in r),
                  flush=True)
    # both at once: a wider range that also sits lower / higher
    for width in (1.5, 2.0):
        for shift in (-1.5, 1.5):
            r = rates(rows_for(records, ranges, batch, idx, width, shift))
            result["grid"][f"width {width} shift {shift:+.1f}"] = r
            print(f"  width ×{width:<4} middle {shift:+.1f} st: " + "  ".join(f"{100 * r[n]:5.1f}%" for n in NAMES if n in r),
                  flush=True)
    HERE.joinpath("range_sensitivity.json").write_text(json.dumps(result, ensure_ascii=False, indent=1) + "\n")


WORDS_WIDEN = float(__import__("os").environ.get("WORDS_WIDEN", E.SPEECH_TO_GLIDE))


def from_words(takes, widen: float | None = None) -> E.SpeakerRange | None:
    """The speaker's range the way the judge learned it (5th…95th percentile of voiced pitch ×`widen`), but from a few
    words they said instead of their sentences — what the app could gather from a learner's spoken answers."""
    p = sorted(x for t in takes for s in t.syllables for x in s.pitch if x is not None and np.isfinite(x))
    if len(p) < 60:
        return None
    return E.SpeakerRange.from_speech(E.percentile(p, 0.05), E.percentile(p, 0.95), widen or WORDS_WIDEN)


def words_mode(cache: Path, judge_path: Path, ks=(5, 10, 20, 40)):
    """Each speaker's range from K of their own words (never the words judged), against the range from their sentences."""
    judge = AppJudge(judge_path)
    data = pickle.loads(cache.read_bytes())
    ranges = data["ranges"]
    by_spk: dict[str, list] = {}
    for r in data["records"]:
        if r["spk"] in ranges and r["take"] is not None:
            by_spk.setdefault(r["spk"], []).append(r)
    rng = np.random.default_rng(7)
    calib, judged = {}, []
    for spk, recs in by_spk.items():
        if len(recs) < max(ks) + 10:
            continue
        order = rng.permutation(len(recs))
        calib[spk] = [recs[i] for i in order[:max(ks)]]          # the first K of these are the K words
        judged += [recs[i] for i in order[max(ks):max(ks) + 20]]
    batch, idx = Batch(judge), {t: i for i, t in enumerate(judge.tones)}
    result = dict(speakers=len(calib), words=len(judged), line=LINE, table={})
    print(f"{len(calib)} speakers, {len(judged)} words judged (20 each); range from K other words of theirs")
    print(f"\nline {LINE}: " + "  ".join(f"{n}({'止める' if n in WRONG else '通す'})" for n in NAMES))
    base = rates(rows_for(judged, ranges, batch, idx, 1.0, 0.0))
    result["table"]["sentences (as learned)"] = base
    print("  their sentences     : " + "  ".join(f"{100 * base[n]:5.1f}%" for n in NAMES if n in base), flush=True)
    for k in ks:
        got = {s: from_words([r["take"] for r in calib[s][:k]]) for s in calib}
        ok = [r for r in judged if got.get(r["spk"]) is not None]
        width = [(got[s].high - got[s].low) / (ranges[s].high - ranges[s].low) for s in got if got[s] is not None]
        mid = [(got[s].high + got[s].low - ranges[s].high - ranges[s].low) / 2 for s in got if got[s] is not None]
        r = rates(rows_for(ok, {**ranges, **{s: v for s, v in got.items() if v is not None}}, batch, idx, 1.0, 0.0))
        result["table"][f"{k} words"] = dict(r, width_ratio_median=float(np.median(width)),
                                             width_ratio_p10=float(np.percentile(width, 10)),
                                             width_ratio_p90=float(np.percentile(width, 90)),
                                             middle_shift_median=float(np.median(mid)),
                                             middle_shift_abs_p90=float(np.percentile(np.abs(mid), 90)))
        print(f"  {k:3d} words           : " + "  ".join(f"{100 * r[n]:5.1f}%" for n in NAMES if n in r)
              + f"   (width ×{np.median(width):.2f} [{np.percentile(width, 10):.2f}…{np.percentile(width, 90):.2f}],"
              f" middle {np.median(mid):+.1f} st, |shift| p90 {np.percentile(np.abs(mid), 90):.1f})", flush=True)
    result["widen"] = WORDS_WIDEN
    HERE.joinpath("range_from_words.json" if WORDS_WIDEN == E.SPEECH_TO_GLIDE else f"range_from_words_{WORDS_WIDEN}.json").write_text(json.dumps(result, ensure_ascii=False, indent=1) + "\n")


def flattened(take, mid: float, f: float):
    """The same word said with its pitch movements ×`f` around the speaker's middle (a learner who speaks flatter)."""
    if take is None:
        return None
    from dataclasses import replace
    return replace(take, syllables=[replace(s, pitch=[None if x is None else mid + f * (x - mid) for x in s.pitch])
                                    for s in take.syllables])


def floored(r: E.SpeakerRange | None, floor: float) -> E.SpeakerRange | None:
    if r is None or r.high - r.low >= floor:
        return r
    mid = (r.low + r.high) / 2
    return E.SpeakerRange(mid - floor / 2, mid + floor / 2)


def compress_mode(cache: Path, judge_path: Path, k: int = 20, factors=(1.0, 0.7, 0.5)):
    """A learner who speaks flatter than natives: every word (the K calibration words and the judged ones) with its pitch
    movements ×f. Judged on (A) the speaker's natural range — what a glide mapped exactly would give, (B) the range from
    their K flattened words, (C) the same with a floor at the natives' 10th-percentile width."""
    judge = AppJudge(judge_path)
    data = pickle.loads(cache.read_bytes())
    ranges = data["ranges"]
    floor = float(np.percentile([r.high - r.low for r in ranges.values() if r is not None], 10))
    by_spk: dict[str, list] = {}
    for r in data["records"]:
        if r["spk"] in ranges and r["take"] is not None:
            by_spk.setdefault(r["spk"], []).append(r)
    rng = np.random.default_rng(7)
    calib, judged = {}, []
    for spk, recs in by_spk.items():
        if len(recs) < 50:
            continue
        order = rng.permutation(len(recs))
        calib[spk] = [recs[i] for i in order[:k]]
        judged += [recs[i] for i in order[40:60]]
    batch, idx = Batch(judge), {t: i for i, t in enumerate(judge.tones)}
    result = dict(speakers=len(calib), words=len(judged), k=k, floor_semitones=floor, line=LINE, table={})
    print(f"{len(calib)} speakers, {len(judged)} words; floor {floor:.1f} st (natives' 10th percentile width)")
    print(f"\nline {LINE}: " + "  ".join(f"{n}({'止める' if n in WRONG else '通す'})" for n in NAMES))
    for f in factors:
        mids = {s: (ranges[s].low + ranges[s].high) / 2 for s in calib}
        flat = [dict(r, take=flattened(r["take"], mids[r["spk"]], f),
                     variants={n: flattened(v, mids[r["spk"]], f) for n, v in r["variants"].items()}) for r in judged]
        words = {s: from_words([flattened(r["take"], mids[s], f) for r in calib[s]]) for s in calib}
        for name, rr in (("A natural range", ranges),
                         ("B from the words", {**ranges, **{s: v for s, v in words.items() if v is not None}}),
                         ("C words, floor", {**ranges, **{s: floored(v, floor) for s, v in words.items() if v is not None}})):
            r = rates(rows_for(flat, rr, batch, idx, 1.0, 0.0))
            result["table"][f"x{f} {name}"] = r
            print(f"  pitch ×{f:<3} {name:17s}: " + "  ".join(f"{100 * r[n]:5.1f}%" for n in NAMES if n in r), flush=True)
    HERE.joinpath("range_compressed.json").write_text(json.dumps(result, ensure_ascii=False, indent=1) + "\n")


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "--words":   # --words <cache> [ToneJudge.json]
        words_mode(Path(sys.argv[2]), Path(sys.argv[3]) if len(sys.argv) > 3 else APP)
    elif len(sys.argv) > 1 and sys.argv[1] == "--flat":   # --flat <cache> [ToneJudge.json]
        compress_mode(Path(sys.argv[2]), Path(sys.argv[3]) if len(sys.argv) > 3 else APP)
    else:
        main()
