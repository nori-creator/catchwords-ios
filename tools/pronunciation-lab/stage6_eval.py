"""Do the stage-6 measures tell the kinds apart on synthetic speech? (Implementation check before the lab's recordings.)

    python -I tools/pronunciation-lab/stage6_eval.py
"""
from __future__ import annotations

import sys
from collections import defaultdict
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import consonants as C  # noqa: E402
import engine as E  # noqa: E402
import improvement as I  # noqa: E402
import synth as S  # noqa: E402

KIND = {"p": "asp", "t": "asp", "k": "asp", "q": "asp", "ch": "asp", "c": "asp",
        "b": "unasp", "d": "unasp", "g": "unasp", "j": "unasp", "zh": "unasp", "z": "unasp"}
# A Japanese speaker's medial aspirated stop said without aspiration: the onset swapped for its unaspirated partner.
UNASPIRATE = {"t": "d", "ch": "zh", "k": "g", "p": "b", "q": "j", "c": "z"}
ERRORS = [("地圖", 1), ("珍珠奶茶", 3)]   # (word, medial syllable whose aspirated onset loses its aspiration)


def measure(x, take, syls):
    out = []
    for k, s in enumerate(take.syllables):
        window = take.syllables[k - 1].end if k else max(0.0, s.start - 0.35)
        out.append(C.onset(x, window, s.start))
    return out


def main(speakers: int = 24, seed: int = 11):
    rng = np.random.default_rng(seed)
    words = dict(S.WORDS)
    vot = defaultdict(list)
    cog = defaultdict(list)
    vowels = defaultdict(list)
    errors = []
    for n in range(speakers):
        spk = S.random_speaker(rng, f"S{n}", n % 2 == 0)
        for word, syls in S.WORDS:
            tones = [t for _, _, t in syls]
            x, _ = S.synthesize(spk, syls, tones, rng)
            take = E.analyze_frames(I.frames(x), len(syls))
            if take is None:
                continue
            for k, (o, m) in enumerate(zip(syls, measure(x, take, syls))):
                ini, fin, _ = o
                pos = "medial" if k else "initial"
                if ini in KIND and m.vot_ms is not None:
                    vot[(KIND[ini], pos)].append(m.vot_ms)
                if ini in C.SIBILANT_PLACE and m.centroid_hz:
                    cog[(C.SIBILANT_PLACE[ini], "F" if spk.female else "M")].append(m.centroid_hz)
                if fin in ("i", "v", "u") and k == len(syls) - 1:
                    f = C.formants(x, take.syllables[k].start, take.syllables[k].end)
                    if f:
                        vowels[(fin, "F" if spk.female else "M")].append(f)
        for word, k in ERRORS:
            syls = list(words[word])
            ini, fin, tone = syls[k]
            syls[k] = (UNASPIRATE[ini], fin, tone)
            x, _ = S.synthesize(spk, syls, [t for _, _, t in syls], rng)
            take = E.analyze_frames(I.frames(x), len(syls))
            if take is None:
                continue
            m = measure(x, take, syls)[k]
            errors.append((word, k, m.vot_ms))

    print("1. 息の長さ（VOT、ms）: 中央値 [10%〜90%]")
    for key in sorted(vot):
        v = np.array(vot[key])
        print(f"   {key[0]:5s} {key[1]:7s} n={len(v):3d}  {np.median(v):5.0f}  [{np.percentile(v, 10):4.0f}〜{np.percentile(v, 90):4.0f}]")
    asp = np.array(vot[("asp", "initial")] + vot[("asp", "medial")])
    un = np.array(vot[("unasp", "initial")] + vot[("unasp", "medial")])
    best = max(range(15, 70), key=lambda t: (np.mean(asp >= t) + np.mean(un < t)) / 2)
    print(f"   一番よく分ける線 {best} ms: 有気を有気と {np.mean(asp >= best) * 100:.1f}%、無気を無気と {np.mean(un < best) * 100:.1f}%")
    caught = [v is None or v < best for _, _, v in errors]
    unheard = sum(v is None for _, _, v in errors)
    print(f"   日本語話者の間違い（語の途中の有気音の息が足りない）{len(errors)} 回: 線 {best} ms より短い・息が聞こえない＝見抜けた "
          f"{np.mean(caught) * 100:.1f}%（うち息が聞こえない {unheard}）")
    print("\n2. こすれる音の重心（Hz、16 kHz の録音なので 8 kHz まで）: 中央値 [10%〜90%]")
    for key in sorted(cog):
        v = np.array(cog[key])
        print(f"   {key[0]:9s} {key[1]}  n={len(v):3d}  {np.median(v):5.0f}  [{np.percentile(v, 10):4.0f}〜{np.percentile(v, 90):4.0f}]")
    print("\n3. 母音のフォルマント（Hz）: 中央値の F1 / F2 / F3")
    for key in sorted(vowels):
        v = np.array(vowels[key])
        med = np.median(v, axis=0)
        print(f"   {key[0]} {key[1]}  n={len(v):3d}  F1 {med[0]:4.0f}  F2 {med[1]:4.0f}  F3 {med[2]:4.0f}")


if __name__ == "__main__":
    main()
