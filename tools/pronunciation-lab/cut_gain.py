"""How much does the review's tone judge lose to the app's syllable cuts? And can the word's own spelling cut better?
(2026-12-09)

The judge (`ToneJudge.swift`, `cv_tone_judge.py`) reads each syllable's pitch from the app's cuts (`ProsodyAnalyzer`,
`engine.segment`: voiced stretches, then loudness dips, then the middle of the longest). `word_cuts.py` found those cuts
off by a median 50 ms against a forced aligner on Common Voice zh-TW natives, and the AI ear's tone head lost 3.9 points
to them. The pitch judge was never measured that way. Here, on the same natives' words as the judge's own tests
(`cv_gate_eval.py` tokens: the first and last 1–3 syllables of a sentence and short sentences whole, cut out and put in
0.3 s of silence; CC0, clips and per-clip numbers stay in the lab, only totals are kept):

- **C** the app's cuts.
- **P** the aligner's syllable times (what a perfect cutter would give: an upper bound, not something the app has).
- **V** P trimmed to the voiced frames inside each syllable (the pitch is only read where there is voice anyway).
- **G** cuts that use what the review already knows: the word's spelling. A syllable that starts with a voiceless
  consonant (p t k q c ch, f s x sh h, and mostly b d g j z zh) makes a gap in the voice before it; one that starts with
  m n l r or a vowel usually runs on in the voice, and is found at a loudness dip. A 3rd tone may break inside (creak),
  so a gap inside it is cheap to bridge. The boundaries are placed together (dynamic programming), not one by one.

For each cut a judge is trained on the natives' tokens of four folds of speakers and judges the fifth (natives only — the
variants of the judge's own training were cut the app's way): the share of syllables whose most likely tone is the
one natives say there, and the share under the gate's line (0.05) and far under it (0.001), by tone and by place in the
word. Also the app's judge as it is (trained on C) reading the other cuts: a judge is learned on its own cuts
(`word_cuts.py`: C → V was worse than C → C).

    python -I cut_gain.py extract <cvgate3_w.pkl> <cvtw dir> <cvtw_aligned_all.jsonl> <frames.pkl> [workers]
    python -I cut_gain.py report <cvgate3_w.pkl> <frames.pkl> [out.json]
"""
from __future__ import annotations

import json
import pickle
import sys
from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
from typing import Optional, Sequence

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
import cv_gate_eval as G  # noqa: E402

# MARK: - extract: the frames of every token, the aligner's syllable times and the spelling

def window_of(u, pos, n):
    syl = u["syllables"]
    if pos == "first":
        return syl[:n]
    if pos == "last":
        return syl[-n:]
    return syl


def extract_pass(args):
    spk, items, cv = args
    out = []
    cached = {}
    for key, utt, pos, n, u in items:
        if utt not in cached:
            cached = {utt: G.load(cv / "test" / "wav" / spk / utt)}
        x = cached[utt]
        window = window_of(u, pos, n)
        a0, b0 = window[0]["start"], window[-1]["end"]
        fr = G.I.frames(G.cut(x, a0, b0))
        arr = np.array([[f.time, np.nan if f.f0 is None else f.f0, f.aperiodicity, f.db] for f in fr], np.float32)
        bounds = [(G.PAD + s["start"] - a0, G.PAD + s["end"] - a0) for s in window]
        out.append((key, arr, bounds, [s["pinyin"] for s in window]))
    return out


def extract(cache: Path, cv: Path, aligned: Path, out: Path, workers: int):
    data = pickle.loads(cache.read_bytes())
    al = {}
    for line in aligned.open():
        u = json.loads(line)
        al[u["utt"]] = u
    by = defaultdict(list)
    for i, r in enumerate(data["records"]):
        u = al.get(r["utt"])
        if u is None or r["spk"] not in data["ranges"]:
            continue
        by[r["spk"]].append((i, r["utt"], r.get("pos", "alone"), r["n"], u))
    jobs = [(s, sorted(v, key=lambda t: t[1]), cv) for s, v in sorted(by.items())]
    got = {}
    with ProcessPoolExecutor(workers) as ex:
        for k, rs in enumerate(ex.map(extract_pass, jobs, chunksize=1)):
            for key, arr, bounds, pinyin in rs:
                got[key] = (arr, bounds, pinyin)
            if k % 20 == 0:
                print(f"  {k + 1}/{len(jobs)} speakers, {len(got)} tokens", flush=True)
    out.write_bytes(pickle.dumps(got))
    print("tokens:", len(got))


def frames_of(arr) -> list[E.Frame]:
    return [E.Frame(float(t), None if np.isnan(f) else float(f), float(a), float(d)) for t, f, a, d in arr]


# MARK: - segmenters (all return [(first frame, last frame)] per syllable, like `engine.segment`)

def frame_at(frames, t: float) -> int:
    return int(np.argmin([abs(f.time - t) for f in frames]))


def oracle(frames, bounds):
    def seg(pitch, db, n):
        out = []
        for a, b in bounds:
            i, j = frame_at(frames, a), frame_at(frames, b) - 1
            out.append((i, max(i, j)))
        return out
    return seg


def oracle_voiced(frames, bounds):
    """P cut down to the voiced frames inside each syllable (a syllable with none: no take)."""
    base = oracle(frames, bounds)

    def seg(pitch, db, n):
        out = []
        for a, b in base(pitch, db, n):
            v = [k for k in range(a, b + 1) if pitch[k] is not None]
            if not v:
                return []
            out.append((v[0], v[-1]))
        return out
    return seg


ASPIRATED = ("ch", "c", "p", "t", "k", "q")
FRICATIVE = ("sh", "s", "x", "f", "h")
PLAIN = ("zh", "z", "j", "b", "d", "g")
SONORANT = ("m", "n", "l", "r")


def initial(pinyin: str) -> str:
    p = pinyin.lower().rstrip("012345")
    for i in ("zh", "ch", "sh"):
        if p.startswith(i):
            return i
    if p and p[0] in "bpmfdtnlgkhjqxrzcs":
        return p[0]
    return ""      # a vowel, y or w: no consonant


def expected_gap(pinyin: str) -> float:
    """How sure the voice stops before this syllable (0 = runs on)."""
    i = initial(pinyin)
    if i in ASPIRATED or i in FRICATIVE:
        return 1.0
    if i in PLAIN:
        return 0.7
    if i in SONORANT:
        return 0.15
    return 0.25     # a vowel: often a glottal catch, sometimes a short break


# Costs (in units of one "clearly wrong" boundary). Set on held-out folds' tokens of the first pass, then kept.
GAP_MISS = 1.0          # a boundary where a voiceless consonant should be, not at a gap
GAP_PER_FRAME = 0.05    # a gap left inside a syllable, per frame of silence (a 3rd tone's creak: a quarter)
DIP_GAIN = 0.12         # a boundary at a loudness dip: minus this per dB of depth (up to 8 dB)
SHORT = 6               # a syllable shorter than this many voiced frames
SHORT_COST = 1.5


def guided(pitch: Sequence[Optional[float]], db: Sequence[float], n: int, pinyin: Sequence[str],
           tones: Sequence[int]) -> list[tuple[int, int]]:
    """Cuts that use the word's spelling: place the n - 1 boundaries together where the spelling expects them."""
    parts = [[r.start, r.stop - 1] for r in E.runs(pitch)]
    if n <= 0 or not parts or len(db) != len(pitch):
        return []
    peak = max(db[k] for p in parts for k in range(p[0], p[1] + 1))
    strong = [p for p in parts if not ((p[1] - p[0] + 1 < 6) and max(db[p[0]:p[1] + 1]) < peak - 25)]
    if strong:
        parts = strong
    if n == 1:
        return [(parts[0][0], parts[-1][1])]
    sm = E.smoothed(db)
    voiced = [False] * len(pitch)
    for a, b in parts:
        for k in range(a, b + 1):
            voiced[k] = pitch[k] is not None
    lo, hi = parts[0][0], parts[-1][1]
    # Candidate boundaries: after every stretch without voice (between parts, and the short ones `runs` bridges inside a
    # part; cut = the first voiced frame after it), and voiced frames inside parts (cut there, at a loudness dip or not).
    cands = []          # (frame where the next syllable starts, kind, depth or gap length)
    k = lo
    while k <= hi:
        if voiced[k]:
            k += 1
            continue
        j = k
        while j <= hi and not voiced[j]:
            j += 1
        if j <= hi:
            cands.append((j, "gap", j - k))
        k = j
    for a, b in parts:
        for i in range(a + 3, b - 2):
            if not voiced[i] or not voiced[i - 1]:
                continue
            left = max(sm[max(a, i - 15):i]) if i > a else sm[i]
            right = max(sm[i + 1:min(b, i + 15) + 1]) if i < b else sm[i]
            depth = max(0.0, min(left, right) - sm[i])
            cands.append((i, "in", depth))
    cands.sort()
    if len(cands) < n - 1:
        return E.segment(pitch, db, n)
    gaps = {c: g for c, kind, g in cands if kind == "gap"}
    gap_starts = sorted(gaps)

    def boundary_cost(j, cand):           # boundary before syllable j + 1
        at, kind, v = cand
        want = expected_gap(pinyin[j + 1])
        if kind == "gap":
            return (1 - want) * 0.6
        return want * GAP_MISS - DIP_GAIN * min(v, 8.0) * (1 - 0.5 * want)

    def span_cost(j, start, end):         # syllable j from frame `start` to `end - 1`
        v = sum(1 for k in range(start, end) if voiced[k])
        cost = SHORT_COST if v < SHORT else 0.0
        inner = sum(gaps[g] for g in gap_starts if start < g < end)
        per = GAP_PER_FRAME * (0.25 if tones[j] == 3 else 1.0)
        return cost + per * inner

    m = len(cands)
    INF = float("inf")
    # best[j][c]: cost of syllables 0..j with the boundary after syllable j at candidate c
    best = [[INF] * m for _ in range(n - 1)]
    back = [[-1] * m for _ in range(n - 1)]
    for c in range(m):
        best[0][c] = span_cost(0, lo, cands[c][0]) + boundary_cost(0, cands[c])
    for j in range(1, n - 1):
        for c in range(m):
            here = boundary_cost(j, cands[c])
            for p in range(c):
                if best[j - 1][p] == INF:
                    continue
                v = best[j - 1][p] + span_cost(j, cands[p][0], cands[c][0]) + here
                if v < best[j][c]:
                    best[j][c], back[j][c] = v, p
    total = [best[n - 2][c] + span_cost(n - 1, cands[c][0], hi + 1) if best[n - 2][c] < INF else INF
             for c in range(m)]
    c = int(np.argmin(total))
    if total[c] == INF:
        return E.segment(pitch, db, n)
    cuts = [c]
    for j in range(n - 2, 0, -1):
        c = back[j][c]
        cuts.append(c)
    starts = [lo] + [cands[k][0] for k in reversed(cuts)] + [hi + 1]
    out = []
    for a, b in zip(starts, starts[1:]):
        v = [k for k in range(a, b) if voiced[k]]
        if not v:
            return E.segment(pitch, db, n)
        out.append((v[0], v[-1]))
    return out


def tone_of(p: str) -> int:
    return int(p[-1]) if p[-1].isdigit() else 5


# MARK: - L: a learned boundary (logistic) + the same placement of all boundaries together

KINDS = ("aspirated", "fricative", "plain", "sonorant", "none")


def kind_of(pinyin: str) -> str:
    i = initial(pinyin)
    if i in ASPIRATED:
        return "aspirated"
    if i in FRICATIVE:
        return "fricative"
    if i in PLAIN:
        return "plain"
    if i in SONORANT:
        return "sonorant"
    return "none"


def frame_view(pitch, db):
    """What every candidate frame is judged on: voiced, the smoothed loudness, the voiced region."""
    parts = [[r.start, r.stop - 1] for r in E.runs(pitch)]
    if not parts or len(db) != len(pitch):
        return None
    peak = max(db[k] for p in parts for k in range(p[0], p[1] + 1))
    strong = [p for p in parts if not ((p[1] - p[0] + 1 < 6) and max(db[p[0]:p[1] + 1]) < peak - 25)]
    if strong:
        parts = strong
    voiced = [False] * len(pitch)
    for a, b in parts:
        for k in range(a, b + 1):
            voiced[k] = pitch[k] is not None
    return parts, voiced, E.smoothed(db), max(E.smoothed(db))


def candidates(pitch, db, view):
    """Frames where a syllable may start: the first voiced frame after a stretch without voice, and voiced frames
    inside a part. Features: the stretch without voice before it (frames), the loudness dip there (dB), the pitch jump
    across it (semitones), the loudness against the word's peak, and where it is in the voiced region."""
    parts, voiced, sm, peak = view
    lo, hi = parts[0][0], parts[-1][1]
    out = []
    last_voiced = None
    gap = 0
    for i in range(lo, hi + 1):
        if not voiced[i]:
            gap += 1
            continue
        if i > lo + 2 and i < hi - 2:
            left = max(sm[max(lo, i - 15):i])
            right = max(sm[i + 1:min(hi, i + 15) + 1])
            depth = max(0.0, min(left, right) - sm[i])
            jump = abs(pitch[i] - pitch[last_voiced]) if last_voiced is not None else 0.0
            out.append((i, dict(gap=gap, depth=depth, jump=jump, rel=sm[i] - peak, at=(i - lo) / max(1, hi - lo))))
        last_voiced = i
        gap = 0
    return out


def boundary_x(c, kind):
    g = min(c["gap"], 20) / 10
    d = min(c["depth"], 12) / 6
    j = min(c["jump"], 8) / 4
    base = [g, g * g, float(c["gap"] > 0), d, d * d, j, c["rel"] / 20, c["at"], c["at"] * c["at"]]
    out = [1.0] + base
    for k in KINDS:                         # each kind of consonant weighs the cues its own way
        on = 1.0 if kind == k else 0.0
        out += [on] + [on * v for v in base[:6]]
    return out


def learned_cuts(model, pitch, db, n, pinyin, tones):
    view = frame_view(pitch, db)
    if n <= 0 or view is None:
        return []
    parts, voiced, sm, peak = view
    lo, hi = parts[0][0], parts[-1][1]
    if n == 1:
        return [(lo, hi)]
    cands = candidates(pitch, db, view)
    if len(cands) < n - 1:
        return E.segment(pitch, db, n)
    xs = np.array([[boundary_x(c, kind_of(pinyin[j + 1])) for _, c in cands] for j in range(n - 1)], np.float32)
    z = xs.reshape(-1, xs.shape[-1]) @ model["w"]
    score = z.reshape(n - 1, len(cands))           # log-odds that syllable j + 1 starts here
    vcount = np.cumsum([0] + [1 if voiced[k] else 0 for k in range(lo, hi + 1)])

    def voiced_in(a, b):                            # voiced frames in [a, b)
        return vcount[b - lo] - vcount[a - lo]

    total_v = voiced_in(lo, hi + 1)
    share = model["share"]                           # each syllable's usual share of the voiced frames, by tone

    def prior(j, a, b):
        v = voiced_in(a, b)
        if v < 3:
            return -8.0
        want = total_v * share[tones[j]] / sum(share[t] for t in tones)
        return -model["dur"] * np.log(v / max(want, 1.0)) ** 2

    m = len(cands)
    at = [c[0] for c in cands]
    NEG = -1e9
    best = np.full((n - 1, m), NEG)
    back = np.full((n - 1, m), -1, int)
    for c in range(m):
        best[0, c] = prior(0, lo, at[c]) + score[0, c]
    for j in range(1, n - 1):
        for c in range(m):
            for p in range(c):
                if best[j - 1, p] <= NEG:
                    continue
                v = best[j - 1, p] + prior(j, at[p], at[c]) + score[j, c]
                if v > best[j, c]:
                    best[j, c], back[j, c] = v, p
    total = [best[n - 2, c] + prior(n - 1, at[c], hi + 1) if best[n - 2, c] > NEG else NEG for c in range(m)]
    c = int(np.argmax(total))
    if total[c] <= NEG:
        return E.segment(pitch, db, n)
    picks = [c]
    for j in range(n - 2, 0, -1):
        c = back[j, c]
        picks.append(c)
    starts = [lo] + [at[k] for k in reversed(picks)] + [hi + 1]
    out = []
    for a, b in zip(starts, starts[1:]):
        v = [k for k in range(a, b) if voiced[k]]
        if not v:
            return E.segment(pitch, db, n)
        out.append((v[0], v[-1]))
    return out


def learn_boundaries(examples, dur: float = 1.0):
    """examples: (pitch, db, n, pinyin, tones, true starts in frames). Logistic regression: does syllable j + 1 start at
    this candidate (the first voiced frame at or after the aligner's boundary, ±1 frame)?"""
    from sklearn.linear_model import LogisticRegression
    X, y = [], []
    lengths = defaultdict(list)
    for pitch, db, n, pinyin, tones, starts in examples:
        view = frame_view(pitch, db)
        if view is None or n < 2:
            continue
        parts, voiced, sm, peak = view
        cands = candidates(pitch, db, view)
        lo, hi = parts[0][0], parts[-1][1]
        targets = []
        for s in starts[1:]:
            t = next((k for k in range(max(lo, s), hi + 1) if voiced[k]), None)
            targets.append(t)
        for j in range(n - 1):
            if targets[j] is None:
                continue
            kind = kind_of(pinyin[j + 1])
            for i, c in cands:
                X.append(boundary_x(c, kind))
                y.append(1 if abs(i - targets[j]) <= 1 else 0)
        edges = [lo] + [t for t in targets if t is not None] + [hi + 1]
        if len(edges) == n + 1:
            v = [sum(1 for k in range(a, b) if voiced[k]) for a, b in zip(edges, edges[1:])]
            tot = sum(v)
            if tot > 0:
                for t, vv in zip(tones, v):
                    lengths[t].append(vv / tot * n)
    lr = LogisticRegression(C=1.0, max_iter=2000, fit_intercept=False)
    lr.fit(np.array(X, np.float32), np.array(y))
    share = {t: float(np.median(lengths[t])) if lengths[t] else 1.0 for t in (1, 2, 3, 4, 5)}
    return dict(w=lr.coef_[0].astype(np.float32), share=share, dur=dur)


def takes(rec, item):
    arr, bounds, pinyin = item
    frames = frames_of(arr)
    n = rec["n"]
    tones = [tone_of(p) for p in pinyin]
    return {
        "C": E.analyze_frames(frames, n),
        "P": E.analyze_frames(frames, n, segmenter=oracle(frames, bounds)),
        "V": E.analyze_frames(frames, n, segmenter=oracle_voiced(frames, bounds)),
        "G": E.analyze_frames(frames, n, segmenter=lambda p, d, k: guided(p, d, k, pinyin, tones)),
    }


def takes_pass(args):
    recs, items = args
    return [takes(r, it) for r, it in zip(recs, items)]


def learned_pass(args):
    """One fold: learn the boundaries on the other folds' speakers, cut this fold's tokens with them."""
    train, test = args
    examples = []
    for n, (arr, bounds, pinyin) in train:
        if n < 2:
            continue
        frames = frames_of(arr)
        examples.append((E.track(frames), [f.db for f in frames], n, pinyin, [tone_of(p) for p in pinyin],
                         [frame_at(frames, a) for a, _ in bounds]))
    model = learn_boundaries(examples)
    out = []
    for key, n, (arr, bounds, pinyin) in test:
        frames = frames_of(arr)
        tones = [tone_of(p) for p in pinyin]
        out.append((key, E.analyze_frames(frames, n, segmenter=lambda p, d, k: learned_cuts(model, p, d, k, pinyin,
                                                                                               tones))))
    return out, model


# MARK: - report

def boundary_error(take, bounds, onset_pad: float = 0.0) -> list[float]:
    """|cut − aligner| at each inner boundary, in seconds (the cut's boundary: the middle of the gap between them)."""
    out = []
    for (s, t), (a, b) in zip(zip(take.syllables, take.syllables[1:]), zip(bounds, bounds[1:])):
        cut = (s.end + t.start) / 2
        out.append(abs(cut - a[1]))
    return out


def report(cache: Path, frames_path: Path, out: Optional[Path], workers: int = 4):
    import cv_tone_judge as J
    data = pickle.loads(cache.read_bytes())
    ranges, records = data["ranges"], data["records"]
    got = pickle.loads(frames_path.read_bytes())
    keys = sorted(got)
    recs = [records[k] for k in keys]
    items = [got[k] for k in keys]
    chunk = 400
    jobs = [(recs[i:i + chunk], items[i:i + chunk]) for i in range(0, len(keys), chunk)]
    all_takes = []
    with ProcessPoolExecutor(workers) as ex:
        for rs in ex.map(takes_pass, jobs):
            all_takes += rs
    spk_all = np.array([r["spk"] for r in recs])
    fold = J.folds(spk_all)
    ljobs = []
    for f in range(5):
        train = [(recs[i]["n"], items[i]) for i in range(len(keys)) if fold[recs[i]["spk"]] != f]
        test = [(i, recs[i]["n"], items[i]) for i in range(len(keys)) if fold[recs[i]["spk"]] == f]
        ljobs.append((train, test))
    models = []
    with ProcessPoolExecutor(min(workers, 5)) as ex:
        for rs, model in ex.map(learned_pass, ljobs):
            models.append(model)
            for i, take in rs:
                all_takes[i]["L"] = take
    print("learned boundary weights (fold 0):", np.round(models[0]["w"], 2).tolist(), models[0]["share"])
    cuts = ["C", "P", "V", "G", "L"]
    # the app's own cut agrees with the cache (same frames, same code)
    same = np.mean([(t["C"] is None) == (r["take"] is None) for t, r in zip(all_takes, recs)])
    print(f"C agrees with the cache's take (present/absent): {100 * same:.1f}%")
    result = {"tokens": len(keys)}
    print("\n切り方ごとの取れた語・境目のずれ（2〜3 音節の語）")
    for c in cuts:
        ok = np.mean([t[c] is not None for t in all_takes])
        err = [e for t, it in zip(all_takes, items) if t[c] is not None and len(it[1]) > 1
               for e in boundary_error(t[c], it[1])]
        err = np.array(err)
        result[f"{c}_taken"] = float(ok)
        if len(err):
            result[f"{c}_boundary"] = dict(within20=float(np.mean(err <= 0.02)), within40=float(np.mean(err <= 0.04)),
                                           median_ms=float(np.median(err) * 1000))
            print(f"  {c}: taken {100 * ok:5.1f}%  boundary ≤20 ms {100 * np.mean(err <= 0.02):5.1f}%  "
                  f"≤40 ms {100 * np.mean(err <= 0.04):5.1f}%  median {1000 * np.median(err):4.0f} ms")
    # only tokens every cut could take, so the judged syllables are the same
    common = [i for i, t in enumerate(all_takes) if all(t[c] is not None for c in cuts)]
    print(f"\ntokens every cut took: {len(common)} of {len(keys)}")

    def rows(c, idx):
        X, y, s, meta = [], [], [], []
        for i in idx:
            r = recs[i]
            nz = E.normalize(all_takes[i][c], ranges[r["spk"]])
            said = E.surface(r["tones"])
            for k in range(r["n"]):
                X.append(J.features(nz, r["tones"], k, r.get("pos", "alone")))
                y.append(said[k])
                meta.append((r["n"], k, r.get("pos", "alone"), r["tones"][k], said[k], i))
        return np.array(X, np.float32), np.array(y), meta

    res = {}
    rng = np.random.default_rng(5)
    for train_cut, judge_cut in [("C", "C"), ("P", "P"), ("V", "V"), ("G", "G"), ("L", "L"), ("C", "V"),
                                 ("C", "L")]:
        stats = defaultdict(list)
        for f in range(5):
            tr = [i for i in common if fold[recs[i]["spk"]] != f]
            te = [i for i in common if fold[recs[i]["spk"]] == f]
            Xtr, ytr, _ = rows(train_cut, tr)
            model = J.make_model().fit(Xtr, ytr)
            Xte, yte, meta = rows(judge_cut, te)
            p = model.predict_proba(Xte)
            col = {t: j for j, t in enumerate(model.classes_.tolist())}
            right = np.array([p[j, col[t]] if t in col else 0.0 for j, t in enumerate(yte)])
            top = model.classes_[p.argmax(1)] == yte
            for (n, k, pos, written, said, i), ok, pr in zip(meta, top, right):
                if n > 1 and written == 3 and said == 2:
                    continue    # 3 + 3's first: the gate does not judge it
                for key in ("all", f"tone{said}", f"n{n}", f"{pos}{n}"):
                    stats[key].append((ok, pr))
        name = f"{train_cut}→{judge_cut}"
        res[name] = {}
        print(f"\n{name}")
        for key in ["all", "tone1", "tone2", "tone3", "tone4", "tone5", "n1", "n2", "n3"]:
            v = stats.get(key)
            if not v:
                continue
            ok = np.array([a for a, _ in v])
            pr = np.array([b for _, b in v])
            res[name][key] = dict(n=len(v), top=float(ok.mean()), under05=float(np.mean(pr < 0.05)),
                                  under001=float(np.mean(pr < 0.001)))
            print(f"  {key:6s} ({len(v):5d}): 一番が正しい {100 * ok.mean():5.1f}%  "
                  f"線0.05未満 {100 * np.mean(pr < 0.05):5.1f}%  0.001未満 {100 * np.mean(pr < 0.001):5.1f}%")
    result["judges"] = res
    if out:
        out.write_text(json.dumps(result, ensure_ascii=False, indent=1) + "\n")


if __name__ == "__main__":
    if sys.argv[1] == "extract":
        extract(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]), Path(sys.argv[5]),
                int(sys.argv[6]) if len(sys.argv) > 6 else 4)
    elif sys.argv[1] == "report":
        report(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]) if len(sys.argv) > 4 else None)
