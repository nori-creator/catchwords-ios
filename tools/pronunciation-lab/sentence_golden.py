"""「直したあなた」for a read sentence: the learner's own recording with only its speed, its pauses and the width of its
melody moved toward the Taiwanese natives' — the prototype of the phone's `SentenceGoldenVoice` (2026-12-07, a lab step).

The word version (`GoldenVoice.swift`) moves each syllable onto the natives' band and needs the syllable times. A
sentence's three changes need none: the speed is one stretch of the whole speech, the pauses are found from the
recording (quiet and voiceless for 150 ms or more, as `SentenceProsody` finds them), the melody is widened around its
own middle. So this runs on what the phone already measures — the same TD-PSOLA as `GoldenVoice.remake`.

Rules (Claude's, from the natives' table in `sentence_score.json`):
- speed under the natives' 25th percentile → stretched to their median (at most 1.6 times faster), over their 95th →
  to their 75th; otherwise left;
- every pause inside the speech shortened to 0.12 s;
- melody narrower than the natives' 25th percentile → widened around its median toward their median width (at most
  twice), the learner's own small wobbles kept.

Test: held-out Taiwanese natives' sentences (`sentence_score` cache) made learner-like with WORLD — slow 1.5, flat 0.5,
pauses 0.35 — then fixed, and measured again exactly as the app measures (`from_voice`). Also the natural sentences,
which should come out still inside the natives' range. Totals only (`sentence_golden.json`).

    python -I sentence_golden.py <cv dir> <aligned.jsonl> <sentence_score cache dir> [sentences]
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
import improvement as I  # noqa: E402
import sentence_norms as N  # noqa: E402
import sentence_score as SS  # noqa: E402
from cv_gate_eval import load  # noqa: E402

SR = 16_000
UNVOICED_STEP = 80
RESIDUAL = 0.6
PAUSE_TO = 0.12
NORMS = json.loads((HERE / "sentence_score.json").read_text())["from_voice"]["norms"]


def measured(x: np.ndarray):
    fr = I.frames(x)
    tr = E.track(fr)
    t = np.array([f.time for f in fr])
    db = np.array([f.db for f in fr])
    pitch = np.array([np.nan if p is None else p for p in tr])
    return t, db, pitch


def speech(t, db, pitch):
    """Speech edges and the pauses inside, as `SentenceProsody.measure` finds them."""
    step = float(np.median(np.diff(t)))
    loud = db.max()
    on = ~np.isnan(pitch) & (db > loud - SS.EDGE_LOUD)
    runs, first = [], None
    for k in range(len(t) + 1):
        o = k < len(t) and on[k]
        if o and first is None:
            first = k
        if not o and first is not None:
            if (k - first) * step >= SS.EDGE_RUN:
                runs.append((first, k - 1))
            first = None
    if not runs:
        return None
    a = max(0, runs[0][0] - int(round(SS.EDGE_BEFORE / step)))
    b = min(len(t) - 1, runs[-1][1] + int(round(SS.EDGE_AFTER / step)))
    quiet = np.isnan(pitch) & (db < loud - N.QUIET_DB)
    pauses, run = [], 0
    for k in range(a, b + 2):
        if k <= b and quiet[k]:
            run += 1
        else:
            if run * step >= N.PAUSE:
                pauses.append((t[k - run], t[k - 1] + step))
            run = 0
    sounding = (b - a + 1) * step - step * int(quiet[a:b + 1].sum())
    return dict(a=t[a], b=t[b] + step, pauses=pauses, sounding=sounding, step=step)


def plan(t, db, pitch, n_syl):
    sp = speech(t, db, pitch)
    if sp is None:
        return None
    rate = n_syl / sp["sounding"]
    r = NORMS["rate"]
    if rate < r["p25"]:
        ratio = max(rate / r["p50"], 1 / 1.6)
    elif rate > r["p95"]:
        ratio = min(rate / r["p75"], 1.3)
    else:
        ratio = 1.0
    v = pitch[~np.isnan(pitch)]
    width = float(np.percentile(v, 95) - np.percentile(v, 5)) if len(v) >= 20 else None
    g = NORMS["range"]
    widen = min(g["p50"] / width, 2.0) if width and width < g["p25"] else 1.0
    return dict(sp, ratio=ratio, widen=widen, middle=float(np.median(v)) if len(v) else 0.0)


def remake(x: np.ndarray, t, pitch, p) -> np.ndarray:
    """TD-PSOLA as `GoldenVoice.remake`: marks on the input, a time map output → input, grains at the new periods."""
    n = len(x)
    step = p["step"]
    first = t[0]

    def frame(sample):
        return int(round((sample / SR - first) / step))

    def own(sample):
        i = frame(sample)
        return pitch[i] if 0 <= i < len(pitch) and not np.isnan(pitch[i]) else None

    def trend(i):
        near = pitch[max(0, i - 4):i + 5]
        near = near[~np.isnan(near)]
        return float(near.mean()) if len(near) else None

    def target(sample):
        i = frame(sample)
        o = own(sample)
        tr = trend(i) if o is not None else None
        if o is None or tr is None:
            return None
        return p["middle"] + p["widen"] * (tr - p["middle"]) + float(np.clip(o - tr, -RESIDUAL, RESIDUAL))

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

    # time map: before the speech as is; speech pieces between pauses × ratio; each pause to PAUSE_TO (if longer)
    kin, kout = [0.0], [0.0]
    cur_in, cur_out = 0.0, 0.0

    def go(to_in, scale):
        nonlocal cur_in, cur_out
        cur_out += (to_in - cur_in) * scale
        cur_in = to_in
        kin.append(cur_in)
        kout.append(cur_out)

    go(p["a"] * SR, 1.0)
    for a, b in p["pauses"]:
        go(a * SR, p["ratio"])
        length = (b - a)
        go(b * SR, min(1.0, PAUSE_TO / length) if length > 0 else 1.0)
    go(min(p["b"] * SR, n), p["ratio"])
    go(float(n), 1.0)
    kin, kout = np.array(kin), np.array(kout)
    out_len = max(1, int(kout[-1]))
    y = np.zeros(out_len + 2048)
    w = np.zeros(out_len + 2048)
    t_out = 0.0
    while t_out < out_len:
        t_in = float(np.interp(t_out, kout, kin))
        j = int(np.argmin(np.abs(at - t_in)))
        m_at, period, voiced = marks[j]
        new_period = float(UNVOICED_STEP)
        if voiced:
            original = SR / period
            hz = original
            tg = target(int(t_in))
            if tg is not None:
                hz = E.hertz(tg)
            hz = min(max(hz, original / 2), original * 2)
            new_period = SR / hz
        half = period
        origin = int(round(t_out)) - half
        src = np.arange(m_at - half, m_at + half)
        dst = origin + np.arange(2 * half)
        ok = (src >= 0) & (src < n) & (dst >= 0) & (dst < len(y))
        win = 0.5 - 0.5 * np.cos(2 * np.pi * np.arange(2 * half) / (2 * half))
        np.add.at(y, dst[ok], x[src[ok]] * win[ok])
        np.add.at(w, dst[ok], win[ok])
        t_out += max(new_period, 20)
    return (y[:out_len] / np.maximum(w[:out_len], 0.3)).astype(np.float32)


def flags(m):
    return dict(speed=m["rate"] < SS_LINES["rate"], pauses=m["pauses_per_syl"] > SS_LINES["pauses_per_syl"],
                range=(m["range"] is not None and m["range"] < SS_LINES["range"]))


SS_LINES = json.loads((HERE / "sentence_score.json").read_text())["from_voice"]["lines"]


def main():
    cv, aligned, cache = (Path(a) for a in sys.argv[1:4])
    per = int(sys.argv[4]) if len(sys.argv) > 4 else 1
    held = pickle.loads((cache / "held.pkl").read_bytes())
    by_key = {}
    for line in aligned.open():
        u = json.loads(line)
        by_key[(u["spk"], "".join(s["char"] for s in u["syllables"]), round(float(u["syllables"][0]["start"]), 3))] = u
    versions = ["natural", "slow@1.5", "flat@0.5", "pauses@0.35"]
    tally = defaultdict(lambda: defaultdict(list))
    values = defaultdict(lambda: defaultdict(list))
    done = 0
    for spk, rows in held.items():
        for row in rows[:per]:
            syl = row["natural"]["syl"]
            u = by_key[(spk, "".join(s["char"] for s in syl), round(float(syl[0]["start"]), 3))]
            x = load(cv / "test" / "wav" / spk / u["utt"])
            w = SS.Sentence(x, u["syllables"])
            cut = SS.word_ends(u["syllables"])
            for version in versions:
                if version == "natural":
                    y = x
                else:
                    kind, size = version.split("@")
                    if kind == "pauses" and not cut:
                        continue
                    y, _ = w.render(kind, float(size), cut)
                for stage, audio in (("before", y), ("after", None)):
                    if stage == "after":
                        t, db, pitch = measured(y)
                        pl = plan(t, db, pitch, len(syl))
                        if pl is None:
                            break
                        audio = remake(y.astype(np.float64), t, pitch, pl)
                    t2, db2, p2 = measured(audio)
                    m = SS.from_voice(dict(raw=dict(times=t2, db=db2, track=p2), syl=syl))
                    if m is None:
                        continue
                    for k, v in flags(m).items():
                        tally[(version, stage)][k].append(v)
                    for k in ("rate", "pauses_per_syl", "range"):
                        if m[k] is not None:
                            values[(version, stage)][k].append(m[k])
            done += 1
            print(f"  {done} sentences", flush=True)
    out = {}
    print("\nflagged % (as the app measures) — before → after the fix; median rate / pauses per syllable / range")
    for version in versions:
        row = {}
        for stage in ("before", "after"):
            fl, vl = tally[(version, stage)], values[(version, stage)]
            row[stage] = dict(flagged={k: float(np.mean(v)) for k, v in fl.items()},
                              median={k: float(np.median(v)) for k, v in vl.items()}, n=len(fl.get("speed", [])))
        out[version] = row
        b, a = row["before"], row["after"]
        print(f"  {version:12s} " + "  ".join(f"{k} {100 * b['flagged'].get(k, 0):5.1f}→{100 * a['flagged'].get(k, 0):5.1f}"
                                            for k in ("speed", "pauses", "range"))
              + "   " + "  ".join(f"{k} {b['median'].get(k, 0):.2f}→{a['median'].get(k, 0):.2f}"
                                  for k in ("rate", "pauses_per_syl", "range")) + f"  (n {b['n']})")
    (HERE / "sentence_golden.json").write_text(json.dumps(dict(
        source="Common Voice 台灣華語 held-out speakers (sentence_score), made learner-like with WORLD; totals only",  # l10n-ignore
        rules=dict(speed="under p25 → median (≤1.6×), over p95 → p75", pause_to_s=PAUSE_TO,
                   melody="under p25 → toward median width (≤2×)"),
        results=out), ensure_ascii=False, indent=1) + "\n")


if __name__ == "__main__":
    main()
