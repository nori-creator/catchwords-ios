"""A tone judge for the middle of read sentences (a lab step toward the sentence-reading practice, 2026-12-08).

`sentence_tones.py` checks a read sentence with the review's tone judge (`ToneJudge.json`), cut into stretches of three
syllables. That judge learned from the first and last 1–3 syllables of sentences and from short sentences said whole
(`cv_gate_eval.windows`): it never heard a stretch from the middle of a sentence, where tones are shorter, flatter and
shaped by both neighbours. On held-out natives it marks a syllable in 18 % of whole native sentences at line 0.02 and
stops 60 % of whole tones said as another (README, 「文を読む練習」).

Here a judge learns from exactly what it will judge: every sentence of Common Voice zh-TW speakers born in Taiwan
(CC0; the clips stay in the lab, only weights and totals leave it) — but never the held-out speakers of
`sentence_score.py` / `sentence_tones.py` — cut into the same stretches of three at the aligner's times
(`sentence_tones.stretches`). Rows per sentence:
- **natural** and **vocoded** (WORLD with its own pitch): every syllable labelled with the tone natives say;
- **wrong**: 1–2 syllables given the textbook shape of a whole other tone (labelled with that tone), the rest as said;
- **clear**: 1–2 syllables given the textbook shape of their own tone (labelled with it) — a careful learner is right.
Each speaker's range is from their own sentences' voiced frames, as `sentence_tones.error_pass` does.

    python -I sentence_judge.py extract <cv dir> <aligned.jsonl> <out rows.pkl> [workers] [sentences per speaker]
    python -I sentence_judge.py word-rows <cvgate cache.pkl> <aligned.jsonl> <word rows.pkl>
    python -I sentence_judge.py export <rows.pkl> <out.json> [word rows.pkl]   # weights in the app's ToneJudge format
    python -I sentence_judge.py held <cv dir> <aligned.jsonl> <held takes.pkl> [workers]   # the held-out test, made once
    python -I sentence_judge.py compare <held takes.pkl> <out.json> <judge.json>…   # every judge on the same takes
    SENT_ALL=1 …extract / word-rows: every speaker (the app's weights, once the comparison is done)
"""
from __future__ import annotations

import json
import pickle
import sys
from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
from cv_gate_eval import SKIP, cut, load, tone_of  # noqa: E402
from cv_tone_judge import TONES, features, jittered, make_model  # noqa: E402
from sentence_tones import held_sentences, stretches  # noqa: E402

MIN_SYL = 6


def modified(w, syl, plan, rng):
    """The sentence resynthesised with each (syllable, contour in levels) span's pitch replaced (`error_pass`)."""
    from sentence_score import STEP
    f0 = w.f0.copy()
    for k, shape in plan:
        a, b = int(syl[k]["start"] / STEP), int(syl[k]["end"] / STEP)
        inside = np.where(f0[a:b] > 0)[0] + a
        if len(inside) < 4:
            continue
        lv = np.interp(np.linspace(0, len(shape) - 1, len(inside)), np.arange(len(shape)), shape)
        target = np.log2([E.hertz(rng.semitones_at(v)) for v in lv])
        ramp = np.clip(np.minimum(inside - inside[0], inside[-1] - inside) / 3, 0, 1)
        f0[inside] = 2 ** (np.log2(f0[inside]) + ramp * (target - np.log2(f0[inside])))
    return w.pw.synthesize(np.ascontiguousarray(f0), w.sp, w.ap, 16_000, frame_period=5.0).astype(np.float32)


def rows_of(y, syl, tones, labels, rng):
    """(take of each stretch, its tones, its labels) of one version of a sentence."""
    import improvement as I
    out = []
    for i, j in stretches(len(syl)):
        if any(t["char"] in SKIP for t in syl[i:j]):
            continue
        take = E.analyze_frames(I.frames(cut(y, syl[i]["start"], syl[j - 1]["end"])), j - i)
        if take is None or len(take.syllables) != j - i:
            continue
        out.append((take, tones[i:j], labels[i:j]))
    return out


def speaker_pass(args):
    spk, utts, cv, seed = args
    import improvement as I
    import synth as S
    from sentence_score import Sentence
    r = np.random.default_rng(seed)
    xs, voiced = [], []
    for u in utts:
        try:
            x = load(cv / "test" / "wav" / spk / u["utt"])
        except (OSError, ValueError, AssertionError):
            continue
        xs.append((u, x))
        voiced += [p for p in E.track(I.frames(x)) if p is not None]
    voiced.sort()
    if len(voiced) < 100:
        return spk, None, []
    rng = E.SpeakerRange.from_speech(E.percentile(voiced, 0.05), E.percentile(voiced, 0.95))
    out = []
    for u, x in xs:
        syl = u["syllables"]
        tones = [tone_of(t["pinyin"]) for t in syl]
        said = E.surface(tones)
        can = [k for k, t in enumerate(said) if t in (1, 2, 3, 4) and syl[k]["char"] not in SKIP]
        if len(can) < 4:
            continue
        out += [("natural",) + t for t in rows_of(x, syl, tones, said, rng)]
        try:
            w = Sentence(x, syl)
        except (ValueError, IndexError):
            continue
        out += [("vocoded",) + t for t in rows_of(modified(w, syl, [], rng), syl, tones, said, rng)]
        for name in ("wrong", "clear"):
            ks = sorted(r.choice(can, size=int(r.integers(1, 3)), replace=False).tolist())
            labels = list(said)
            plan = []
            for k in ks:
                t2 = int(r.choice([t for t in (1, 2, 3, 4) if t != said[k]])) if name == "wrong" else said[k]
                labels[k] = t2
                plan.append((k, S.TONE_SHAPES[t2]))
            out += [(name,) + t for t in rows_of(modified(w, syl, plan, rng), syl, tones, labels, rng)]
    return spk, rng, out


def held_out(aligned: Path) -> set[str]:
    """The test speakers kept out of training — none with `SENT_ALL=1` (the app's weights, after the comparison)."""
    import os
    return set() if os.environ.get("SENT_ALL") == "1" else set(held_sentences(aligned))


def extract(cv: Path, aligned: Path, cache: Path, workers: int, per: int):
    held = held_out(aligned)
    groups = defaultdict(list)
    for line in aligned.open():
        u = json.loads(line)
        if u["spk"] not in held and len(u["syllables"]) >= MIN_SYL:
            groups[u["spk"]].append(u)
    done = pickle.loads(cache.read_bytes()) if cache.exists() else dict(ranges={}, takes={})
    todo = [s for s in sorted(groups) if s not in done["takes"]]
    print(f"held out {len(held)} speakers; to do {len(todo)} speakers", flush=True)
    jobs = [(s, groups[s][:per], cv, 4000 + i) for i, s in enumerate(todo)]
    with ProcessPoolExecutor(workers) as ex:
        for n, (spk, rng, takes) in enumerate(ex.map(speaker_pass, jobs, chunksize=1), 1):
            if rng is not None:
                done["ranges"][spk] = rng
            done["takes"][spk] = takes
            if n % 10 == 0 or n == len(jobs):
                cache.write_bytes(pickle.dumps(done))
                print(f"  {n}/{len(jobs)} speakers, {sum(len(v) for v in done['takes'].values())} stretches", flush=True)


# MARK: - the held-out test, made once and judged by any judge

def held_pass(args):
    """`sentence_tones.error_pass` with a fixed seed per speaker and the stretch takes kept (not one judge's chances):
    the natives through the vocoder, and 1–3 syllables said in a whole other tone (`wrong`) or as a Japanese speaker's
    near miss of the right one (`near`)."""
    spk, utts, cv = args
    import zlib
    import improvement as I
    import synth as S
    from cv_gate_eval import NEAR_MISS
    from sentence_score import Sentence
    r = np.random.default_rng(zlib.crc32(spk.encode()))
    xs, voiced = [], []
    for u in utts:
        try:
            x = load(cv / "test" / "wav" / spk / u["utt"])
        except (OSError, ValueError, AssertionError):
            continue
        xs.append((u, x))
        voiced += [p for p in E.track(I.frames(x)) if p is not None]
    voiced.sort()
    if len(voiced) < 100:
        return spk, None, []
    rng = E.SpeakerRange.from_speech(E.percentile(voiced, 0.05), E.percentile(voiced, 0.95))
    out = []
    for u, x in xs:
        syl = u["syllables"]
        tones = [tone_of(t["pinyin"]) for t in syl]
        said = E.surface(tones)
        can = [k for k, t in enumerate(said) if t in (1, 2, 3, 4) and syl[k]["char"] not in SKIP]
        if len(can) < 4:
            continue
        try:
            w = Sentence(x, syl)
        except (ValueError, IndexError):
            continue
        plans = {"vocoded": []}
        for n in (1, 2, 3):
            ks = sorted(r.choice(can, size=n, replace=False).tolist())
            plans[f"wrong{n}"] = [(k, "wrong", int(r.choice([t for t in (1, 2, 3, 4) if t != said[k]]))) for k in ks]
            plans[f"near{n}"] = [(k, "near", said[k]) for k in ks]
        for name, plan in plans.items():
            y = modified(w, syl, [(k, S.TONE_SHAPES[t2] if kind == "wrong" else NEAR_MISS[t2]) for k, kind, t2 in plan],
                         rng)
            changed = {k: (kind, t2) for k, kind, t2 in plan}
            parts = []
            for i, j in stretches(len(syl)):
                if any(t["char"] in SKIP for t in syl[i:j]):
                    continue
                take = E.analyze_frames(I.frames(cut(y, syl[i]["start"], syl[j - 1]["end"])), j - i)
                if take is None or len(take.syllables) != j - i:
                    continue
                parts.append(dict(take=take, tones=tones[i:j],
                                  marks=[changed.get(k, ("none", said[k])) + (said[k],) for k in range(i, j)]))
            out.append(dict(version=name, parts=parts))
    return spk, rng, out


def held(cv: Path, aligned: Path, cache: Path, workers: int):
    from sentence_tones import held_sentences as hs
    done = pickle.loads(cache.read_bytes()) if cache.exists() else dict(ranges={}, sents={})
    jobs = [(s, u, cv) for s, u in hs(aligned).items() if s not in done["sents"]]
    print(f"held: {len(done['sents'])} done, {len(jobs)} to go", flush=True)
    with ProcessPoolExecutor(workers) as ex:
        for n, (spk, rng, sents) in enumerate(ex.map(held_pass, jobs, chunksize=1), 1):
            if rng is not None:
                done["ranges"][spk] = rng
            done["sents"][spk] = sents
            if n % 5 == 0 or n == len(jobs):
                cache.write_bytes(pickle.dumps(done))
                print(f"  held {n}/{len(jobs)}", flush=True)


def compare(cache: Path, judges: list[Path]) -> dict:
    """Each judge on the same held-out sentences: per line, wrong tones stopped, near misses stopped, untouched
    syllables stopped, native sentences (vocoded) with a stop, and syllables named right on natives."""
    from citation_eval import AppJudge
    from sentence_tones import LINES
    data = pickle.loads(cache.read_bytes())
    result = {}
    for path in judges:
        judge = AppJudge(path)
        rows = []   # (speaker, version, sentence index, kind, chance of the right tone, named)
        for spk, sents in data["sents"].items():
            rng = data["ranges"].get(spk)
            if rng is None:
                continue
            for si, s in enumerate(sents):
                for part in s["parts"]:
                    nz = E.normalize(part["take"], rng)
                    for k, (kind, t2, right) in enumerate(part["marks"]):
                        if right == 5:
                            continue
                        c = judge.chances(features(nz, part["tones"], k))
                        rows.append((spk, s["version"], si, kind, c[right], max(c, key=c.get) == right))
        out = {}
        print(f"\n== {path.name}")
        print(" line   wrong stopped  near stopped  untouched stopped  native sentences with a stop  natives named right")
        named = np.mean([n for _, v, _, kind, _, n in rows if v == "vocoded"])
        for line in LINES:
            wrong = np.mean([p < line for _, _, _, kind, p, _ in rows if kind == "wrong"])
            near = np.mean([p < line for _, _, _, kind, p, _ in rows if kind == "near"])
            clean = np.mean([p < line for _, v, _, kind, p, _ in rows if kind == "none" and v != "vocoded"])
            per = defaultdict(bool)
            for spk, v, si, _, p, _ in rows:
                if v == "vocoded":
                    per[(spk, si)] |= p < line
            native = np.mean(list(per.values()))
            out[str(line)] = dict(wrong_stopped=float(wrong), near_stopped=float(near), untouched_stopped=float(clean),
                                  native_sentence_flagged=float(native))
            print(f" {line:<5}  {100 * wrong:10.1f}%  {100 * near:10.1f}%  {100 * clean:14.1f}%  {100 * native:20.1f}%"
                  f"  {100 * named:16.1f}%")
        out["natives_named_right"] = float(named)
        # the fair view: each judge with its own line, set so that the same share of native sentences gets a stop
        lowest = defaultdict(lambda: 1.0)
        for spk, v, si, _, p, _ in rows:
            if v == "vocoded":
                lowest[(spk, si)] = min(lowest[(spk, si)], p)
        lowest = np.array(list(lowest.values()))
        wrong_p = np.array([p for _, _, _, kind, p, _ in rows if kind == "wrong"])
        near_p = np.array([p for _, _, _, kind, p, _ in rows if kind == "near"])
        native_p = np.array([p for _, v, _, _, p, _ in rows if v == "vocoded"])
        out["same_native_rate"] = {}
        print(" native sentences with a stop → its line: wrong stopped / near stopped")
        for rate in (0.05, 0.1, 0.2, 0.3):
            line = float(np.quantile(lowest, rate))
            w, n = float(np.mean(wrong_p < line)), float(np.mean(near_p < line))
            out["same_native_rate"][str(rate)] = dict(line=line, wrong_stopped=w, near_stopped=n)
            print(f"   {100 * rate:4.0f}%  → {line:.4f}: {100 * w:5.1f}% / {100 * n:5.1f}%")
        # how well the chance of the right tone tells a wrong syllable from a native one (1 = always, 0.5 = never)
        both = np.concatenate([wrong_p, native_p])
        ranks = both.argsort().argsort() + 1
        auc = (ranks[len(wrong_p):].sum() - len(native_p) * (len(native_p) + 1) / 2) / (len(wrong_p) * len(native_p))
        out["wrong_vs_native_auc"] = float(auc)
        print(f"   wrong vs native syllables, AUC {auc:.3f}")
        result[path.name] = out
    return result


def training_rows(data, r, jitter):
    X, y = [], []
    for spk, takes in data["takes"].items():
        if spk not in data["ranges"]:
            continue
        rng = jittered(data["ranges"][spk], r) if jitter else data["ranges"][spk]
        for _, take, tones, labels in takes:
            nz = E.normalize(take, rng)
            for k in range(len(nz)):
                X.append(features(nz, tones, k))
                y.append(labels[k])
    return np.array(X, np.float32), np.array(y)


def export(cache: Path, out: Path, word_rows: Path | None):
    """Weights in `ToneJudge.json`'s format, for `sentence_tones.py errors` (and later the app). `word_rows`: a pickle of
    (X, y) from the review judge's training (`cv_tone_judge.rows_of`) to learn both."""
    words_only = str(cache) == "-"     # the baseline: the review judge's own rows, without the held-out speakers
    data = {"ranges": {}} if words_only else pickle.loads(cache.read_bytes())
    r = np.random.default_rng(5)
    X, y = np.zeros((0, 0)), np.zeros(0, int)
    if not words_only:
        X1, y1 = training_rows(data, r, False)
        X2, y2 = training_rows(data, r, True)
        X, y = np.vstack([X1, X2]), np.concatenate([y1, y2])
    if word_rows:
        Xw, yw = pickle.loads(word_rows.read_bytes())
        X, y = (Xw, yw) if words_only else (np.vstack([X, Xw]), np.concatenate([y, yw]))
    print("rows", len(y), {int(t): int((y == t).sum()) for t in TONES}, flush=True)
    model = make_model().fit(X, y)
    scaler, vote = model.steps[0][1], model.steps[1][1]
    assert vote.classes_.tolist() == TONES
    members = [dict(hidden=dict(weights=m.coefs_[0].T.tolist(), bias=m.intercepts_[0].tolist()),
                    output=dict(weights=m.coefs_[1].T.tolist(), bias=m.intercepts_[1].tolist()))
               for m in vote.estimators_]
    out.write_text(json.dumps(dict(tones=TONES, mean=scaler.mean_.tolist(), scale=scaler.scale_.tolist(),
                                   members=members, line=0.02, sure=0.5,
                                   source="Common Voice zh-TW, speakers born in Taiwan (CC0); sentence_judge.py",
                                   speakers=len(data["ranges"]), rows=int(len(y)))))
    print("wrote", out, flush=True)


def word_rows(cache: Path, aligned: Path, out: Path):
    """The review judge's own training rows (`TONE_AUGMENT` as set), to learn words and sentences in one judge —
    without the held-out sentence speakers (the app's judge has them; this one must not, to compare fairly)."""
    import cv_tone_judge as J
    held = held_out(aligned)
    data = pickle.loads(cache.read_bytes())
    ranges = data["ranges"]
    records = [x for x in data["records"] if x["spk"] in ranges and x["spk"] not in held]
    r = np.random.default_rng(5)
    X1, y1, _ = J.rows_of(records, ranges, r, jitter=False)
    X2, y2, _ = J.rows_of(records, ranges, r, jitter=True)
    out.write_bytes(pickle.dumps((np.vstack([X1, X2]), np.concatenate([y1, y2]))))
    print("word rows", len(y1) + len(y2))


def main():
    if sys.argv[1] == "extract":
        extract(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]),
                int(sys.argv[5]) if len(sys.argv) > 5 else 2, int(sys.argv[6]) if len(sys.argv) > 6 else 8)
    elif sys.argv[1] == "export":
        export(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]) if len(sys.argv) > 4 else None)
    elif sys.argv[1] == "held":   # held <cv dir> <aligned.jsonl> <held takes.pkl> [workers]
        held(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]), int(sys.argv[5]) if len(sys.argv) > 5 else 1)
    elif sys.argv[1] == "compare":   # compare <held takes.pkl> <out.json> <judge.json>…
        res = compare(Path(sys.argv[2]), [Path(a) for a in sys.argv[4:]])
        Path(sys.argv[3]).write_text(json.dumps(res, ensure_ascii=False, indent=1))
    elif sys.argv[1] == "word-rows":   # word-rows <cvgate cache.pkl> <aligned.jsonl> <out.pkl>
        word_rows(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]))


if __name__ == "__main__":
    main()
