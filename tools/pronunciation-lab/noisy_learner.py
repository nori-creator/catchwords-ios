"""The learner in a noisy room, the natives in a quiet one — the way the app is really used.

experiments.py puts everyone in the same room, so in its café row the natives' bands are noisy too. Here the bands come
from the natives' quiet recordings (the lab) and only the judged take is in the café / by a fan. The same honest rule as
the accuracy table: the judged speaker is never in the band.

    python -I tools/pronunciation-lab/noisy_learner.py [room snr_db] [variant...]

A variant is a cutter (`app` or one in improvements.py), optionally `@` the pitch track's loudness gate above the room's
floor in dB (the app's is 10): `app`, `app@6`, `loud_core@6`.
"""
from __future__ import annotations

import json
import sys
from collections import defaultdict
from dataclasses import replace
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
import experiments as X  # noqa: E402
import fusion  # noqa: E402
import synth as S  # noqa: E402


def frames(x):
    return fusion.frames(x, X.swiftf0_detect)


def cut_errors(take, truth):
    """(start of the first syllable, end of the last, worst inside boundary), seconds, against the true voice."""
    first = take.syllables[0].start - truth.syllable_spans[0][0]
    last = take.syllables[-1].end - truth.syllable_spans[-1][1]
    inside = X.boundary_errors(take, truth)
    return first, last, max(inside) if inside else 0.0


def variant(name):
    cutter, _, gate = name.partition("@")
    cfg = E.TrackConfig() if not gate else replace(E.TrackConfig(), gate_above_floor=float(gate))
    return X.segmenter_for(X.Condition("", segmenter=cutter)), cfg


def panel(args):
    room, snr, seed, segmenters = args
    rng = np.random.default_rng(seed)
    females = [True, False, bool(rng.random() < 0.5)]
    speakers = [S.random_speaker(rng, "ABC"[i], females[i]) for i in range(3)]
    quiet: dict[str, list[E.LabTake]] = defaultdict(list)
    noisy: dict[str, list[tuple[E.LabTake, tuple]]] = defaultdict(list)
    for spk in speakers:
        g = S.glide(spk, rng)
        rr = E.SpeakerRange.from_glide([p for p in E.track(frames(g)) if p is not None])
        for word, syls in S.WORDS:
            right = [t for _, _, t in syls]
            x, _ = S.synthesize(spk, syls, right, rng)
            fr = frames(x)
            for name in segmenters:
                cut, cfg = variant(name)
                t = E.analyze_frames(fr, len(syls), segmenter=cut, track_cfg=cfg)
                if t is not None:
                    quiet[name].append(E.LabTake(spk.code, word, right, right, rr, t))
            variants = E.wrong_variants(right)
            for said in [right] + ([variants[0]] if variants else []):
                x, truth = S.synthesize(spk, syls, said, rng, room=room, snr_db=snr)
                fr = frames(x)
                for name in segmenters:
                    cut, cfg = variant(name)
                    t = E.analyze_frames(fr, len(syls), segmenter=cut, track_cfg=cfg)
                    if t is None:
                        continue
                    noisy[name].append((E.LabTake(spk.code, word, right, said, rr, t), cut_errors(t, truth)))
    out = {}
    for name, takes in noisy.items():
        rows = []
        for take, cuts in takes:
            pool = [q for q in quiet[name] if q.speaker != take.speaker]
            own = [q.recording() for q in pool if q.headword == take.headword]
            pattern = [q.recording() for q in pool if q.headword != take.headword and q.pattern == take.pattern]
            band = E.band_rule(take.headword, len(take.take.syllables), own, pattern)
            if band is None:
                continue
            v = E.judge(E.score(E.normalize(take.take, take.range), band), take)
            rows.append(dict(word=take.headword, right=take.is_correct, ok=v.in_range if take.is_correct else v.detected,
                             cuts=cuts))
        out[name] = rows
    return out


def main():
    argv = sys.argv[1:]
    room, snr = ("cafe", 12.0)
    if argv and argv[0] in ("cafe", "fan", "quiet"):
        room, snr, argv = argv[0], float(argv[1]), argv[2:]
    segmenters = argv or ["app"]
    jobs = [(room, snr, 1000 + k, segmenters) for k in range(8)]
    with ProcessPoolExecutor(4) as ex:
        panels = list(ex.map(panel, jobs))
    summary = {}
    for name in segmenters:
        rows = [r for p in panels for r in p[name]]
        right = [r for r in rows if r["right"]]
        changed = [r for r in rows if not r["right"]]
        cuts = np.array([r["cuts"] for r in rows])
        words = defaultdict(lambda: [0, 0, 0, 0])
        for r in rows:
            w = words[r["word"]]
            if r["right"]:
                w[0] += 1
                w[1] += r["ok"]
            else:
                w[2] += 1
                w[3] += r["ok"]
        worst = sorted(words.items(), key=lambda kv: kv[1][1] / max(1, kv[1][0]) + kv[1][3] / max(1, kv[1][2]))[:6]
        s = dict(right=float(np.mean([r["ok"] for r in right])), changed=float(np.mean([r["ok"] for r in changed])),
                 first_early_50ms=float(np.mean(cuts[:, 0] < -0.05)), last_late_50ms=float(np.mean(cuts[:, 1] > 0.05)),
                 inside_50ms=float(np.mean(cuts[:, 2] > 0.05)), n=len(rows),
                 worst=[f"{w} right {d[1]}/{d[0]} changed {d[3]}/{d[2]}" for w, d in worst])
        summary[name] = s
        print(f"{room} {snr:g} dB  {name:18s} right in range {s['right'] * 100:5.1f}%  changed detected "
              f"{s['changed'] * 100:5.1f}%  | first syllable starts >50 ms early {s['first_early_50ms'] * 100:4.1f}%  "
              f"last ends >50 ms late {s['last_late_50ms'] * 100:4.1f}%  inside cut >50 ms off {s['inside_50ms'] * 100:4.1f}%")
        for w in s["worst"]:
            print("     ", w)
    (HERE / "results").mkdir(exist_ok=True)
    (HERE / "results" / f"noisy_learner_{room}_{snr:g}.json").write_text(json.dumps(summary, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
