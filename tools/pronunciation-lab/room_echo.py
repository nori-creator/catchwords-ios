"""The room's echo on the learner's last syllable: natives recorded dry (a lab, a close microphone), the learner in a
room with an echo. Does the echo, tracked as voice after the word ends, make the learner look slow or the last
syllable long?

    python -I tools/pronunciation-lab/room_echo.py [cutter...]      (cutters: app, or one in improvements.py)
"""
from __future__ import annotations

import json
import math
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
import experiments as X  # noqa: E402
import fusion  # noqa: E402
import synth as S  # noqa: E402

# (natives' room, learner's room): False = dry, a tuple = the echo's RT60 range in seconds.
SETUPS = {
    "dry / dry": (False, False),
    "dry / small room": (False, (0.2, 0.35)),
    "dry / big room": (False, (0.5, 0.8)),
    "small / small": ((0.2, 0.35), (0.2, 0.35)),
}


def frames(x):
    return fusion.frames(x, X.swiftf0_detect)


def panel(args):
    name, seed, cutter = args
    cut = X.segmenter_for(X.Condition("", segmenter=cutter))
    native_room, learner_room = SETUPS[name]
    rng = np.random.default_rng(seed)
    females = [True, False, bool(rng.random() < 0.5)]
    speakers = [S.random_speaker(rng, "ABC"[i], females[i]) for i in range(3)]
    quiet, tests = [], []
    for spk in speakers:
        rr = E.SpeakerRange.from_glide([p for p in E.track(frames(S.glide(spk, rng))) if p is not None])
        for word, syls in S.WORDS:
            right = [t for _, _, t in syls]
            x, _ = S.synthesize(spk, syls, right, rng, reverb=native_room)
            t = E.analyze_frames(frames(x), len(syls), segmenter=cut)
            if t is not None:
                quiet.append(E.LabTake(spk.code, word, right, right, rr, t))
            variants = E.wrong_variants(right)
            for said in [right] + ([variants[0]] if variants else []):
                x, truth = S.synthesize(spk, syls, said, rng, reverb=learner_room)
                t = E.analyze_frames(frames(x), len(syls), segmenter=cut)
                if t is not None:
                    tests.append((E.LabTake(spk.code, word, right, said, rr, t), truth))
    rows = []
    for take, truth in tests:
        pool = [q for q in quiet if q.speaker != take.speaker]
        own = [q.recording() for q in pool if q.headword == take.headword]
        pattern = [q.recording() for q in pool if q.headword != take.headword and q.pattern == take.pattern]
        band = E.band_rule(take.headword, len(take.take.syllables), own, pattern)
        if band is None:
            continue
        norm = E.normalize(take.take, take.range)
        sc = E.score(norm, band)
        v = E.judge(sc, take)
        rows.append(dict(right=take.is_correct, ok=v.in_range if take.is_correct else v.detected,
                         length=sc.length, last_length=sc.syllables[-1].length,
                         tempo=math.log2(max(E.word_duration(norm), 0.05) / max(band.word_duration, 0.05)),
                         overshoot=take.take.syllables[-1].end - truth.syllable_spans[-1][1]))
    return (name, cutter), rows


def main():
    cutters = sys.argv[1:] or ["app"]
    jobs = [(name, 2000 + k, c) for c in cutters for name in SETUPS for k in range(6)]
    with ProcessPoolExecutor(4) as ex:
        out = list(ex.map(panel, jobs))
    summary = {}
    for name, cutter in [(n, c) for c in cutters for n in SETUPS]:
        rows = [r for key, rs in out if key == (name, cutter) for r in rs]
        right = [r for r in rows if r["right"]]
        changed = [r for r in rows if not r["right"]]
        tempo = np.array([r["tempo"] for r in right])
        over = np.array([r["overshoot"] for r in right])
        s = dict(right=float(np.mean([r["ok"] for r in right])), changed=float(np.mean([r["ok"] for r in changed])),
                 length=float(np.mean([r["length"] for r in right])),
                 last_length=float(np.mean([r["last_length"] for r in right])) * 100,
                 tempo_median=float(np.median(tempo)), slow_hint=float(np.mean(tempo > E.TEMPO_TOLERANCE)),
                 overshoot_median_ms=float(np.median(over)) * 1000, overshoot_50ms=float(np.mean(over > 0.05)))
        summary[f"{cutter} {name}"] = s
        print(f"{cutter:13s} natives / learner = {name:16s} right {s['right'] * 100:5.1f}%  changed {s['changed'] * 100:5.1f}%  "
              f"length score {s['length']:5.1f}  last syllable's length {s['last_length']:5.1f}  "
              f"word {2 ** s['tempo_median'] * 100 - 100:+4.0f}% vs natives  'speak faster' {s['slow_hint'] * 100:4.1f}%  "
              f"last syllable ends {s['overshoot_median_ms']:+4.0f} ms (>50 ms: {s['overshoot_50ms'] * 100:4.1f}%)")
    (HERE / "results" / f"room_echo_{'_'.join(cutters)}.json").write_text(json.dumps(summary, indent=1))


if __name__ == "__main__":
    main()
