"""Tones inside a read sentence: can the app's tone judge check every syllable of a sentence? (2026-12-07, a lab step)

The judge (`ToneJudge.json`) learned from 1–3 syllable stretches cut out of Taiwanese speakers' sentences, each cut by
the app's own syllable cutting (`cv_gate_eval.windows`). A sentence score needs every syllable of the sentence. Three
ways the app could get there, compared on the held-out natives of `sentence_score.py` (speakers the judge's lines and
the sentence ranges never used; the judge itself was trained on Common Voice speakers too, so a few may overlap):

- windows: the sentence in stretches of three syllables at the aligner's times, each cut again by the app (what the
  judge learned from; on a learner's sentence the stretch edges would come from the recognizer's timing);
- windows ±60 ms: the same with every stretch edge moved by about 60 ms (a recognizer's timing is not exact);
- app: the whole sentence cut by the app into its syllables, then grouped by three (no recognizer at all).

On each version of the sentence (the natural recording, through the vocoder, and `sentence_score`'s changes): the share
of syllables whose said tone has a chance ≥ 0.05 (the review gate's line) and the share the judge names right. A slow
or even reading should not make tones look wrong; a flat one should.

`errors`: the same held-out sentences with 1, 2 or 3 syllables said in another tone (the textbook shape of a whole
other tone, `synth.TONE_SHAPES`) or as a Japanese speaker's near miss of the right tone (`cv_gate_eval.NEAR_MISS`),
made with WORLD in the speaker's own range; each stretch of three is cut from the new recording and judged like the
words the judge learned from. Per line: how many changed syllables are stopped, how many untouched syllables of the
same sentences are stopped anyway, and how often a whole native sentence (only through the vocoder) has one stopped.

    python -I sentence_tones.py <sentence_score cache dir> [ToneJudge.json]
    python -I sentence_tones.py errors <cv dir> <aligned.jsonl> <sentence_score cache dir> [workers] [judge.json]
"""
from __future__ import annotations

import pickle
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
from citation_eval import APP_JUDGE, AppJudge  # noqa: E402
from cv_gate_eval import SKIP, tone_of  # noqa: E402
from cv_tone_judge import features  # noqa: E402

GATE = 0.05
STRETCH = 3
VERSIONS = ["natural", "vocoded", "slow@1.5", "even@1.0", "pauses@0.35", "rise@6.0", "flat@0.75", "flat@0.5", "flat@0.3"]


def take_of(track: list, db: list, a: int, b: int, n: int, segment=True) -> E.ProsodyTake | None:
    """`engine.analyze_frames` on frames a…b (already tracked): the app's cutting into n syllables."""
    pitch, loud = track[a:b + 1], db[a:b + 1]
    if not any(p is not None for p in pitch):
        return None
    segs = E.segment(pitch, loud, n)
    if len(segs) != n:
        return None
    segs = E.trim_echo(segs, loud)
    sm = E.smoothed(loud)
    peak = max(sm)
    relative = [v - peak for v in sm]
    out = []
    for x, y in segs:
        p = E.resample(pitch, x, y)
        l = E.resample(relative, x, y)
        if p is None or l is None:
            return None
        mean = sum(sm[k] - peak for k in range(x, y + 1)) / (y - x + 1)
        out.append(E.SyllableProsody(p, l, (y - x + 1) * E.FRAME_SECONDS, mean, x * E.FRAME_SECONDS, y * E.FRAME_SECONDS))
    voiced = sorted(v for v in pitch if v is not None)
    return E.ProsodyTake(out, [E.percentile(voiced, 0.05), E.percentile(voiced, 0.5), E.percentile(voiced, 0.95)])


def stretches(n: int) -> list[tuple[int, int]]:
    """Syllable index ranges of three (the last one 1–3), e.g. 8 → (0,3) (3,6) (6,8)."""
    return [(i, min(n, i + STRETCH)) for i in range(0, n, STRETCH)]


def judged(judge: AppJudge, take: E.ProsodyTake, rng: E.SpeakerRange, tones: list[int]):
    norm = E.normalize(take, rng)
    said = E.surface(tones)
    for k in range(len(norm)):
        if said[k] == 5:
            continue
        c = judge.chances(features(norm, tones, k))
        yield said[k], c


def score(judge: AppJudge, s: dict, rng: E.SpeakerRange, how: str, r: np.random.Generator):
    raw, syl = s["raw"], s["syl"]
    t = raw["times"].astype(float)
    track = [None if np.isnan(p) else float(p) for p in raw["track"]]
    db = [float(d) for d in raw["db"]]
    tones = [tone_of(x["pinyin"]) for x in syl]
    out = []
    if how == "app":
        whole = take_of(track, db, 0, len(track) - 1, len(syl))
        if whole is None:
            return None
        for i, j in stretches(len(syl)):
            if any(x["char"] in SKIP for x in syl[i:j]):
                continue
            part = E.ProsodyTake(whole.syllables[i:j], whole.pitch_percentiles)
            out += list(judged(judge, part, rng, tones[i:j]))
        return out
    for i, j in stretches(len(syl)):
        if any(x["char"] in SKIP for x in syl[i:j]):
            continue
        a, b = syl[i]["start"], syl[j - 1]["end"]
        if how == "windows60":
            a, b = a + r.normal(0, 0.06), b + r.normal(0, 0.06)
        fa, fb = int(np.searchsorted(t, a)), int(np.searchsorted(t, b)) - 1
        if fb - fa < 4 * (j - i):
            continue
        take = take_of(track, db, max(0, fa), min(len(t) - 1, fb), j - i)
        if take is None:
            out.append(None)      # the app could not cut this stretch
            continue
        out += list(judged(judge, take, rng, tones[i:j]))
    return out


# MARK: - wrong tones inside a sentence

LINES = (0.02, 0.05, 0.1, 0.2)


def held_sentences(aligned: Path, n_held: int = 60, per: int = 6) -> dict[str, list[dict]]:
    """`sentence_score.run`'s held-out speakers and sentences (same seed)."""
    import json
    groups = defaultdict(list)
    for line in aligned.open():
        u = json.loads(line)
        if len(u["syllables"]) >= 6:
            groups[u["spk"]].append(u)
    speakers = sorted(s for s in groups if len(groups[s]) >= 4)
    np.random.default_rng(23).shuffle(speakers)
    return {s: groups[s][:per] for s in speakers[:n_held]}


def error_pass(args):
    spk, utts, cv, judge_path = args
    import improvement as I
    import synth as S
    from cv_gate_eval import NEAR_MISS, cut, load
    from sentence_score import STEP, Sentence
    judge = AppJudge(judge_path)
    r = np.random.default_rng(abs(hash(spk)) % (2 ** 32))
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
        return spk, []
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
            f0 = w.f0.copy()
            for k, kind, t2 in plan:
                a, b = int(syl[k]["start"] / STEP), int(syl[k]["end"] / STEP)
                inside = np.where(f0[a:b] > 0)[0] + a
                if len(inside) < 4:
                    continue
                shape = S.TONE_SHAPES[t2] if kind == "wrong" else NEAR_MISS[t2]
                lv = np.interp(np.linspace(0, len(shape) - 1, len(inside)), np.arange(len(shape)), shape)
                target = np.log2([E.hertz(rng.semitones_at(v)) for v in lv])
                ramp = np.clip(np.minimum(inside - inside[0], inside[-1] - inside) / 3, 0, 1)
                f0[inside] = 2 ** (np.log2(f0[inside]) + ramp * (target - np.log2(f0[inside])))
            y = w.pw.synthesize(np.ascontiguousarray(f0), w.sp, w.ap, 16_000, frame_period=5.0).astype(np.float32)
            changed = {k: (kind, t2) for k, kind, t2 in plan}
            rows = []
            for i, j in stretches(len(syl)):
                if any(t["char"] in SKIP for t in syl[i:j]):
                    continue
                take = E.analyze_frames(I.frames(cut(y, syl[i]["start"], syl[j - 1]["end"])), j - i)
                if take is None:
                    continue
                norm = E.normalize(take, rng)
                for k in range(i, j):
                    if said[k] == 5:
                        continue
                    c = judge.chances(features(norm, tones[i:j], k - i))
                    kind, t2 = changed.get(k, ("none", said[k]))
                    rows.append(dict(kind=kind, right=said[k], said=t2, p=c[said[k]], p_said=c[t2],
                                     named=max(c, key=c.get)))
            out.append(dict(version=name, rows=rows))
    return spk, out


def errors(cv: Path, aligned: Path, cache: Path, workers: int, judge_path: Path):
    from concurrent.futures import ProcessPoolExecutor
    path = cache / "tone_errors.pkl"
    done = pickle.loads(path.read_bytes()) if path.exists() else {}
    jobs = [(s, u, cv, judge_path) for s, u in held_sentences(aligned).items() if s not in done]
    print(f"errors: {len(done)} done, {len(jobs)} to go", flush=True)
    with ProcessPoolExecutor(workers) as ex:
        for n, (spk, rows) in enumerate(ex.map(error_pass, jobs), 1):
            done[spk] = rows
            if n % 5 == 0 or n == len(jobs):
                path.write_bytes(pickle.dumps(done))
                print(f"  errors {n}/{len(jobs)}", flush=True)
    error_report(done)


def error_report(done: dict) -> dict:
    sents = [s for rows in done.values() for s in rows]
    print(f"\nspeakers {len(done)}, sentence versions {len(sents)}")
    out = {}
    print("line   wrong-stopped  near-stopped  untouched-stopped(in changed)  native-sentence-with-a-stop  "
          "sentence-caught: wrong1/2/3  near1/2/3")
    for line in LINES:
        def share(kind, versions=None):
            v = [r["p"] < line for s in sents if versions is None or s["version"] in versions for r in s["rows"]
                 if r["kind"] == kind]
            return float(np.mean(v)) if v else float("nan"), len(v)

        wrong, nw = share("wrong")
        near, nn = share("near")
        clean, nc = share("none", {f"{k}{n}" for k in ("wrong", "near") for n in (1, 2, 3)})
        native = [any(r["p"] < line for r in s["rows"]) for s in sents if s["version"] == "vocoded"]
        caught = {v: float(np.mean([any(r["p"] < line for r in s["rows"]) for s in sents if s["version"] == v]))
                  for v in ("wrong1", "wrong2", "wrong3", "near1", "near2", "near3")}
        out[str(line)] = dict(wrong_stopped=wrong, near_stopped=near, untouched_stopped=clean,
                              native_sentence_flagged=float(np.mean(native)), caught=caught, n=dict(wrong=nw, near=nn))
        print(f"{line:<6} {100 * wrong:8.1f} ({nw})  {100 * near:7.1f} ({nn})  {100 * clean:12.1f} ({nc})"
              f"  {100 * np.mean(native):20.1f}       "
              + "  ".join(f"{100 * caught[v]:4.0f}" for v in ("wrong1", "wrong2", "wrong3"))
              + "   " + "  ".join(f"{100 * caught[v]:4.0f}" for v in ("near1", "near2", "near3")))
    # the sentence as a whole: mean chance of the said tones, natives vs changed (how far apart)
    print("\nmean chance of the right tone per sentence (median) and share of native sentences under each version's median")
    natives = np.array([np.mean([r["p"] for r in s["rows"]]) for s in sents if s["version"] == "vocoded" and s["rows"]])
    for v in ("vocoded", "wrong1", "wrong2", "wrong3", "near1", "near2", "near3"):
        m = np.array([np.mean([r["p"] for r in s["rows"]]) for s in sents if s["version"] == v and s["rows"]])
        if len(m):
            print(f"  {v:8s} median {np.median(m):.3f}   natives under it {100 * np.mean(natives < np.median(m)):5.1f}%")
            out.setdefault("sentence_mean", {})[v] = float(np.median(m))
    return out


def main():
    if sys.argv[1] == "errors":
        cv, aligned, cache = Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4])
        workers = int(sys.argv[5]) if len(sys.argv) > 5 else 3
        errors(cv, aligned, cache, workers, Path(sys.argv[6]) if len(sys.argv) > 6 else APP_JUDGE)
        return
    cache = Path(sys.argv[1])
    judge = AppJudge(Path(sys.argv[2]) if len(sys.argv) > 2 else APP_JUDGE)
    held = pickle.loads((cache / "held.pkl").read_bytes())
    r = np.random.default_rng(41)
    res = defaultdict(lambda: dict(syl=0, gate=0, right=0, cut_fail=0, sents=0, all_ok=0, sent_fail=0))
    for spk, rows in held.items():
        voiced = sorted(float(p) for row in rows for p in row["natural"]["raw"]["track"] if not np.isnan(p))
        if len(voiced) < 100:
            continue
        rng = E.SpeakerRange.from_speech(E.percentile(voiced, 0.05), E.percentile(voiced, 0.95))
        for row in rows:
            for version in VERSIONS:
                if version not in row:
                    continue
                for how in ("windows", "windows60", "app"):
                    got = score(judge, row[version], rng, how, r)
                    cell = res[(version, how)]
                    cell["sents"] += 1
                    if got is None:
                        cell["sent_fail"] += 1
                        continue
                    ok = True
                    for g in got:
                        if g is None:
                            cell["cut_fail"] += 1
                            continue
                        said, c = g
                        cell["syl"] += 1
                        passed = c[said] >= GATE
                        cell["gate"] += passed
                        cell["right"] += max(c, key=c.get) == said
                        ok &= passed
                    cell["all_ok"] += ok
    print(f"held-out speakers {len(held)}; syllables judged (tones 1–4 as said), share ≥ {GATE} (gate), named right, "
          "sentences with every syllable through the gate, sentences or stretches the app could not cut")
    print("version".ljust(14) + "how".ljust(11) + "syllables   gate%  right%  all-ok%  no-cut%")
    for version in VERSIONS:
        for how in ("windows", "windows60", "app"):
            c = res.get((version, how))
            if not c or not c["syl"]:
                continue
            judged_sents = c["sents"] - c["sent_fail"]
            print(version.ljust(14) + how.ljust(11) + f"{c['syl']:9d}  {100 * c['gate'] / c['syl']:6.1f}  "
                  f"{100 * c['right'] / c['syl']:6.1f}  {100 * c['all_ok'] / max(1, judged_sents):7.1f}  "
                  f"{100 * (c['sent_fail'] + c['cut_fail']) / max(1, c['sents']):7.1f}")


if __name__ == "__main__":
    main()
