"""How sure is it that a syllable is heard as the tone it should be? (a GOP-style tone posterior, a proposal)

The band score asks "how close to natives"; it forgives a 2nd tone that hardly rises, because on the 「あー」 scale a
native 2nd tone itself rises less than a level and the tolerances have floors. This asks the listener's question
instead: of the four tones as natives say them (each tone's band from the natives' recordings), which one is this
syllable closest to? The posterior of the right tone moves from ~0 to ~1 as a learner's tone moves from a mistake to the
native form — the progress a learner can see — and a near-miss that sounds like another tone stays low.

    python -I tools/pronunciation-lab/tone_posterior.py
"""
from __future__ import annotations

import math
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import engine as E  # noqa: E402
import improvement as I  # noqa: E402
import synth as S  # noqa: E402

FLOOR = 0.35          # the band's own floor on a level's spread


def distance(syl: E.NormSyl, band_syl: E.BandSyl) -> float:
    """Mean squared z-distance of the shape (each moment against the natives' mean and spread) plus the rise/fall."""
    z = [(x - m) / max(sd, FLOOR) for x, m, sd in zip(syl.levels, band_syl.levels, band_syl.level_sd)]
    shape = sum(v * v for v in z) / len(z)
    slope = ((syl.slope - band_syl.slope) / max(band_syl.slope_sd, FLOOR)) ** 2
    return shape + slope


def posterior(syl: E.NormSyl, bands: dict[int, E.BandSyl]) -> dict[int, float]:
    d = {t: distance(syl, b) for t, b in bands.items()}
    m = min(d.values())
    w = {t: math.exp(-(v - m) / 2) for t, v in d.items()}
    s = sum(w.values())
    return {t: v / s for t, v in w.items()}


SINGLE = {1: "書", 2: "茶", 3: "水", 4: "菜"}


def main(learners: int = 12, seed: int = 7):
    rng = np.random.default_rng(seed)
    words = dict(S.WORDS)
    natives = [S.random_speaker(rng, f"N{i}", i % 2 == 0) for i in range(3)]
    ranges = [E.SpeakerRange.from_glide([p for p in E.track(I.frames(S.glide(n, rng))) if p is not None]) for n in natives]
    bands = {}
    for tone, word in SINGLE.items():
        takes = []
        for spk, rr in zip(natives, ranges):
            for _ in range(2):
                x, _ = S.synthesize(spk, words[word], [tone], rng)
                t = E.analyze_frames(I.frames(x), 1)
                if t:
                    takes.append(E.normalize(t, rr))
        bands[tone] = E.make_band(takes)
    print("ネイティブの4つの声調の範囲（1音節の語）から、学習者の音節が「正しい声調に聞こえる」確率\n")
    for label, word, idx, mistake in I.CASES[:4]:
        tone = [t for _, _, t in words[word]][idx]
        print(label)
        for step in range(I.STEPS):
            w = step / (I.STEPS - 1)
            rng_l = np.random.default_rng(1000 + step)
            post, band_scores = [], []
            heard_as = {1: 0, 2: 0, 3: 0, 4: 0}
            for li in range(learners):
                spk = S.random_speaker(rng_l, f"L{li}", li % 2 == 0)
                spk.tone_bias = {t: [0.0] * len(v) for t, v in S.TONE_SHAPES.items()}
                rr = E.SpeakerRange.from_glide([p for p in E.track(I.frames(S.glide(spk, rng_l))) if p is not None])
                x, _ = S.synthesize(spk, words[word], [tone], rng_l, shapes={0: I.blend(mistake, S.TONE_SHAPES[tone], w)})
                t = E.analyze_frames(I.frames(x), 1)
                if t is None or rr is None:
                    continue
                syl = E.normalize(t, rr)
                p = posterior(syl[0], {k: b.syllables[0] for k, b in bands.items()})
                post.append(p[tone])
                heard_as[max(p, key=p.get)] += 1
                band_scores.append(E.score(syl, bands[tone]).syllables[0].total)
            heard = "・".join(f"{k}声{v}" for k, v in heard_as.items() if v)
            print(f"  {int(w * 100):3d}%  正しい声調の確率 {np.mean(post) * 100:5.1f}%   （今の点数 {np.mean(band_scores):5.1f}）  一番近い声調: {heard}")
        print()


if __name__ == "__main__":
    main()
