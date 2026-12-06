"""A tone judge for the review's spoken answers, learned from Taiwanese natives' real voices (a proposal, 2026-12-06).

The review knows the word, so it knows every syllable's tone and its neighbours'. The question for each syllable is
the listener's: which tone does this pitch sound like here? The band score (`ProsodyScore`) asks something else — "how
close is it to these natives' curves" — and a word said alone, clearly, is far from natives' sentences, while a whole
tone said as another can stay inside a wide band.

The judge: for one syllable, the app's own measures (`engine.analyze_frames` → `normalize`: ten pitch levels on the
speaker's 1–5 scale, length share, loudness) of it and of its neighbours, and the neighbours' tones as the word writes
them (coarticulation: a 2nd tone after a 1st rises less); out: the chance of each of the five tones. The syllable's own
tone is never an input. A small network (one hidden layer) the phone runs in microseconds; trained on the
`cv_gate_eval.py` tokens of Common Voice zh-TW speakers born in Taiwan (CC0; only the weights leave the lab).

Training adds, per token, the same voice with one syllable's pitch replaced (WORLD) by a tone said clearly — the right one
(label: the right tone) and a wrong one (label: the tone said) — so the judge learns that a clear, textbook tone is still
that tone, and the speaker's scale is jittered (a glide measures a range ±20 % wider or narrower than speech does).

Evaluation: five folds by speaker (a speaker is never both trained on and judged). For each line (the right tone's chance
under which a syllable fails, set where a share of natives' syllables fall):
- natives' tokens that pass (every syllable, except 3+3's first, over the line), clear-right tokens that pass,
- clear-wrong and native-wrong tokens stopped at the changed syllable.
The band score of today (`SpeakGate.syllableLine`, bands of 24 other natives of the same tones and place) on the same
tokens for comparison.

    python -I cv_tone_judge.py <cvgate.pkl> [out.json]
    python -I cv_tone_judge.py --export <cvgate.pkl> <line> <sure>   # ToneJudge.json for the app + the test fixture
"""
from __future__ import annotations

import json
import os
import pickle
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402

TONES = [1, 2, 3, 4, 5]
PLACES = ["first", "last", "alone"]
HIDDEN = 48
JITTER_SCALE = (0.8, 1.25)
JITTER_SHIFT = 0.35
SYNTHETIC = Path(os.environ.get("DIAG_CACHE", "/tmp/diagnosis_eval.pkl"))


def jittered(rng: E.SpeakerRange, r: np.random.Generator) -> E.SpeakerRange:
    span = max(rng.high - rng.low, E.MINIMUM_SPAN) * r.uniform(*JITTER_SCALE)
    middle = (rng.low + rng.high) / 2 + r.uniform(-JITTER_SHIFT, JITTER_SHIFT) * span / 4
    return E.SpeakerRange(middle - span / 2, middle + span / 2)


def one_hot(v, values):
    return [1.0 if v == x else 0.0 for x in values]


def features(take: list[E.NormSyl], tones: list[int], k: int) -> list[float]:
    """Syllable k of a word: its pitch, its place in the word, its neighbours' pitch and written (said) tones."""
    said = E.surface(tones)
    s = take[k]
    word_mean = float(np.mean([np.mean(t.levels) for t in take]))
    lv = np.array(s.levels)
    out = list(lv)                                   # 10: the pitch on the speaker's scale
    out += list(lv - word_mean)                      # 10: against the word's own mean
    # No length in seconds: a word said alone is slower than these sentences' words (only its share of the word).
    out += [s.slope, s.share if len(take) > 1 else 0.5, s.mean_loudness / 10.0, word_mean]
    for j in (k - 1, k + 1):                          # neighbours: mean, their near edge, slope, tone written
        if 0 <= j < len(take):
            t = take[j]
            edge = t.levels[-1] if j < k else t.levels[0]
            out += [1.0, float(np.mean(t.levels)) - word_mean, edge - lv[0 if j < k else -1], t.slope]
            out += one_hot(said[j], TONES)
        else:
            out += [0.0, 0.0, 0.0, 0.0] + [0.0] * 5
    out += [len(take) == 1, k == 0, k == len(take) - 1]
    return out


def rows_of(records, ranges, r, jitter: bool, use_variants: bool):
    """Training rows: (features, tone said, speaker)."""
    X, y, spk = [], [], []
    for rec in records:
        rng = ranges[rec["spk"]]
        rr = jittered(rng, r) if jitter else rng
        said = E.surface(rec["tones"])
        if rec["take"] is not None:
            nz = E.normalize(rec["take"], rr)
            for k in range(rec["n"]):
                X.append(features(nz, rec["tones"], k))
                y.append(said[k])
                spk.append(rec["spk"])
        if use_variants and rec["variants"]:
            k = rec["at"]
            for name, label in (("clear_right", said[k]), ("clear_wrong", rec["said"])):
                t = rec["variants"].get(name)
                if t is None:
                    continue
                nz = E.normalize(t, rr)
                X.append(features(nz, rec["tones"], k))
                y.append(label)
                spk.append(rec["spk"])
    return np.array(X, np.float32), np.array(y), np.array(spk)


def make_model():
    from sklearn.neural_network import MLPClassifier
    from sklearn.pipeline import make_pipeline
    from sklearn.preprocessing import StandardScaler
    return make_pipeline(StandardScaler(), MLPClassifier((HIDDEN,), alpha=3e-3, max_iter=400, early_stopping=True,
                                                        random_state=0))


def chance(model, take, tones, k):
    p = model.predict_proba(np.array([features(take, tones, k)], np.float32))[0]
    return dict(zip(model.classes_.tolist(), p.tolist()))


def folds(spk: np.ndarray, n: int = 5) -> dict:
    names = sorted(set(spk))
    r = np.random.default_rng(11)
    order = r.permutation(len(names))
    return {names[i]: int(j % n) for j, i in enumerate(order)}


def evaluate(cache: Path, out: Path | None):
    data = pickle.loads(cache.read_bytes())
    ranges, records = data["ranges"], data["records"]
    records = [r for r in records if r["spk"] in ranges]
    fold = folds(np.array([r["spk"] for r in records]))
    r = np.random.default_rng(5)
    judged = []   # per record: dict(kind → min chance over the judged syllables / chance at the changed syllable)
    for f in range(5):
        train = [x for x in records if fold[x["spk"]] != f]
        test = [x for x in records if fold[x["spk"]] == f]
        if not test or not train:
            continue
        X1, y1, _ = rows_of(train, ranges, r, jitter=False, use_variants=True)
        X2, y2, _ = rows_of(train, ranges, r, jitter=True, use_variants=True)
        model = make_model().fit(np.vstack([X1, X2]), np.concatenate([y1, y2]))
        acc = model.score(*rows_of(test, ranges, r, jitter=False, use_variants=False)[:2])
        print(f"fold {f}: train rows {len(y1) + len(y2)}, natives' syllables right {100 * acc:.1f}%", flush=True)
        for rec in test:
            rng = ranges[rec["spk"]]
            said = E.surface(rec["tones"])
            exempt = set(range(rec["n"])) - set(judged_syllables(rec["tones"], said))
            row = dict(rec=rec)
            if rec["take"] is not None:
                nz = E.normalize(rec["take"], rng)
                row["native"] = min((chance(model, nz, rec["tones"], k).get(said[k], 0.0)
                                     for k in range(rec["n"]) if k not in exempt), default=1.0)
            if rec["variants"]:
                k = rec["at"]
                for name in ("vocoded", "clear_right", "clear_wrong", "native_wrong"):
                    t = rec["variants"].get(name)
                    if t is None:
                        continue
                    nz = E.normalize(t, rng)
                    if name in ("vocoded", "clear_right"):
                        row[name] = min((chance(model, nz, rec["tones"], j).get(said[j], 0.0)
                                         for j in range(rec["n"]) if j not in exempt), default=1.0)
                    else:
                        row[name] = chance(model, nz, rec["tones"], k).get(said[k], 0.0)
            judged.append(row)
    table = {}
    print("\n線（正しい声調の確率）  native 通す  clear_right 通す  vocoded 通す  clear_wrong 止める  native_wrong 止める")
    for line in (0.02, 0.05, 0.08, 0.1, 0.15, 0.2, 0.25, 0.3):
        rates = {}
        for name in ("native", "clear_right", "vocoded", "clear_wrong", "native_wrong"):
            v = np.array([x[name] for x in judged if name in x])
            rates[name] = float(np.mean(v >= line if name in ("native", "clear_right", "vocoded") else v < line))
        table[str(line)] = rates
        print(f"  {line:4.2f}               {100 * rates['native']:5.1f}%      {100 * rates['clear_right']:5.1f}%"
              f"        {100 * rates['vocoded']:5.1f}%       {100 * rates['clear_wrong']:5.1f}%"
              f"            {100 * rates['native_wrong']:5.1f}%")
    by_n = defaultdict(lambda: defaultdict(list))
    for x in judged:
        for name in ("native", "clear_right", "clear_wrong", "native_wrong"):
            if name in x:
                by_n[x["rec"]["n"]][name].append(x[name])
    line = 0.1
    print(f"\n語の長さごと（線 {line}）")
    for n in sorted(by_n):
        d = by_n[n]
        print(f"  {n}音節: native {100 * np.mean(np.array(d['native']) >= line):5.1f}%  clear_right "
              f"{100 * np.mean(np.array(d['clear_right']) >= line):5.1f}%  clear_wrong "
              f"{100 * np.mean(np.array(d['clear_wrong']) < line):5.1f}%  native_wrong "
              f"{100 * np.mean(np.array(d['native_wrong']) < line):5.1f}%")
    if SYNTHETIC.exists():
        X1, y1, _ = rows_of(records, ranges, r, jitter=False, use_variants=True)
        X2, y2, _ = rows_of(records, ranges, r, jitter=True, use_variants=True)
        synthetic_check(make_model().fit(np.vstack([X1, X2]), np.concatenate([y1, y2])), SYNTHETIC)
    band = band_baseline(records, ranges)
    if out:
        out.write_text(json.dumps(dict(judge=table, band=band), ensure_ascii=False, indent=1))
    return judged


def band_baseline(records, ranges, limit=E.PATTERN_LIMIT):
    """Today's check: bands of up to 24 other natives (same tones, length, place), every syllable ≥ 65 but 3+3's."""
    pool = defaultdict(list)
    for x in records:
        if x["take"] is not None:
            pool[(x["n"], x["pos"], tuple(x["tones"]))].append(x)
    r = np.random.default_rng(3)
    counts = defaultdict(lambda: [0, 0])
    for x in records:
        others = [o for o in pool[(x["n"], x["pos"], tuple(x["tones"]))] if o["spk"] != x["spk"]]
        if len(others) < 2:
            continue
        others = [others[i] for i in r.permutation(len(others))[:limit]]
        band = E.make_band([E.normalize(o["take"], ranges[o["spk"]]) for o in others])
        if band is None:
            continue
        rng = ranges[x["spk"]]
        said = E.surface(x["tones"])
        exempt = set(range(x["n"])) - set(judged_syllables(x["tones"], said))

        def passes(t):
            sc = E.score(E.normalize(t, rng), band)
            return None if sc is None else all(s.total >= E.CLOSE for k, s in enumerate(sc.syllables) if k not in exempt)

        def at_k(t):
            sc = E.score(E.normalize(t, rng), band)
            return None if sc is None else sc.syllables[x["at"]].total >= E.CLOSE

        cases = [("native", x["take"], passes)]
        for name in ("vocoded", "clear_right"):
            cases.append((name, x["variants"].get(name), passes))
        for name in ("clear_wrong", "native_wrong"):
            cases.append((name, x["variants"].get(name), at_k))
        for name, t, fn in cases:
            if t is None:
                continue
            v = fn(t)
            if v is None:
                continue
            c = counts[name]
            c[0] += 1
            c[1] += v if name in ("native", "vocoded", "clear_right") else (not v)
    print("\n今の判定（帯 24人・音節 ≥ 65）: " + "  ".join(
        f"{k} {'通す' if k in ('native', 'vocoded', 'clear_right') else '止める'} {100 * v[1] / v[0]:.1f}% ({v[0]})"
        for k, v in counts.items() if v[0]))
    return {k: round(v[1] / v[0], 4) for k, v in counts.items() if v[0]}


def judged_syllables(written, said):
    """The syllables the review checks: not the ones natives change (3+3's first, 一, 不) and not a neutral one (a
    neutral syllable said full is still the word)."""
    return [k for k in range(len(said)) if said[k] == written[k] and said[k] != 5]


def synthetic_check(model, path: Path, lines=(0.05, 0.1, 0.15, 0.2)):
    """The same judge on `diagnosis_eval.py`'s synthetic words said alone (ranges from a glide, learners' cases)."""
    records = pickle.loads(path.read_bytes())
    by = defaultdict(list)
    for r in records:
        ks = judged_syllables(r["written"], r["said"])
        p = [chance(model, r["take"], r["written"], k).get(r["said"][k], 0.0) for k in ks]
        at = r["expect"][1] if r["case"] == "tone-swap" else None
        by[r["case"]].append((p, ks, at))
    print("\n合成の声（1語だけ）: 線ごとに 通す（tone-swap は 止める）")
    for line in lines:
        row = []
        for case, v in by.items():
            if case == "tone-swap":
                rate = np.mean([p[ks.index(at)] < line if at in ks else False for p, ks, at in v])
            else:
                rate = np.mean([all(x >= line for x in p) for p, _, _ in v])
            row.append(f"{case} {100 * rate:.0f}%")
        print(f"  {line:4.2f}: " + "  ".join(row))


def export(cache: Path, line: float, sure: float):
    """Trains on every speaker and writes the app's weights and the fixture `ToneJudgeTests` checks the phone against."""
    data = pickle.loads(cache.read_bytes())
    ranges, records = data["ranges"], [r for r in data["records"] if r["spk"] in data["ranges"]]
    r = np.random.default_rng(5)
    X1, y1, _ = rows_of(records, ranges, r, jitter=False, use_variants=True)
    X2, y2, _ = rows_of(records, ranges, r, jitter=True, use_variants=True)
    model = make_model().fit(np.vstack([X1, X2]), np.concatenate([y1, y2]))
    scaler, mlp = model.steps[0][1], model.steps[1][1]
    assert mlp.classes_.tolist() == TONES and mlp.out_activation_ == "softmax"
    w = dict(tones=TONES, mean=scaler.mean_.tolist(), scale=scaler.scale_.tolist(),
             hidden=dict(weights=mlp.coefs_[0].T.tolist(), bias=mlp.intercepts_[0].tolist()),
             output=dict(weights=mlp.coefs_[1].T.tolist(), bias=mlp.intercepts_[1].tolist()),
             line=line, sure=sure,
             source="Common Voice Scripted Speech 27.0 zh-TW, speakers born in Taiwan (CC0); cv_tone_judge.py",
             speakers=len(ranges), rows=int(len(y1) + len(y2)))
    app = HERE.parents[1] / "ios" / "CatchWords" / "Resources" / "Pronunciation" / "ToneJudge.json"
    app.write_text(json.dumps(w, separators=(",", ":")))
    # The fixture: a made-up word (no voice of anyone in it), its inputs and chances.
    fr = np.random.default_rng(1)
    cases = []
    for tones in ([1], [2, 4], [3, 3], [4, 5], [3, 2, 1]):
        take = []
        start = 0.0
        for t in tones:
            base = {1: 4.3, 2: 2.8, 3: 1.8, 4: 4.2, 5: 2.3}[t] + fr.normal(0, 0.2)
            slope = {1: 0.0, 2: 1.4, 3: -0.8, 4: -2.4, 5: -0.4}[t]
            levels = [base + slope * k / 9 + fr.normal(0, 0.05) for k in range(10)]
            dur = float(fr.uniform(0.18, 0.32))
            take.append(E.NormSyl(levels, [float(-6 + fr.normal(0, 2)) for _ in range(10)], 0.0, dur,
                                  float(-8 + fr.normal(0, 2)), start, start + dur))
            start += dur + 0.03
        total = sum(t.duration for t in take)
        for t in take:
            t.share = t.duration / total
        said = E.surface(tones)
        feats = [features(take, tones, k) for k in range(len(take))]
        cases.append(dict(take=[dict(levels=t.levels, loudness=t.loudness, share=t.share, duration=t.duration,
                                     meanLoudness=t.mean_loudness, start=t.start, end=t.end) for t in take],
                          said=said, features=[list(map(float, f)) for f in feats],
                          chances=model.predict_proba(np.array(feats, np.float32)).tolist()))
    fixture = HERE.parents[1] / "ios" / "CatchWordsTests" / "ToneJudgeFixture.json"
    fixture.write_text(json.dumps(cases))
    print("wrote", app, app.stat().st_size, "bytes and", fixture)


if __name__ == "__main__":
    if sys.argv[1] == "--export":
        export(Path(sys.argv[2]), float(sys.argv[3]), float(sys.argv[4]))
    else:
        evaluate(Path(sys.argv[1]), Path(sys.argv[2]) if len(sys.argv) > 2 else None)
