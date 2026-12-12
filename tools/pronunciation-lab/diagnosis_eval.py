"""Does the feedback name the right mistake? (`diagnosis.py`, the twin of SpeakDiagnosis.swift; 2026-12-05)

Synthetic learners say lab words with one planted mistake each — a whole tone swapped, a typical Japanese speaker's
near miss, a 3+3 said without its change, a medial aspirated stop without its breath, the whole word far too slow or
fast, a light syllable said full — and with none (natives' own tries, for false alarms). For every try:

- **当たり（1つ目）**: the first issue is on the planted syllable and of the right kind.
- **当たり（3つの中）**: one of the (up to) three issues is.
- **場所**: the first issue is on the planted syllable (whatever its kind).
- **前の一言**: the one line the app gave before (ProsodyScore.advice) was the right syllable and the right action.
- natives: how often they get any issue (false alarm), and how often 「さらに近づけるなら」.

    python -I tools/pronunciation-lab/diagnosis_eval.py            # synthesise (cached) and report
    python -I tools/pronunciation-lab/diagnosis_eval.py --report   # report from the cache only
"""
from __future__ import annotations

import math
import os
import pickle
import sys
from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import consonants as C  # noqa: E402
import diagnosis as D  # noqa: E402
import engine as E  # noqa: E402
import improvement as I  # noqa: E402
import synth as S  # noqa: E402

CACHE = Path(os.environ.get("DIAG_CACHE", "/tmp/diagnosis_eval.pkl"))
WORDS = ["書", "茶", "水", "菜", "學校", "老師", "地圖", "雨傘", "珍珠奶茶", "桌子", "椅子", "電腦", "麵包", "考試", "時間"]
LEARNERS = 10
NATIVE_TRIES = 6           # natives outside the band, per word
KIND = {"p": "asp", "t": "asp", "k": "asp", "q": "asp", "ch": "asp", "c": "asp",
        "b": "unasp", "d": "unasp", "g": "unasp", "j": "unasp", "zh": "unasp", "z": "unasp"}
UNASPIRATE = {"t": "d", "ch": "zh", "k": "g", "p": "b", "q": "j", "c": "z"}
NEAR = {  # word → (syllable, a typical near miss in Chao levels, the expected kind) — improvement.py's 0 % shapes
    "茶": (0, [3.0, 3.0, 3.05, 3.1, 3.15], "riseShort"),
    "水": (0, [3.0, 2.7, 2.5, 2.5, 2.7], "notLowEnough"),
    "菜": (0, [4.6, 4.4, 4.1, 3.8, 3.6], "fallShort"),
    "書": (0, [3.3, 3.3, 3.3, 3.2], "pitchLow"),
    "學校": (0, [2.6, 2.1, 1.8, 1.9, 2.3], "riseShort"),
}
FAMILY = {1: {"pitchLow", "pitchHigh", "notLevel"}, 2: {"riseShort", "riseWrongWay", "pitchLow", "pitchHigh"},
          3: {"notLowEnough", "tailRise"}, 4: {"fallShort", "startLow", "pitchLow", "pitchHigh"}}
OLD_FAMILY = {1: {"higher", "lower", "keepLevel"}, 2: {"riseMore", "higher", "lower"}, 3: {"lower"},
              4: {"fallMore", "higher"}}


def frames(x):
    return I.frames(x)


def vots(x, take):
    out = []
    for k, s in enumerate(take.syllables):
        window = take.syllables[k - 1].end if k else max(0.0, s.start - 0.35)
        out.append(C.onset(x, window, s.start).vot_ms)
    return out


def speaker_range(spk, rng):
    return E.SpeakerRange.from_glide([p for p in E.track(frames(S.glide(spk, rng))) if p is not None])


def run_word(word: str, seed: int = 5) -> list[dict]:
    rng = np.random.default_rng(seed + sum(map(ord, word)))
    syls = dict(S.WORDS)[word]
    tones = [t for _, _, t in syls]
    kinds = [KIND.get(o, "") for o, _, _ in syls]
    natives = [S.random_speaker(rng, f"N{i}", i % 2 == 0) for i in range(3)]
    takes = []
    for spk in natives:
        rr = speaker_range(spk, rng)
        for _ in range(2):
            x, _ = S.synthesize(spk, syls, tones, rng)
            t = E.analyze_frames(frames(x), len(syls))
            if t and rr:
                takes.append(E.normalize(t, rr))
    band = E.make_band(takes)
    if band is None:
        return []
    said_right = E.surface(tones)
    out = []

    def record(case, spk, rr, syllables, said_tones, expect, rate=None, shapes=None):
        if rate is not None:
            spk = S.Speaker(**{**spk.__dict__, "rate": rate})
        x, _ = S.synthesize(spk, syllables, said_tones, rng, shapes=shapes)
        t = E.analyze_frames(frames(x), len(syls))
        if t is None or rr is None:
            return
        take = E.normalize(t, rr)
        sc = E.score(take, band)
        if sc is None:
            return
        out.append(dict(case=case, word=word, expect=expect, take=take, band=band, sc=sc, written=tones,
                        said=said_right, kinds=kinds, vots=vots(x, t)))

    for li in range(NATIVE_TRIES):
        spk = S.random_speaker(rng, f"O{li}", li % 2 == 0)
        record("native", spk, speaker_range(spk, rng), syls, tones, None)
    for li in range(LEARNERS):
        spk = S.random_speaker(rng, f"L{li}", li % 2 == 0)
        spk.tone_bias = {t: [0.0] * len(v) for t, v in S.TONE_SHAPES.items()}
        rr = speaker_range(spk, rng)
        record("learner-right", spk, rr, syls, tones, None)
        for v in E.wrong_variants(tones)[:3]:
            changed = [i for i in range(len(v)) if E.surface(v)[i] != said_right[i]]
            record("tone-swap", spk, rr, syls, v, ("tone", changed[0], said_right[changed[0]], tones[changed[0]]))
        if word in NEAR:
            k, shape, kind = NEAR[word]
            record("near-miss", spk, rr, syls, tones, ("near", k, kind), shapes={k: shape})
        if word == "雨傘":
            record("3+3", spk, rr, syls, tones, ("sandhi", 0), shapes={0: S.TONE_SHAPES[3]})
        if word in ("地圖", "珍珠奶茶"):
            k = 1 if word == "地圖" else 3
            changed = list(syls)
            o, f, tn = changed[k]
            changed[k] = (UNASPIRATE[o], f, tn)
            record("breath", spk, rr, changed, tones, ("breath", k))
        if len(syls) > 1:
            record("slow", spk, rr, syls, tones, ("tempoSlow",), rate=1.9)
            record("fast", spk, rr, syls, tones, ("tempoFast",), rate=0.5)
        if 5 in tones:
            k = tones.index(5)
            said = list(tones)
            said[k] = 1
            record("neutral-full", spk, rr, syls, said, ("neutral", k), shapes={k: S.neutral_shape(tones[k - 1])})
    return out


def old_advice(r) -> tuple[str, int | None]:
    """ProsodyScore.advice as the app had it (with the whole word's speed)."""
    take, band, sc = r["take"], r["band"], r["sc"]
    kind, i = D.old_advice(sc, take, band)
    many = len(take) > 1
    if many:
        tempo_d = math.log2(max(E.word_duration(take), 0.05) / max(band.word_duration, 0.05))
        tempo = E.soft(tempo_d, max(E.TEMPO_TOLERANCE, 1.5 * band.word_duration_log2_sd))
        if kind == "great" and tempo < 0.6:
            return ("slower" if tempo_d > 0 else "faster", None)
        if kind in ("longer", "shorter"):
            t, b = take[i], band.syllables[i]
            share_fit = E.soft(t.share - b.share, max(E.SHARE_SD_FLOOR, b.share_sd))
            if tempo < share_fit:
                return ("slower" if tempo_d > 0 else "faster", None)
    return (kind, i)


def verdicts(r, d: D.Diagnosis):
    """(top right, any right, located, old right) for a planted mistake."""
    e = r["expect"]
    old_kind, old_i = old_advice(r)

    def ok(issue, polish_ok=False):
        if issue is None:
            return False
        if e[0] == "tone":
            _, k, said, written = e
            fam = {"sandhi33", "riseShort"} if (written == 3 and said == 2) else FAMILY.get(said, set())
            return issue.syllable == k and issue.kind in fam
        if e[0] == "near":
            return issue.syllable == e[1] and issue.kind in ({e[2], "riseWrongWay"} if e[2] == "riseShort" else {e[2]})
        if e[0] == "sandhi":
            return issue.syllable == 0 and issue.kind == "sandhi33"
        if e[0] == "breath":
            return issue.syllable == e[1] and issue.kind == "breathShort"
        if e[0] in ("tempoSlow", "tempoFast"):
            return issue.kind == e[0]
        if e[0] == "neutral":
            return issue.syllable == e[1] and issue.kind == "neutralLong"
        return False

    first = d.issues[0] if d.issues else d.polish
    top = ok(first)
    anyr = any(ok(i) for i in d.issues) or (not d.issues and ok(d.polish))
    loc = first is not None and (first.syllable == e[1] if e[0] in ("tone", "near", "breath", "neutral") else
                                 first.syllable == 0 if e[0] == "sandhi" else first.syllable is None)
    if e[0] == "tone":
        _, k, said, written = e
        fam = {"riseMore"} if (written == 3 and said == 2) else OLD_FAMILY.get(said, set())
        old = old_i == k and old_kind in fam
    elif e[0] == "near":
        want = {"riseShort": {"riseMore"}, "notLowEnough": {"lower"}, "fallShort": {"fallMore"}, "pitchLow": {"higher"}}[e[2]]
        old = old_i == e[1] and old_kind in want
    elif e[0] == "sandhi":
        old = old_i == 0 and old_kind == "riseMore"
    elif e[0] == "breath":
        old = False                       # the old line never spoke of the breath
    elif e[0] in ("tempoSlow", "tempoFast"):
        old = old_kind == ("slower" if e[0] == "tempoSlow" else "faster")
    else:
        old = old_i == e[1] and old_kind == "shorter"
    return top, anyr, loc, old


def diagnose(r) -> D.Diagnosis:
    return D.diagnose(r["take"], r["band"], r["sc"], r["written"], r["said"], r["kinds"], r["vots"])


def report(records: list[dict]) -> None:
    natives = [r for r in records if r["case"] in ("native", "learner-right")]
    measures = defaultdict(list)
    for r in natives:
        for name, v in D.polish_measures(r["take"], r["band"], r["said"]):
            measures[name].append(v)
    print("ネイティブ（正しい読み）の「さらに近づけるなら」の測り値: 5% / 50% / 95%")
    for name, v in sorted(measures.items()):
        v = np.array(v)
        print(f"  {name:10s} n={len(v):3d}  {np.percentile(v, 5):6.2f} {np.median(v):6.2f} {np.percentile(v, 95):6.2f}")
    fa = [diagnose(r) for r in natives]
    issues = sum(bool(d.issues) for d in fa)
    polish = sum(d.polish is not None for d in fa)
    kinds = defaultdict(int)
    for d in fa:
        for i in d.issues:
            kinds[i.kind] += 1
    print(f"\n正しい読み {len(fa)} 回: 直す所が出た {issues}（{100 * issues / len(fa):.1f}%）、"
          f"さらに近づけるなら {polish}（{100 * polish / len(fa):.1f}%）  {dict(kinds)}")
    print("\n| 間違い | 回数 | 当たり（1つ目） | 当たり（3つの中） | 場所 | 前の一言 |")
    print("|---|---|---|---|---|---|")
    names = {"tone-swap": "声調を丸ごと替えた", "near-miss": "惜しい間違い（日本語話者に多い形）", "3+3": "3声＋3声を変えずに",
             "breath": "語の途中の有気音を無気で", "slow": "全体がとても遅い", "fast": "全体がとても速い",
             "neutral-full": "軽声をふつうの音節で"}
    for case, label in names.items():
        rs = [r for r in records if r["case"] == case]
        if not rs:
            continue
        v = np.array([verdicts(r, diagnose(r)) for r in rs])
        pct = 100 * v.mean(axis=0)
        print(f"| {label} | {len(rs)} | {pct[0]:.0f}% | {pct[1]:.0f}% | {pct[2]:.0f}% | {pct[3]:.0f}% |")
    near = [r for r in records if r["case"] == "near-miss"]
    by = defaultdict(list)
    for r in near:
        by[r["word"]].append(verdicts(r, diagnose(r))[1])
    print("\n惜しい間違いの語ごと（3つの中・さらに近づけるなら を含む）:",
          {w: f"{100 * np.mean(v):.0f}%" for w, v in by.items()})
    swaps = [r for r in records if r["case"] == "tone-swap"]
    miss = defaultdict(int)
    for r in swaps:
        d = diagnose(r)
        if not verdicts(r, d)[0]:
            f = d.issues[0] if d.issues else d.polish
            miss[(r["expect"][2], f.kind if f else "none", f.syllable == r["expect"][1] if f else None)] += 1
    print("声調を替えた読みで1つ目が外れた時（言うべき声調, 出た種類, 場所が合ったか）:",
          dict(sorted(miss.items(), key=lambda x: -x[1])[:10]))


def main() -> None:
    if "--report" not in sys.argv or not CACHE.exists():
        with ProcessPoolExecutor(max_workers=4) as ex:
            records = [r for rs in ex.map(run_word, WORDS) for r in rs]
        CACHE.write_bytes(pickle.dumps(records))
    records = pickle.loads(CACHE.read_bytes())
    report(records)


if __name__ == "__main__":
    main()
