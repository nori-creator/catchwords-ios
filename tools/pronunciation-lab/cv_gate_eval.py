"""Does the review's pitch check hold on real Taiwanese voices? (`SpeakGate.swift`, `ProsodyScore.swift`; 2026-12-06)

`review_gate_eval.py` measured the line on synthetic voices. Here the same engine (the app's pitch: SwiftF0 + YIN,
`fusion.py`; segmenting, normalising and scoring: `engine.py`) runs on Common Voice zh-TW speakers born in Taiwan
(`cv_prepare.py`, `align_aishell.py`; CC0, the clips stay in the lab and only these totals are kept).

Tokens: the first and the last 1, 2 and 3 syllables of each sentence (one edge of each is the sentence's own silence,
the closest the corpus comes to a word said alone), cut at the aligner's boundaries and put in 0.3 s of silence. 一 and
不 are left out (the reading writes the dictionary tone, speakers say the changed one). Each speaker's range is from
their own speech (`SpeakerRange.fromSpeech`, like the AI voice's).

For each token of a held-out speaker:
- **native**: the token itself — must pass.
- **vocoded**: through the WORLD vocoder with its own pitch — the vocoder's own false alarms (to read the swaps fairly).
- **swap**: one syllable's pitch replaced (WORLD) by another tone as Taiwanese natives say it (the mean contour of that
  tone over every syllable of every speaker, on the speaker's own scale) — a whole tone said as another: must fail.

Bands (always without the held-out speaker): the app's rule ② — up to 24 other speakers' tokens of the same tones, the
same length and the same place in the sentence (`NativeBandRule`) — and one other speaker's token (like the AI voice's
single take today).

    python -I cv_gate_eval.py extract <cv dir> <aligned.jsonl> <cache.pkl> [workers]
    python -I cv_gate_eval.py report <cache.pkl>
    python -I cv_gate_eval.py extract-more <cv dir> <aligned.jsonl> <base cache.pkl> <more.pkl> [workers] [variants]
"""
from __future__ import annotations

import json
import pickle
import sys
from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np
from scipy.io import wavfile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
import improvement as I  # noqa: E402

SR = 16_000
PAD = 0.3
FADE = 0.01
LENGTHS = (1, 2, 3)
ALONE_MAX = 5
SKIP = set("一不")
CONTOUR = 10


def tone_of(pinyin: str) -> int:
    return int(pinyin[-1]) if pinyin[-1].isdigit() else 5


def load(path: Path) -> np.ndarray:
    sr, x = wavfile.read(path)
    assert sr == SR
    return x.astype(np.float32) / 32768.0


def cut(x: np.ndarray, a: float, b: float) -> np.ndarray:
    seg = x[int(a * SR):int(b * SR)].copy()
    f = int(FADE * SR)
    if len(seg) > 2 * f:
        ramp = np.linspace(0, 1, f, dtype=np.float32)
        seg[:f] *= ramp
        seg[-f:] *= ramp[::-1]
    pad = np.zeros(int(PAD * SR), np.float32)
    return np.concatenate([pad, seg, pad])


# MARK: - pass 1: each speaker's range and each tone's contour

def speaker_pass(args):
    spk, utts, cv = args
    pitches = []
    spans = []
    for u in utts:
        x = load(cv / "test" / "wav" / spk / u["utt"])
        fr = I.frames(x)
        track = E.track(fr)
        times = np.array([f.time for f in fr])
        pitches += [p for p in track if p is not None]
        for s in u["syllables"]:
            idx = np.where((times >= s["start"]) & (times < s["end"]))[0]
            vals = [track[k] for k in idx if track[k] is not None]
            if len(vals) >= 5:
                spans.append((tone_of(s["pinyin"]), vals))
    p = sorted(pitches)
    if len(p) < 100:
        return spk, None, []
    rng = E.SpeakerRange.from_speech(E.percentile(p, 0.05), E.percentile(p, 0.95))
    contours = []
    for tone, vals in spans:
        v = np.interp(np.linspace(0, len(vals) - 1, CONTOUR), np.arange(len(vals)), vals)
        contours.append((tone, [rng.level(t) for t in v]))
    return spk, rng, contours


# MARK: - pass 2: tokens

def surface_changed(right, said):
    a, b = E.surface(right), E.surface(said)
    return [i for i in range(len(a)) if a[i] != b[i]]


def swaps(tones: list[int]) -> list[tuple[int, int]]:
    """(syllable, the tone said there): a whole tone said as another, as `engine.wrong_variants` makes them."""
    out = []
    for v in E.wrong_variants(tones):
        ch = surface_changed(tones, v)
        if len(ch) == 1:
            out.append((ch[0], E.surface(v)[ch[0]]))
    return out


class World:
    """One WORLD analysis of a token; each variant is a resynthesis with another pitch on one syllable."""

    def __init__(self, seg):
        import pyworld as pw
        self.pw = pw
        x = seg.astype(np.float64)
        self.f0, self.t = pw.harvest(x, SR, f0_floor=60.0, f0_ceil=500.0, frame_period=5.0)
        self.sp = pw.cheaptrick(x, self.f0, self.t, SR)
        self.ap = pw.d4c(x, self.f0, self.t, SR)

    def take(self, n, rng=None, a=None, b=None, contour=None):
        return self.word(n, rng, [(a, b, contour)] if contour is not None else [])

    def word(self, n, rng, spans, stretch: float = 1.0, even=()):
        """Resynthesis with each (start, end, contour in levels) span's pitch replaced, the whole token slowed by
        `stretch` (a word said alone is slower than a sentence's word). `even`: (start, end) spans whose loudness is
        held level to the end — a rise put on a falling tone's fading voice is otherwise cut off by the syllable
        finder, which ends a syllable where the voice fades (a 3rd tone said carefully gets louder again as it rises)."""
        f0, sp, ap, t = self.f0, self.sp, self.ap, self.t
        if stretch != 1.0:
            idx = np.clip(np.round(np.arange(int(len(f0) * stretch)) / stretch).astype(int), 0, len(f0) - 1)
            f0, sp, ap = f0[idx], sp[idx], ap[idx]
            t = np.arange(len(f0)) * 0.005
        f0 = f0.copy()
        if even:
            sp = sp.copy()
        for a, b in even:
            a, b = a * stretch, b * stretch
            inside = (t >= a) & (t < b) & (f0 > 0)
            if inside.sum() >= 4:
                power = sp[inside].sum(axis=1)
                gain = np.clip(np.median(power) / np.maximum(power, 1e-12), 0.25, 8.0)
                tt = t[inside]
                w = np.clip(np.minimum(tt - a, b - tt) / 0.015, 0, 1)
                sp[inside] *= (1 + w * (gain - 1))[:, None]
        for a, b, contour in spans:
            a, b = a * stretch, b * stretch
            inside = (t >= a) & (t < b) & (f0 > 0)
            if inside.sum() < 4:
                return None
            lv = np.interp(np.linspace(0, len(contour) - 1, inside.sum()), np.arange(len(contour)), contour)
            target = np.log2([E.hertz(rng.semitones_at(v)) for v in lv])
            tt = t[inside]
            w = np.clip(np.minimum(tt - a, b - tt) / 0.015, 0, 1)   # 15 ms ramps (tone_ai_morph.bend)
            old = np.log2(f0[inside])
            f0[inside] = 2 ** (old + w * (target - old))
        y = self.pw.synthesize(np.ascontiguousarray(f0), np.ascontiguousarray(sp), np.ascontiguousarray(ap), SR,
                               frame_period=5.0).astype(np.float32)
        return E.analyze_frames(I.frames(y), n)


# A Japanese speaker's typical near miss of each tone (diagnosis_eval.NEAR, improvement.py's 0 % shapes): a 1st tone
# too low, a 2nd that hardly rises, a 3rd not low, a 4th that falls too little. A listener may or may not take it.
NEAR_MISS = {1: [3.3, 3.3, 3.3, 3.2], 2: [3.0, 3.0, 3.05, 3.1, 3.15], 3: [3.0, 2.7, 2.5, 2.5, 2.7],
             4: [4.6, 4.4, 4.1, 3.8, 3.6]}


def said_alone(said: list[int], r: np.random.Generator):
    """The word said alone and clearly, with a person's own wobble: the whole word a little higher or lower, each
    syllable too, each movement a little bigger or smaller, a slight fall over the word. Returns each syllable's
    contour and a function that says any other shape in that syllable's place with the same wobble (a whole other tone
    keeps its own height: a 1st tone said for a 2nd is high and level)."""
    import synth as S
    word = r.normal(0, 0.25)
    wobble = [(r.uniform(0.75, 1.2), word + r.normal(0, 0.2) - 0.1 * k) for k in range(len(said))]

    def shaped(k, shape):
        shape = np.array(shape, float)
        scale, shift = wobble[k]
        return list(shape.mean() + (shape - shape.mean()) * scale + shift)

    out = [shaped(k, S.neutral_shape(said[k - 1] if k else 1) if t == 5 else S.TONE_SHAPES[t]) for k, t in enumerate(said)]
    return out, shaped


# A Taiwanese 「教科書の」 tone said alone, in levels on the 「あー」 scale (synth.TONE_SHAPES): a learner saying a tone
# clearly (right) or saying a whole other tone (wrong).
def citation(tone: int) -> list[float]:
    import synth as S
    return list(S.TONE_SHAPES[tone])


def dip_rise(r: np.random.Generator) -> list[float]:
    """A 3rd tone said alone and carefully (下がって上がる, 214) in nine equally spaced levels: a start in the middle, the
    lowest point a third to two thirds in, an end that climbs back. The textbook shape with a wide spread, not any one
    recording's — the 全字庫 voices stay a test the judge never heard (`cv_tone_judge.py --cns`)."""
    start, low, at = r.uniform(2.2, 3.2), r.uniform(1.0, 1.8), r.uniform(0.35, 0.6)
    end = r.uniform(max(low + 0.8, 2.4), 4.0)
    return list(np.interp(np.linspace(0, 1, 9), [0, at * 0.5, at, at + (1 - at) * 0.5, 1],
                          [start, (start + low) / 2 - 0.1, low, (low + end) / 2 - 0.15, end]))


def deep_dip(r: np.random.Generator) -> list[float]:
    """A careful 3rd tone as the two 全字庫 voices say it alone (README, 2026-12-07): the low point at 0.6–1.7 on the
    speaker's scale and a level or more under the start, a third to two thirds in; the end anywhere from just over the
    low point (the man: ends under his start) to well over the start (the woman). `dip_rise` also drew shallow dips,
    and the judge then heard the woman's careful 2nd tone — which dips before it rises — as a 3rd."""
    low = r.uniform(0.6, 1.7)
    start = r.uniform(max(2.3, low + 1.0), 3.6)
    at = r.uniform(0.3, 0.65)
    end = min(4.4, low + r.uniform(0.6, 3.2))
    return list(np.interp(np.linspace(0, 1, 9), [0, at * 0.5, at, at + (1 - at) * 0.5, 1],
                          [start, (start + low) / 2 + 0.1, low, (low + end) / 2 - 0.15, end]))


def careful_second(r: np.random.Generator) -> list[float]:
    """A 2nd tone said alone and carefully as those two voices say it: a start in the middle; half the time no dip
    (the man), half the time a dip of 0.3–1.2 that stays over 1.5 (the woman), a fifth to three fifths in; an end
    0.3–1.8 over the start."""
    start = r.uniform(2.1, 3.5)
    dip = r.uniform(0.0, 0.3) if r.random() < 0.5 else r.uniform(0.3, 1.2)
    low = max(1.5, start - dip)
    at = r.uniform(0.2, 0.6)
    end = min(5.0, start + r.uniform(0.3, 1.8))
    return list(np.interp(np.linspace(0, 1, 9), [0, at, at + (1 - at) * 0.5, 1], [start, low, (low + end) / 2 - 0.1, end]))


#: The careful shapes `dip_pass` draws: (the tone said, its shape, how much longer than the recording).
CAREFUL = {
    "dip": [(3, dip_rise, (1.0, 1.6))],
    "deep": [(3, deep_dip, (1.2, 1.8)), (2, careful_second, (1.0, 1.5))],
}


def dip_pass(args):
    """Each word's last syllable said as a careful tone (one of `CAREFUL[kind]`: a 3rd, or a 2nd), the rest as
    `said_alone`: right where the word ends in that tone (`word_right`), a whole other tone where it does not
    (`word_wrong`, with the tone said). No native take: these records only add training rows."""
    spk, utts, cv, rng, seed = args[:5]
    kinds = CAREFUL[args[5] if len(args) > 5 else "dip"]
    r = np.random.default_rng(seed)
    out = []
    for u in utts:
        x = load(cv / "test" / "wav" / spk / u["utt"])
        for pos, window in windows(u["syllables"]):
            if pos == "first" or any(s["char"] in SKIP for s in window):
                continue
            n = len(window)
            tones = [tone_of(s["pinyin"]) for s in window]
            said = E.surface(tones)
            k = n - 1
            if said[k] == 5:
                continue
            a0, b0 = window[0]["start"], window[-1]["end"]
            bounds = [(PAD + s["start"] - a0, PAD + s["end"] - a0) for s in window]
            alone, shaped = said_alone(said, r)
            shapes = list(alone)
            tone, shape, longer = kinds[int(r.integers(len(kinds)))]
            shapes[k] = shaped(k, shape(r))
            stretch = float(r.uniform(*longer))
            take = World(cut(x, a0, b0)).word(n, rng, [(x0, y0, c) for (x0, y0), c in zip(bounds, shapes)], stretch,
                                              even=[bounds[k]])
            if take is None:
                continue
            out.append(dict(spk=spk, utt=u["utt"], n=n, pos=pos, tones=tones, chars="".join(s["char"] for s in window),
                            take=None, at=k, said=tone, stretch=stretch,
                            variants={"word_right" if said[k] == tone else "word_wrong": take}))
    return out


def extract_dip(cv: Path, aligned: Path, base: Path, cache: Path, workers: int, kind: str = "dip"):
    """`dip_pass` over the utterances `base` used, with `base`'s speaker ranges. Saved every 25 speakers."""
    data = pickle.loads(base.read_bytes())
    ranges = data["ranges"]
    used = {r["utt"] for r in data["records"]}
    by = defaultdict(list)
    for line in aligned.open():
        u = json.loads(line)
        if u["utt"] in used and u["spk"] in ranges:
            by[u["spk"]].append(u)
    done = pickle.loads(cache.read_bytes()) if cache.exists() else dict(ranges=ranges, records=[], speakers=[])
    todo = [s for s in sorted(by) if s not in set(done["speakers"])]
    print("speakers to do:", len(todo), "utterances:", sum(len(by[s]) for s in todo), flush=True)
    jobs = [(s, by[s], cv, ranges[s], 5000 + i, kind) for i, s in enumerate(todo)]
    with ProcessPoolExecutor(workers) as ex:
        for i, (s, rs) in enumerate(zip(todo, ex.map(dip_pass, jobs, chunksize=1))):
            done["records"] += rs
            done["speakers"].append(s)
            if i % 25 == 24 or i == len(todo) - 1:
                cache.write_bytes(pickle.dumps(done))
                print(f"  {len(done['speakers'])} speakers, {len(done['records'])} records", flush=True)


def written_pass(args):
    """The word said alone with the syllable natives change (3 + 3's first) said as the dictionary writes it — a clear
    3rd, the learner who does not make the change: (utt, place, length) → (syllable, take). The review's pass line
    leaves these syllables out; a drill on the rule has to tell the change made from the change not made."""
    spk, utts, cv, rng, seed = args
    r = np.random.default_rng(seed)
    out = {}
    for u in utts:
        x = None
        for pos, window in windows(u["syllables"]):
            if any(s["char"] in SKIP for s in window):
                continue
            tones = [tone_of(s["pinyin"]) for s in window]
            said = E.surface(tones)
            changed = [k for k in range(len(tones)) if said[k] != tones[k]]
            if not changed:
                continue
            if x is None:
                x = load(cv / "test" / "wav" / spk / u["utt"])
            n, k = len(window), changed[0]
            a0, b0 = window[0]["start"], window[-1]["end"]
            bounds = [(PAD + s["start"] - a0, PAD + s["end"] - a0) for s in window]
            alone, shaped = said_alone(said, r)
            shapes = list(alone)
            shapes[k] = shaped(k, citation(tones[k]))
            take = World(cut(x, a0, b0)).word(n, rng, [(p, q, c) for (p, q), c in zip(bounds, shapes)],
                                              float(r.uniform(1.0, 1.6)))
            if take is not None:
                out[(u["utt"], pos, n)] = (k, take)
    return out


def extract_written(cv: Path, aligned: Path, base: Path, cache: Path, workers: int):
    """`base` with one more variant on the tokens that have a change: `word_written` (and `written_at`, its syllable).
    Not a training variant (`cv_tone_judge.labelled` does not read it): the folds judge it like the others."""
    data = pickle.loads(base.read_bytes())
    ranges = data["ranges"]
    used = {r["utt"] for r in data["records"]}
    by = defaultdict(list)
    for line in aligned.open():
        u = json.loads(line)
        if u["utt"] in used and u["spk"] in ranges:
            by[u["spk"]].append(u)
    jobs = [(s, by[s], cv, ranges[s], 9000 + i) for i, s in enumerate(sorted(by))]
    made = {}
    with ProcessPoolExecutor(workers) as ex:
        for i, ((s, *_), got) in enumerate(zip(jobs, ex.map(written_pass, jobs, chunksize=1))):
            made.update({(s, *key): v for key, v in got.items()})
            if i % 50 == 49:
                print(f"  {i + 1} speakers, {len(made)} tokens", flush=True)
    n = 0
    for rec in data["records"]:
        got = made.get((rec["spk"], rec["utt"], rec["pos"], rec["n"]))
        if got is not None and rec.get("variants") is not None:
            rec["written_at"], rec["variants"]["word_written"] = got
            n += 1
    cache.write_bytes(pickle.dumps(data))
    print(f"{n} tokens with the change said as written, of {len(data['records'])} records")


def windows(syl):
    """(place, syllables): the first and last 1–3 syllables, and a short sentence whole."""
    out = []
    for n in LENGTHS:
        if len(syl) > n:
            out += [("first", syl[:n]), ("last", syl[-n:])]
    if len(syl) <= ALONE_MAX:
        out.append(("alone", syl))
    return out


def token_pass(args):
    spk, utts, cv, rng, templates, seed = args[:6]
    with_variants = args[6] if len(args) > 6 else True
    r = np.random.default_rng(seed)
    out = []
    for u in utts:
        x = load(cv / "test" / "wav" / spk / u["utt"])
        for pos, window in windows(u["syllables"]):
            if any(s["char"] in SKIP for s in window):
                continue
            n = len(window)
            tones = [tone_of(s["pinyin"]) for s in window]
            a0, b0 = window[0]["start"], window[-1]["end"]
            seg = cut(x, a0, b0)
            rec = dict(spk=spk, utt=u["utt"], n=n, pos=pos, tones=tones, chars="".join(s["char"] for s in window),
                       take=E.analyze_frames(I.frames(seg), n), variants={})
            said = E.surface(tones)
            options = swaps(tones)
            ks = sorted({k for k, _ in options if said[k] != 5}) if with_variants else []
            if ks:
                k = int(ks[r.integers(len(ks))])
                wrong = [t for kk, t in options if kk == k]
                t2 = int(wrong[r.integers(len(wrong))])
                a, b = PAD + window[k]["start"] - a0, PAD + window[k]["end"] - a0
                w = World(seg)
                rec.update(at=k, said=t2)
                bounds = [(PAD + s["start"] - a0, PAD + s["end"] - a0) for s in window]
                alone, shaped = said_alone(said, r)
                stretch = float(r.uniform(1.0, 1.6))

                def word_with(contour_k):
                    shapes = list(alone)
                    if contour_k is not None:
                        shapes[k] = contour_k
                    return w.word(n, rng, [(x, y, c) for (x, y), c in zip(bounds, shapes)], stretch)

                rec["variants"] = {
                    "vocoded": w.take(n),
                    "clear_right": w.take(n, rng, a, b, citation(said[k])),
                    "clear_wrong": w.take(n, rng, a, b, citation(t2)),
                    "native_wrong": w.take(n, rng, a, b, templates[t2]),
                    # the whole word said alone, slower, clearly: right, one tone wrong, one tone a near miss
                    "word_right": word_with(None),
                    "word_wrong": word_with(shaped(k, citation(t2))),
                    "word_near": word_with(shaped(k, NEAR_MISS[said[k]])),
                }
                rec["stretch"] = stretch
            out.append(rec)
    return out


def extract(cv: Path, aligned: Path, cache: Path, workers: int):
    utts = [json.loads(l) for l in aligned.open()]
    by = defaultdict(list)
    for u in utts:
        by[u["spk"]].append(u)
    with ProcessPoolExecutor(workers) as ex:
        first = list(ex.map(speaker_pass, [(s, us, cv) for s, us in by.items()], chunksize=4))
    ranges = {s: rg for s, rg, _ in first if rg is not None}
    pool = defaultdict(list)
    for _, _, cs in first:
        for tone, c in cs:
            pool[tone].append(c)
    templates = {t: list(np.mean(np.array(v), axis=0)) for t, v in pool.items()}
    print("speakers with a range:", len(ranges), "of", len(by))
    print("tone contours (levels):", {t: [round(v, 2) for v in c[::3]] for t, c in sorted(templates.items())},
          {t: len(v) for t, v in sorted(pool.items())}, flush=True)
    jobs = [(s, by[s], cv, ranges[s], templates, i) for i, s in enumerate(sorted(ranges))]
    records = []
    with ProcessPoolExecutor(workers) as ex:
        for i, rs in enumerate(ex.map(token_pass, jobs, chunksize=2)):
            records += rs
            if i % 25 == 0:
                print(f"  {i + 1}/{len(jobs)} speakers, {len(records)} records", flush=True)
    cache.write_bytes(pickle.dumps(dict(ranges=ranges, templates=templates, records=records)))
    print("records:", len(records))


def extract_more(cv: Path, aligned: Path, base: Path, cache: Path, workers: int, with_variants: bool):
    """More tokens of the same speakers (`cv_prepare.py … 100`): the utterances `base` has not used, each speaker's
    range and the tone contours kept from `base` (so the two caches measure alike). Saved every 25 speakers."""
    data = pickle.loads(base.read_bytes())
    ranges, templates = data["ranges"], data["templates"]
    used = {r["utt"] for r in data["records"]}
    by = defaultdict(list)
    for line in aligned.open():
        u = json.loads(line)
        if u["utt"] not in used and u["spk"] in ranges:
            by[u["spk"]].append(u)
    done = pickle.loads(cache.read_bytes()) if cache.exists() else dict(ranges=ranges, templates=templates,
                                                                            records=[], speakers=[])
    todo = [s for s in sorted(by) if s not in set(done["speakers"])]
    print("speakers to do:", len(todo), "utterances:", sum(len(by[s]) for s in todo), flush=True)
    jobs = [(s, by[s], cv, ranges[s], templates, 1000 + i, with_variants) for i, s in enumerate(todo)]
    with ProcessPoolExecutor(workers) as ex:
        for i, (s, rs) in enumerate(zip(todo, ex.map(token_pass, jobs, chunksize=1))):
            done["records"] += rs
            done["speakers"].append(s)
            if i % 25 == 24 or i == len(todo) - 1:
                cache.write_bytes(pickle.dumps(done))
                print(f"  {len(done['speakers'])} speakers, {len(done['records'])} records", flush=True)


# MARK: - report

def pattern(r) -> str:
    return "-".join(map(str, r["tones"]))


def gate_no_recognition(sc: E.Score, tones) -> bool:
    """SpeakGate without recognition: every syllable ≥ 65, except those natives change (3+3)."""
    sur = E.surface(tones)
    return all(x.total >= E.CLOSE for k, x in enumerate(sc.syllables) if sur[k] == tones[k])


def report(cache: Path, limit: int = E.PATTERN_LIMIT, same_place: bool = True, seed: int = 3, verbose=True):
    data = pickle.loads(cache.read_bytes())
    ranges, records = data["ranges"], data["records"]
    natives = [r for r in records if r["kind"] == "native" and r["take"] is not None]
    pool = defaultdict(list)
    for r in natives:
        pool[(r["n"], r["pos"] if same_place else "", pattern(r))].append(r)
    rnd = np.random.default_rng(seed)
    norm = {}

    def nz(r):
        key = id(r)
        if key not in norm:
            norm[key] = E.normalize(r["take"], ranges[r["spk"]])
        return norm[key]

    bands = {}

    def band(r, size):
        key = (r["spk"], r["n"], r["pos"] if same_place else "", pattern(r), size)
        if key not in bands:
            others = [o for o in pool[key[1:4]] if o["spk"] != r["spk"]]
            if size == 1:
                others = [others[rnd.integers(len(others))]] if others else []
            else:
                others = [others[i] for i in rnd.permutation(len(others))[:size]]
            bands[key] = E.make_band([nz(o) for o in others]) if len(others) >= min(size, 2) else None
        return bands[key]

    out = {}
    for size, label in ((limit, f"natives ({limit})"), (1, "one take")):
        rows = defaultdict(lambda: [0, 0, 0, 0, 0])   # judged, gate pass, ≥85 at the changed/each syllable, unjudged
        for r in records:
            if r["take"] is None:
                rows[(r["kind"], r["n"])][4] += 1
                continue
            b = band(r, size)
            if b is None:
                continue
            sc = E.score(nz(r), b)
            if sc is None:
                rows[(r["kind"], r["n"])][4] += 1
                continue
            row = rows[(r["kind"], r["n"])]
            row[0] += 1
            row[1] += gate_no_recognition(sc, r["tones"])
            if r["kind"] == "swap":
                row[2] += sc.syllables[r["at"]].total >= E.GOOD
            else:
                row[2] += all(x.total >= E.GOOD for x in sc.syllables)
        out[label] = {f"{k}/{n}": dict(judged=v[0], gate_pass=round(v[1] / v[0], 4) if v[0] else None,
                                       good=round(v[2] / v[0], 4) if v[0] else None, unjudged=v[4])
                      for (k, n), v in sorted(rows.items())}
        if verbose:
            print(f"\n== band: {label}{' (same place in the sentence)' if same_place else ''}")
            print(" kind/n      judged  gate passes  ≥85 (swap: the swapped syllable)  unjudged")
            for (k, n), v in sorted(rows.items()):
                if v[0]:
                    print(f" {k:8s}{n}   {v[0]:6d}   {100 * v[1] / v[0]:6.1f}%      {100 * v[2] / v[0]:6.1f}%"
                          f"                         {v[4]}")
    return out


def main():
    if sys.argv[1] == "extract-dip":   # extract-dip <cv dir> <aligned.jsonl> <base cache.pkl> <dip.pkl> [workers] [dip|deep]
        extract_dip(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]), Path(sys.argv[5]),
                    int(sys.argv[6]) if len(sys.argv) > 6 else 4, sys.argv[7] if len(sys.argv) > 7 else "dip")
    elif sys.argv[1] == "extract-written":   # extract-written <cv dir> <aligned.jsonl> <base cache.pkl> <out.pkl> [workers]
        extract_written(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]), Path(sys.argv[5]),
                        int(sys.argv[6]) if len(sys.argv) > 6 else 4)
    elif sys.argv[1] == "extract-more":
        extract_more(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]), Path(sys.argv[5]),
                     int(sys.argv[6]) if len(sys.argv) > 6 else 4, len(sys.argv) > 7 and sys.argv[7] == "variants")
    elif sys.argv[1] == "extract":
        extract(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]), int(sys.argv[5]) if len(sys.argv) > 5 else 4)
    else:
        report(Path(sys.argv[2]))


if __name__ == "__main__":
    main()
