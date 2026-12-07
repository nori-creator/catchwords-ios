"""Does the score show a learner getting better? A learner's tone is moved in six even steps from a typical Japanese
speaker's mistake to the native form; the score of that syllable should rise step by step (progress the learner can
see), not jump once at the end.

    python -I tools/pronunciation-lab/improvement.py
"""
from __future__ import annotations

import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import engine as E  # noqa: E402
import experiments as X  # noqa: E402
import fusion  # noqa: E402
import synth as S  # noqa: E402

# word, its syllables, the syllable that moves, the mistake (Chao levels) — moving towards that tone's native shape
CASES = [
    ("茶 2声の上がりが足りない", "茶", 0, [3.0, 3.0, 3.05, 3.1, 3.15]),
    ("水 3声が低くなりきらない", "水", 0, [3.0, 2.7, 2.5, 2.5, 2.7]),
    ("菜 4声の下がりが浅い", "菜", 0, [4.6, 4.4, 4.1, 3.8, 3.6]),
    ("書 1声が低い", "書", 0, [3.3, 3.3, 3.3, 3.2]),
    ("學校 2声が3声のように下がる", "學校", 0, [2.6, 2.1, 1.8, 1.9, 2.3]),
]
STEPS = 6


def blend(a, b, w):
    n = max(len(a), len(b))
    xa, xb = np.linspace(0, 1, len(a)), np.linspace(0, 1, len(b))
    grid = np.linspace(0, 1, n)
    return list((1 - w) * np.interp(grid, xa, a) + w * np.interp(grid, xb, b))


def frames(x):
    return fusion.frames(x, X.swiftf0_detect)


def main(learners: int = 12, seed: int = 7):
    rng = np.random.default_rng(seed)
    words = dict(S.WORDS)
    natives = [S.random_speaker(rng, f"N{i}", i % 2 == 0) for i in range(3)]
    native_ranges = [E.SpeakerRange.from_glide([p for p in E.track(frames(S.glide(n, rng))) if p is not None]) for n in natives]
    print("学習者の発音を、よくある間違い（0%）→ ネイティブの形（100%）へ6段階で近づけた時の、その音節の点数")
    print(f"（ネイティブ3人・2回ずつの範囲と比べる。学習者 {learners} 人の平均と、85点以上＝範囲内の人数）\n")
    for label, word, idx, mistake in CASES:
        syls = words[word]
        tones = [t for _, _, t in syls]
        takes = []
        for spk, rr in zip(natives, native_ranges):
            for _ in range(2):
                x, _ = S.synthesize(spk, syls, tones, rng)
                t = E.analyze_frames(frames(x), len(syls))
                if t:
                    takes.append(E.normalize(t, rr))
        band = E.make_band(takes)
        native = S.TONE_SHAPES[tones[idx]]
        rows = []
        for step in range(STEPS):
            w = step / (STEPS - 1)
            scores = []
            rng_l = np.random.default_rng(1000 + step)          # the same learners at every step
            for li in range(learners):
                spk = S.random_speaker(rng_l, f"L{li}", li % 2 == 0)
                spk.tone_bias = {t: [0.0] * len(v) for t, v in S.TONE_SHAPES.items()}
                g = S.glide(spk, rng_l)
                rr = E.SpeakerRange.from_glide([p for p in E.track(frames(g)) if p is not None])
                x, _ = S.synthesize(spk, syls, tones, rng_l, shapes={idx: blend(mistake, native, w)})
                t = E.analyze_frames(frames(x), len(syls))
                if t is None or rr is None:
                    continue
                sc = E.score(E.normalize(t, rr), band)
                if sc:
                    scores.append(sc.syllables[idx].total)
            rows.append((w, np.mean(scores), np.percentile(scores, 25), np.percentile(scores, 75),
                         sum(s >= E.GOOD for s in scores), len(scores)))
        print(label)
        for w, m, q1, q3, ok, n in rows:
            bar = "█" * int(round(m / 5))
            print(f"  {int(w * 100):3d}%  平均 {m:5.1f} 点（25〜75%: {q1:3.0f}〜{q3:3.0f}） 範囲内 {ok:2d}/{n}  {bar}")
        print()


if __name__ == "__main__":
    main()
