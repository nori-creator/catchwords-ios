"""Exaggerated 2nd and 3rd tones for 聞き分け 2.0 (2026-12-09): how far can a model's melody be widened with the app's
TD-PSOLA and still be heard as its own tone — and heard further from the tone it is mixed up with?

The plan (design doc, 12/7 「聞き分け 2.0」): the 2nd and 3rd tones start exaggerated and come back to natural as the
learner answers right. Cao, Pavlik & Bidelman (2024, Frontiers in Psychology 15, 1403816; read from the abstract): a wider
F0 range helped English speakers identify Tones 2 and 3 but made Tones 1 and 4 harder — so only 2 and 3 are widened.

Each 全字庫 syllable (數位發展部，CNS11643中文標準交換碼全字庫網站; one syllable said alone, a woman and a man) is
resynthesised as `GoldenVoice.remake` does (TD-PSOLA, length kept), its melody widened by k around
  A  the syllable's mean pitch (start and end both move), or
  B  the syllable's onset (the first 15 % of its voiced frames: the start stays, the movement grows),
then measured again as the app measures and judged by the app's tone judge (`ToneJudge.json`, learned from Taiwanese
speakers). Counted per tone and k: the judge's top tone, the chance of the tone said and of the tone it is most often
mixed up with (1 ↔ 4, 2 ↔ 3), the margin (chance said − the highest other) — all without the dip rule, which credits a
learner's careful 3rd and is not a listener — the review's line with the dip rule (`p≥.05`), the melody's span in levels
and where the pitch lands (semitones from the target). k = 1 is the resynthesis alone.

    python -I exaggerate.py <Voice.zip> [per voice]     # results/exaggerate.json (totals only)
    python -I exaggerate.py <Voice.zip> 400 1.15,1.3,1.5   # the app's steps: anchor B, tones 2 and 3 only;
                                                            # results/exaggerate_steps.json

The same seed picks the same syllables for the same count, so a steps run lines up with the full one. A steps run also
checks each widening as the app does before playing it (`ToneFading.keeps`): measured on the plain recording's own
range (`ToneVariants.range(of:)`: its 5th–95th pitch percentiles ± 3 semitones, widened as speech), kept when the
judge (dip rule on) gives its tone at least the review's line 0.05, or no less than the plain recording when the judge
already doubts that one — and how the app's ladder then plays: from the strongest step down to the first kept.
"""
from __future__ import annotations

import json
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
import improvement as I  # noqa: E402
import cv_tone_judge as T  # noqa: E402
from careful_third import with_dip  # noqa: E402
from citation_eval import APP_JUDGE, AppJudge, padded, tone_of, voices  # noqa: E402
from own_range_model import SR, UNVOICED_STEP  # noqa: E402

FACTORS = (1.0, 1.25, 1.5, 1.75, 2.0)
ONSET = 0.15
PARTNER = {1: 4, 2: 3, 3: 2, 4: 1}


def widened(x: np.ndarray, k: float, anchor: str) -> tuple[np.ndarray, list[tuple[float, float]]]:
    """TD-PSOLA (`own_range_model.shifted`'s marks and overlap-add) with each voiced moment's smoothed pitch moved to
    a + k·(pitch − a), the frame's own wobble kept up to ±0.6 st; also [(own st, target st)] for the landing check."""
    fr = I.frames(x)
    pitch = np.array([np.nan if p is None else p for p in E.track(fr)])
    first = fr[0].time
    step = fr[1].time - fr[0].time if len(fr) > 1 else 0.01
    n = len(x)
    voiced = pitch[~np.isnan(pitch)]
    if len(voiced) == 0:
        return x, []
    if anchor == "A":
        a = float(voiced.mean())
    else:
        a = float(voiced[:max(1, int(round(ONSET * len(voiced))))].mean())

    def frame(sample):
        return int(round((sample / SR - first) / step))

    def own(sample):
        i = frame(sample)
        return pitch[i] if 0 <= i < len(pitch) and not np.isnan(pitch[i]) else None

    def smooth(i):
        near = pitch[max(0, i - 4):i + 5]
        near = near[~np.isnan(near)]
        return float(near.mean()) if len(near) else None

    def target(sample):
        o = own(sample)
        if o is None:
            return None
        tr = smooth(frame(sample)) or o
        return a + k * (tr - a) + float(np.clip(o - tr, -0.6, 0.6))

    marks = []
    s = 0
    while s < n:
        st = own(s)
        if st is None:
            marks.append((s, UNVOICED_STEP, False))
            s += UNVOICED_STEP
            continue
        period = max(20, int(SR / E.hertz(st)))
        lo, hi = max(0, s - period // 3), min(n, s + period // 3 + 1)
        if hi > lo:
            s = lo + int(np.argmax(np.abs(x[lo:hi])))
        marks.append((s, period, True))
        s += period
    at = np.array([m[0] for m in marks], float)
    y = np.zeros(n + 2048)
    w = np.zeros(n + 2048)
    t = 0.0
    while t < n:
        j = int(np.argmin(np.abs(at - t)))
        m_at, period, is_voiced = marks[j]
        new_period = float(UNVOICED_STEP)
        if is_voiced:
            original = SR / period
            hz = original
            tg = target(int(t))
            if tg is not None:
                hz = E.hertz(tg)
            hz = min(max(hz, original / 2), original * 2)
            new_period = SR / hz
        half = period
        origin = int(round(t)) - half
        src_i = np.arange(m_at - half, m_at + half)
        dst_i = origin + np.arange(2 * half)
        ok = (src_i >= 0) & (src_i < n) & (dst_i >= 0) & (dst_i < len(y))
        win = 0.5 - 0.5 * np.cos(2 * np.pi * np.arange(2 * half) / (2 * half))
        np.add.at(y, dst_i[ok], x[src_i[ok]] * win[ok])
        np.add.at(w, dst_i[ok], win[ok])
        t += max(new_period, 20)
    out = (y[:n] / np.maximum(w[:n], 0.3)).astype(np.float32)
    pairs = []
    for i, p in enumerate(pitch):
        if np.isnan(p):
            continue
        tr = smooth(i) or p
        pairs.append((float(p), a + k * (tr - a) + float(np.clip(p - tr, -0.6, 0.6))))
    return out, pairs


def landing(moved: np.ndarray, pairs: list[tuple[float, float]], x: np.ndarray) -> float | None:
    """Median |measured − target| (semitones) over frames voiced in both."""
    a = E.track(I.frames(x))
    b = E.track(I.frames(moved))
    targets = iter(pairs)
    gaps = []
    for p, q in zip(a, b):
        if p is None:
            continue
        tg = next(targets, None)
        if tg is None:
            break
        if q is not None:
            gaps.append(abs(q - tg[1]))
    return float(np.median(gaps)) if gaps else None


def main():
    zip_path = Path(sys.argv[1])
    per_voice = int(sys.argv[2]) if len(sys.argv) > 2 else 400
    steps = [float(v) for v in sys.argv[3].split(",")] if len(sys.argv) > 3 else None
    factors = tuple(steps) if steps else FACTORS
    anchors = ("B",) if steps else ("A", "B")
    tones = (2, 3) if steps else (1, 2, 3, 4)
    judge = AppJudge(APP_JUDGE)
    rng = np.random.default_rng(11)
    data = voices(zip_path)
    rows = defaultdict(list)       # (voice, tone, anchor, k) -> [dict]
    ladder: dict = {}              # (tone,) -> [{k: kept}] per syllable (steps runs)
    for voice, items in data.items():
        pitches = []
        for _, x in items:
            pitches += [p for p in E.track(I.frames(padded(x))) if p is not None]
        p = sorted(pitches)
        rr = E.SpeakerRange.from_speech(E.percentile(p, 0.05), E.percentile(p, 0.95))
        pick = [items[i] for i in rng.choice(len(items), size=min(per_voice, len(items)), replace=False)]
        for n_done, (stem, x) in enumerate(pick):
            tone = tone_of(stem)
            if tone not in tones:
                continue
            xp = padded(x)
            app_range, plain_chance = None, None
            if steps:
                plain = E.analyze_frames(I.frames(xp), 1)
                if plain is not None and len(plain.pitch_percentiles) == 3:
                    pp = plain.pitch_percentiles
                    app_range = E.SpeakerRange.from_speech(pp[0] - 3, pp[2] + 3)
                if app_range is not None:
                    nzp = E.normalize(plain, app_range)
                    plain_chance = with_dip(dict(judge.chances(T.features(nzp, [tone], 0))).get(tone, 0.0),
                                            nzp[0].levels, tone)
                ladder.setdefault((tone,), []).append({})
            for anchor in anchors:
                for k in factors:
                    if anchor == "B" and k == 1.0:
                        continue          # the same resynthesis as A at k = 1
                    moved, pairs = widened(xp, k, anchor)
                    take = E.analyze_frames(I.frames(moved), 1)
                    if take is None:
                        rows[(voice, tone, anchor, k)].append(None)
                        continue
                    nz = E.normalize(take, rr)
                    c = dict(judge.chances(T.features(nz, [tone], 0)))
                    other = max(v for t, v in c.items() if t != tone)
                    kept = None
                    if app_range is not None and plain_chance is not None:
                        nza = E.normalize(take, app_range)
                        chance = with_dip(dict(judge.chances(T.features(nza, [tone], 0))).get(tone, 0.0),
                                          nza[0].levels, tone)
                        kept = chance >= 0.05 or chance >= plain_chance
                    if steps:
                        ladder[(tone,)][-1][k] = bool(kept)
                    rows[(voice, tone, anchor, k)].append(dict(
                        top=max(c, key=c.get) == tone, p=c[tone], partner=c.get(PARTNER[tone], 0.0),
                        gate=with_dip(c.get(tone, 0.0), nz[0].levels, tone) >= 0.05,
                        margin=c[tone] - other, land=landing(moved, pairs, xp), kept=kept,
                        span=float(max(nz[0].levels) - min(nz[0].levels))))
            if n_done % 100 == 99:
                print(f"  {voice} {n_done + 1}/{len(pick)}", flush=True)
    table = {}
    print("tone anchor   k     n   top    p≥.05  p med   partner med  margin med  span med  land med st")
    for tone in tones:
        for anchor in anchors:
            for k in factors:
                rs = [r for v in ("F", "M") for r in rows.get((v, tone, "A" if k == 1.0 else anchor, k), [])]
                ok = [r for r in rs if r is not None]
                if not ok or (anchor == "B" and k == 1.0):
                    continue
                lands = [r["land"] for r in ok if r["land"] is not None]
                row = dict(n=len(rs), unmeasured=len(rs) - len(ok),
                           top=float(np.mean([r["top"] for r in ok])),
                           passes=float(np.mean([r["gate"] for r in ok])),
                           p_median=float(np.median([r["p"] for r in ok])),
                           partner_median=float(np.median([r["partner"] for r in ok])),
                           margin_median=float(np.median([r["margin"] for r in ok])),
                           span_median=float(np.median([r["span"] for r in ok])),
                           kept=(float(np.mean([r["kept"] for r in ok if r.get("kept") is not None]))
                                 if any(r.get("kept") is not None for r in ok) else None),
                           land_median=float(np.median(lands)) if lands else None)
                table[f"T{tone}_{anchor}_{k}"] = row
                print(f"T{tone}   {anchor}     {k:4.2f} {row['n']:5d}  {row['top']:5.1%}  {row['passes']:5.1%}  "
                      f"{row['p_median']:.3f}  {row['partner_median']:.3f}        {row['margin_median']:+.3f}      "
                      f"{row['span_median']:.2f}      {row['land_median'] if row['land_median'] is None else round(row['land_median'], 2)}"
                      + (f"   kept {row['kept']:5.1%}" if row["kept"] is not None else ""))
    if steps:
        # The app's ladder: start at the strongest step, play the first one kept going down; natural when none is.
        order = sorted(factors, reverse=True)
        print("\nthe app's ladder (start at the strongest, the first kept going down)")
        for tone in tones:
            syls = ladder.get((tone,), [])
            for start_i, start in enumerate(order):
                played = defaultdict(int)
                for d in syls:
                    k_played = next((k for k in order[start_i:] if d.get(k)), 1.0)
                    played[k_played] += 1
                n = max(len(syls), 1)
                share = {str(k): played[k] / n for k in order[start_i:] + [1.0]}
                table[f"T{tone}_ladder_from_{start}"] = dict(n=len(syls), played=share)
                print(f"T{tone} from {start:4.2f}: " + "  ".join(f"{k}: {v:5.1%}" for k, v in share.items()))
    out = HERE / "results" / ("exaggerate_steps.json" if steps else "exaggerate.json")
    out.write_text(json.dumps(table, indent=1) + "\n")


if __name__ == "__main__":
    main()
