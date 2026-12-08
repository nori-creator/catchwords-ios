"""The AI ear's tone head on syllables said alone (全字庫), as the review hears a one-syllable word (2026-12-08).

`ompal_tone_ear.py` learned the head from read sentences (Common Voice zh-TW) and found it adds much to the pitch
judge on real learners. A review answer is a word said alone, and a careful 3rd tone said alone is the shape the pitch
judge first got wrong (`citation_eval.py`). Here every syllable of 全字庫 (CNS 11643) syllable audio — one woman and
one man, Taiwanese studio readings (數位發展部，CNS11643中文標準交換碼全字庫網站; 政府資料開放授權條款第1版 — the audio
stays in the lab, only these totals are kept):
- right: the recording as it is, and through the WORLD vocoder with its own pitch (the fair partner of the swaps);
- wrong: its pitch replaced (WORLD) by each other tone said clearly (`cv_gate_eval.citation`).
For each: the gate's pitch judge (`ToneJudge.json` with the dip rule), the AI ear's head, and both (the mean of the
logs). Totals: the share of right readings passed and of wrong ones stopped, at the gate's line 0.05 for the pitch
judge and, for both, at the line taken from OMPAL (`results/ompal_tone_ear.json`, the same teacher-right share
stopped as today's gate) — `results/cns_tone_ear.json`.

    python -I cns_tone_ear.py <Voice.zip> <head.npz> <hubert dir>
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
import cv_gate_eval as G  # noqa: E402
import cv_tone_judge as T  # noqa: E402
from careful_third import with_dip  # noqa: E402
from citation_eval import APP_JUDGE, AppJudge, padded, tone_of, voices  # noqa: E402
from ompal_tone_ear import ear_chances  # noqa: E402

SR = 16_000
RESULTS = HERE / "results" / "cns_tone_ear.json"


def synth(w: G.World, rng, spans) -> np.ndarray | None:
    """`World.word`'s resynthesis, returning the samples."""
    f0 = w.f0.copy()
    for a, b, contour in spans:
        inside = (w.t >= a) & (w.t < b) & (f0 > 0)
        if inside.sum() < 4:
            return None
        lv = np.interp(np.linspace(0, len(contour) - 1, inside.sum()), np.arange(len(contour)), contour)
        target = np.log2([E.hertz(rng.semitones_at(v)) for v in lv])
        tt = w.t[inside]
        ramp = np.clip(np.minimum(tt - a, b - tt) / 0.015, 0, 1)
        old = np.log2(f0[inside])
        f0[inside] = 2 ** (old + ramp * (target - old))
    return w.pw.synthesize(np.ascontiguousarray(f0), np.ascontiguousarray(w.sp), np.ascontiguousarray(w.ap), SR,
                           frame_period=5.0).astype(np.float32)


def main():
    from tone_ai import hubert_runner, thirds
    zip_path, head_path, hubert_dir = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
    h = dict(np.load(head_path))
    classes = list(h["classes"])
    judge = AppJudge(APP_JUDGE)
    run = hubert_runner(hubert_dir)
    ompal = json.loads((HERE / "results" / "ompal_tone_ear.json").read_text())
    both_line = ompal["gate cut (sentence edges)"]["both (mean of logs)"]["line"]
    rows = []        # (kind, voice, tone written, tone said, log pitch, log ear)

    def judge_both(y, rng, tone, voice, kind, said):
        take = E.analyze_frames(I.frames(y), 1)
        if take is None:
            return
        nz = E.normalize(take, rng)
        p = judge.chances(T.features(nz, [tone], 0))
        pitch = with_dip(p[tone], nz[0].levels, tone)
        s = take.syllables[0]
        frames = run(y)[4]
        centers = 0.02 * np.arange(len(frames)) + 0.0125
        sel = np.where((centers >= max(0.0, s.start - 0.1)) & (centers < s.end + 0.02))[0]
        if len(sel) < 2:
            return
        ear = ear_chances(h, thirds(frames[sel]))[classes.index(tone)]
        rows.append((kind, voice, tone, said, float(np.log(max(pitch, 1e-6))), float(np.log(max(ear, 1e-6)))))

    for voice, items in voices(zip_path).items():
        pitches = []
        for _, x in items:
            pitches += [p for p in E.track(I.frames(padded(x))) if p is not None]
        p = sorted(pitches)
        rng = E.SpeakerRange.from_speech(E.percentile(p, 0.05), E.percentile(p, 0.95))
        for n, (stem, x) in enumerate(items):
            tone = tone_of(stem)
            if tone == 5:
                continue
            xp = padded(x)
            judge_both(xp, rng, tone, voice, "native", tone)
            w = G.World(xp)
            y = synth(w, rng, [])
            if y is not None:
                judge_both(y, rng, tone, voice, "vocoded", tone)
            a, b = 0.3, 0.3 + len(x) / SR
            for t2 in (1, 2, 3, 4):
                if t2 != tone:
                    y = synth(w, rng, [(a, b, G.citation(t2))])
                    if y is not None:
                        judge_both(y, rng, tone, voice, "wrong", t2)
            if n % 200 == 0:
                print(voice, n, "of", len(items), len(rows), flush=True)
    result = dict(both_line=both_line)
    for name, w, line in (("gate (pitch judge + dip rule)", (1.0, 0.0), np.log(0.05)),
                          ("AI ear, the same line as both", (0.0, 1.0), both_line),
                          ("both (mean of logs)", (0.5, 0.5), both_line)):
        out = {}
        for kind in ("native", "vocoded", "wrong"):
            v = np.array([w[0] * r[4] + w[1] * r[5] for r in rows if r[0] == kind])
            out[kind] = dict(n=int(len(v)), passed=float(np.mean(v >= line)))
        for tone in (1, 2, 3, 4):
            nat = np.array([w[0] * r[4] + w[1] * r[5] for r in rows if r[0] == "native" and r[2] == tone])
            wr = np.array([w[0] * r[4] + w[1] * r[5] for r in rows if r[0] == "wrong" and r[2] == tone])
            out[f"tone{tone}"] = dict(native_passed=float(np.mean(nat >= line)), wrong_stopped=float(np.mean(wr < line)))
        result[name] = out
        print(f"{name:32s} natives pass {100 * out['native']['passed']:.1f}%  vocoded pass "
              f"{100 * out['vocoded']['passed']:.1f}%  wrong stopped {100 * (1 - out['wrong']['passed']):.1f}%  | "
              + "  ".join(f"{t}: {100 * out[f'tone{t}']['native_passed']:.0f}/{100 * out[f'tone{t}']['wrong_stopped']:.0f}"
                          for t in (1, 2, 3, 4)))
    RESULTS.parent.mkdir(exist_ok=True)
    RESULTS.write_text(json.dumps(result, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
