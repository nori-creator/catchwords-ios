"""Can the app hear, from a read sentence's timing and pitch, that it is not yet a native's? (2026-12-07, a lab step)

The owner's final goal is a native's rhythm and pronunciation in sentences and conversation, scored first for being
understood and then for how close to a native it is. Before a sentence score goes into the app, each of its measures
has to pass two checks on real Taiwanese voices:

1. a native is not told to fix what is fine — the share of held-out natives (speakers the ranges never saw) that a
   measure flags is its false alarm;
2. a learner-like change is caught, and a bigger change is caught more often (so getting better shows).

There are no learner sentences with native ratings in the lab yet (the owner's and his Taiwanese helper's readings of
the 20 lab sentences come later), so the learner side is made from the held-out natives' own sentences, changed with
the WORLD vocoder in the ways learners' read Mandarin is described (only the one thing changes each time):

- slow: the whole sentence said slower (×1.25, ×1.5, ×1.8 the time) — learners read slower (articulation rate is the
  strongest fluency cue in L2 Mandarin read speech, GWU study on Korean learners);
- even: every syllable pulled toward the same length by a third, two thirds, all the way — the neutral-tone particle
  as long as a full syllable and no lengthening at the end (Japanese learners vary 3rd/4th-tone syllable length less
  than natives, Sun et al. Interspeech 2016; Danish learners lag on final lengthening, Sloos et al.);
- pauses: a pause of 0.2, 0.35, 0.5 s after every word (jieba's cut) — learners pause more inside a sentence;
- flat: the pitch squeezed toward the speaker's middle (×0.75, ×0.5, ×0.3 of its distance);
- rise: the last syllable's pitch bent up by 3, 6, 9 semitones at its end (a question rise on 嗎 sentences, which
  Taiwanese do not make, `sentence_norms.py`).

Every change is resynthesized, and so is the unchanged sentence ("vocoded"), so the vocoder's own effect is in the
false alarm. Syllable times move with the change (they come from the alignment, mapped through the change), so this
measures the measures, not the alignment of a learner's sentence (that is its own step).

Measures (`sentence_norms.per_sentence`) plus two for the end of the sentence: end_height (the last syllable's pitch
against the middle of the others, semitones) and end_move (the last syllable's end against its start, semitones;
its range depends on the last tone, so it is compared with natives' sentences ending in the same tone).

Each measure is one-sided where a learner goes one way (rate low, pauses high, nPVI/VarcoV low, particle high,
range low, end_height/end_move high) at the natives' 5th/95th percentile of the speakers the ranges are built from.

Writes the totals only (rates and percentiles) to `sentence_score.json`; never a clip or a per-sentence row.

    python -I sentence_score.py <cv dir> <aligned.jsonl> <cache dir> [workers] [range speakers] [held-out speakers] [sentences each]
"""
from __future__ import annotations

import json
import os
import pickle
import sys
from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sentence_norms as N  # noqa: E402
from cv_gate_eval import load, tone_of  # noqa: E402

SR = 16_000
FP = 5.0                 # WORLD frame period, ms
STEP = FP / 1000
CHANGES = {
    "slow": (1.25, 1.5, 1.8),
    "even": (0.33, 0.67, 1.0),
    "pauses": (0.2, 0.35, 0.5),
    "flat": (0.75, 0.5, 0.3),
    "rise": (3.0, 6.0, 9.0),
}
# measure: (direction a learner goes, percentile of the natives it is compared with)
TESTS = {
    "rate": ("low", 5), "pauses_per_syl": ("high", 95), "npvi": ("low", 5), "varco": ("low", 5),
    "particle": ("high", 95), "range": ("low", 5), "end_height": ("high", 95), "end_move": ("high", 95),
}
ELEMENTS = {   # what the app would show
    "speed": ["rate"], "pauses": ["pauses_per_syl"], "rhythm": ["npvi", "varco", "particle"],
    "intonation": ["range", "end_height", "end_move"],
}


# MARK: - measuring

def measure(x: np.ndarray, syl: list[dict]) -> dict:
    """`sentence_norms.sentence` plus the pitch at the start and end of the last syllable. Keeps the measured frames
    (`raw`) so the jitter step can measure the same recording again with other syllable times."""
    fr = N.I.frames(x)
    track = N.E.track(fr)
    raw = dict(times=np.array([f.time for f in fr], np.float32), db=np.array([f.db for f in fr], np.float32),
               track=np.array([np.nan if p is None else p for p in track], np.float32))
    s = measure_raw(raw, syl)
    s["raw"], s["syl"] = raw, syl
    return s


def measure_raw(raw: dict, syl: list[dict]) -> dict:
    times = raw["times"].astype(float)
    track = [None if np.isnan(p) else float(p) for p in raw["track"]]
    s = N.sentence_arrays(times, raw["db"].astype(float), track, syl)
    last = syl[-1]
    idx = [k for k in np.where((times >= last["start"]) & (times < last["end"]))[0] if track[k] is not None]
    if len(idx) >= 6:
        third = max(2, len(idx) // 3)
        s["last_start"] = float(np.median([track[k] for k in idx[:third]]))
        s["last_end"] = float(np.median([track[k] for k in idx[-third:]]))
    return s


def jittered(syl: list[dict], sigma: float, rng: np.random.Generator) -> list[dict]:
    """The syllable times an aligner that is off by about `sigma` seconds would give (every edge moves on its own,
    in order, no syllable shorter than 30 ms)."""
    edges = np.array([syl[0]["start"]] + [s["end"] for s in syl], float)
    moved = edges + rng.normal(0, sigma, len(edges))
    for k in range(1, len(moved)):
        moved[k] = max(moved[k], moved[k - 1] + 0.03)
    return [dict(s, start=float(moved[i]), end=float(moved[i + 1])) for i, s in enumerate(syl)]


def measures(s: dict, ref: float) -> dict:
    out = N.per_sentence(s, ref)
    rows = s["rows"]
    pitched = [r["pitch"] for r in rows[:-1] if r["pitch"] is not None]
    if rows[-1]["pitch"] is not None and len(pitched) >= 3:
        out["end_height"] = float(rows[-1]["pitch"] - np.median(pitched))
    if "last_start" in s:
        out["end_move"] = float(s["last_end"] - s["last_start"])
        out["last_tone"] = rows[-1]["tone"]
    return out


# MARK: - changing a sentence with WORLD

class Sentence:
    def __init__(self, x: np.ndarray, syl: list[dict]):
        import pyworld as pw
        self.pw = pw
        self.syl = syl
        xd = x.astype(np.float64)
        self.f0, self.t = pw.harvest(xd, SR, f0_floor=60.0, f0_ceil=500.0, frame_period=FP)
        self.sp = pw.cheaptrick(xd, self.f0, self.t, SR)
        self.ap = pw.d4c(xd, self.f0, self.t, SR)
        voiced = self.f0[self.f0 > 0]
        self.mid = float(np.median(voiced)) if len(voiced) else 150.0

    def edges(self) -> list[int]:
        """Frame edges: start of the first syllable, each syllable's end."""
        n = len(self.f0)
        return [min(n, int(round(self.syl[0]["start"] / STEP)))] + [min(n, int(round(s["end"] / STEP))) for s in self.syl]

    def render(self, kind: str | None, size: float, cut: list[int] | None = None) -> tuple[np.ndarray, list[dict]]:
        f0, sp, ap = self.f0.copy(), self.sp, self.ap
        e = self.edges()
        n = len(f0)
        # new length of each piece: before, each syllable, after
        pieces = [(0, e[0])] + [(e[i], e[i + 1]) for i in range(len(self.syl))] + [(e[-1], n)]
        lengths = [b - a for a, b in pieces]
        if kind == "slow":
            lengths = [int(round(L * size)) if 0 < i < len(pieces) - 1 else L for i, L in enumerate(lengths)]
        elif kind == "even":
            inner = lengths[1:-1]
            mean = float(np.mean(inner))
            lengths = [lengths[0]] + [max(2, int(round(L + size * (mean - L)))) for L in inner] + [lengths[-1]]
        if kind == "flat":
            v = f0 > 0
            f0[v] = self.mid * (f0[v] / self.mid) ** size
        if kind == "rise":
            a, b = e[-2], e[-1]
            if b - a >= 4:
                w = np.linspace(0, 1, b - a) ** 1.5
                seg = f0[a:b]
                seg[seg > 0] *= 2 ** (size * w[seg > 0] / 12)
        # gaps (pause frames) after syllables
        gaps = {}
        if kind == "pauses" and cut:
            for i in cut:
                gaps[i] = int(round(size / STEP))
        idx, new_syl = [], []
        pos = 0
        for i, ((a, b), L) in enumerate(zip(pieces, lengths)):
            if b > a:
                src = a + np.minimum((np.arange(L) * (b - a) / max(L, 1)).astype(int), b - a - 1)
                idx.extend(src.tolist())
            if 0 < i < len(pieces) - 1:
                s = dict(self.syl[i - 1])
                s["start"], s["end"] = pos * STEP, (pos + L) * STEP
                new_syl.append(s)
            pos += L
            if (i - 1) in gaps:
                idx.extend([-1] * gaps[i - 1])
                pos += gaps[i - 1]
        idx = np.array(idx)
        hole = idx < 0
        src = np.where(hole, 0, idx)
        nf0 = np.where(hole, 0.0, f0[src])
        quietest = int(np.argmin(sp.sum(axis=1)))
        nsp = np.where(hole[:, None], sp[quietest][None, :] * 1e-3, sp[src])
        nap = np.where(hole[:, None], 1.0, ap[src])
        y = self.pw.synthesize(np.ascontiguousarray(nf0), np.ascontiguousarray(nsp), np.ascontiguousarray(nap), SR,
                               frame_period=FP).astype(np.float32)
        y += np.random.default_rng(len(y)).normal(0, 3e-4, len(y)).astype(np.float32)   # room noise, not digital zero
        return y, new_syl


def word_ends(syl: list[dict]) -> list[int]:
    """Indexes of syllables that end a word (not the last one), from jieba's cut of the characters."""
    import jieba
    text = "".join(s["char"] for s in syl)
    ends, k = [], 0
    for w in jieba.cut(text, HMM=False):
        k += len(w)
        ends.append(k - 1)
    if k != len(syl):
        return []
    return [i for i in ends if i < len(syl) - 1]


# MARK: - passes

def range_pass(args):
    spk, utts, cv = args
    out = []
    for u in utts:
        try:
            x = load(cv / "test" / "wav" / spk / u["utt"])
            out.append(measure(x, u["syllables"]))
        except (OSError, ValueError, AssertionError):
            continue
    return spk, out


def held_pass(args):
    spk, utts, cv = args
    import logging
    import jieba
    jieba.setLogLevel(logging.WARNING)
    out = []
    for u in utts:
        try:
            x = load(cv / "test" / "wav" / spk / u["utt"])
        except (OSError, ValueError, AssertionError):
            continue
        syl = u["syllables"]
        row = {"natural": measure(x, syl)}
        try:
            w = Sentence(x, syl)
            y, s2 = w.render(None, 1.0)
            row["vocoded"] = measure(y, s2)
            cut = word_ends(syl)
            for kind, sizes in CHANGES.items():
                for size in sizes:
                    if kind == "pauses" and not cut:
                        continue
                    y, s2 = w.render(kind, size, cut)
                    row[f"{kind}@{size}"] = measure(y, s2)
        except (ValueError, IndexError, FloatingPointError) as err:
            print("  skip", type(err).__name__, flush=True)
            continue
        out.append(row)
    return spk, out


def app_cut(s: dict) -> list[dict] | None:
    """The syllable times the app's own cutting gives (`engine.segment`: voiced stretches, loudness dips, halves),
    knowing only how many syllables were read. None when it cannot make that many."""
    raw, syl = s["raw"], s["syl"]
    track = [None if np.isnan(p) else float(p) for p in raw["track"]]
    parts = N.E.segment(track, [float(d) for d in raw["db"]], len(syl))
    if len(parts) != len(syl):
        return None
    t = raw["times"].astype(float)
    step = float(np.median(np.diff(t))) if len(t) > 1 else 0.01
    return [dict(x, start=float(t[a]), end=float(t[b] + step)) for x, (a, b) in zip(syl, parts)]


def overlap(a: dict, b: dict) -> float:
    inter = max(0.0, min(a["end"], b["end"]) - max(a["start"], b["start"]))
    return inter / max(1e-6, b["end"] - b["start"])


def ref_of(sents: list[dict]) -> float | None:
    voiced = [p for s in sents for p in s["voiced"]]
    return float(np.median(voiced)) if len(voiced) >= 200 else None


def run(cv: Path, aligned: Path, cache: Path, workers: int, n_range: int, n_held: int, per: int):
    groups = defaultdict(list)
    for line in aligned.open():
        u = json.loads(line)
        if len(u["syllables"]) >= 6:
            groups[u["spk"]].append(u)
    speakers = sorted(s for s in groups if len(groups[s]) >= 4)
    rng = np.random.default_rng(23)
    rng.shuffle(speakers)
    held = speakers[:n_held]
    ranged = speakers[n_held:n_held + n_range]
    cache.mkdir(parents=True, exist_ok=True)
    for name, pick, fn in (("range", ranged, range_pass), ("held", held, held_pass)):
        path = cache / f"{name}.pkl"
        done = pickle.loads(path.read_bytes()) if path.exists() else {}
        jobs = [(s, groups[s][:per], cv) for s in pick if s not in done]
        print(f"{name}: {len(done)} done, {len(jobs)} to go", flush=True)
        with ProcessPoolExecutor(workers) as ex:
            for n, (spk, rows) in enumerate(ex.map(fn, jobs), 1):
                done[spk] = rows
                if n % 5 == 0 or n == len(jobs):
                    path.write_bytes(pickle.dumps(done))
                    print(f"  {name} {n}/{len(jobs)}", flush=True)


# MARK: - report

def report(cache: Path, sigma: float = 0.0, jitter_lines: bool = False, verbose: bool = True, app: bool = False) -> dict:
    """Flag rates of every version. `sigma` > 0: the held-out sentences are measured again with syllable times off by
    about that much (an aligner on a learner's sentence); `jitter_lines`: the natives' ranges too (ranges built with
    the same aligner), otherwise from the exact times (ranges built in the lab). `app`: every sentence (natives' ranges
    and held-out) cut by the app's own syllable cutting instead of the aligner."""
    ranged = pickle.loads((cache / "range.pkl").read_bytes())
    held = pickle.loads((cache / "held.pkl").read_bytes())
    rng = np.random.default_rng(31)
    cutting = dict(tried=0, failed=0, overlap=[])

    def again(s: dict, on: bool) -> dict | None:
        if "raw" not in s:
            return s
        if app:
            cutting["tried"] += 1
            syl = app_cut(s)
            if syl is None:
                cutting["failed"] += 1
                return None
            cutting["overlap"] += [overlap(x, y) for x, y in zip(syl, s["syl"])]
            return measure_raw(s["raw"], syl)
        if not on or sigma <= 0:
            return s
        return measure_raw(s["raw"], jittered(s["syl"], sigma, rng))

    # the natives' ranges
    stats = defaultdict(list)
    for spk, sents in ranged.items():
        ref = ref_of(sents)
        if ref is None:
            continue
        for s in sents:
            s2 = again(s, jitter_lines)
            if s2 is None:
                continue
            m = measures(s2, ref)
            for k, v in m.items():
                if k == "last_tone":
                    continue
                key = f"end_move_t{m.get('last_tone')}" if k == "end_move" else k
                stats[key].append(v)
    lines = {}
    for k, (side, p) in TESTS.items():
        if k == "end_move":
            for t in (1, 2, 3, 4, 5):
                v = stats.get(f"end_move_t{t}", [])
                if len(v) >= 30:
                    lines[f"end_move_t{t}"] = float(np.percentile(v, p))
        elif stats.get(k):
            lines[k] = float(np.percentile(stats[k], p))

    def flags(m: dict) -> dict:
        out = {}
        for k, (side, _) in TESTS.items():
            key = f"end_move_t{m.get('last_tone')}" if k == "end_move" else k
            if k not in m or key not in lines:
                continue
            out[k] = m[k] < lines[key] if side == "low" else m[k] > lines[key]
        return out

    # held-out speakers: each version's flags
    table = defaultdict(lambda: defaultdict(list))      # version -> measure -> [flag]
    values = defaultdict(lambda: defaultdict(list))     # version -> measure -> [value]
    for spk, rows in held.items():
        ref = ref_of([r["natural"] for r in rows])
        if ref is None:
            continue
        for r in rows:
            for version, s in r.items():
                s2 = again(s, True)
                if s2 is None:
                    continue
                m = measures(s2, ref)
                f = flags(m)
                for k, v in f.items():
                    table[version][k].append(v)
                    values[version][k].append(m[k])
                for el, ks in ELEMENTS.items():
                    got = [f[k] for k in ks if k in f]
                    if got:
                        table[version][f"[{el}]"].append(any(got))
    versions = ["natural", "vocoded"] + [f"{k}@{s}" for k, sizes in CHANGES.items() for s in sizes]
    cols = list(TESTS) + [f"[{e}]" for e in ELEMENTS]
    out = dict(range_speakers=len(ranged), held_speakers=len(held), held_sentences=sum(len(r) for r in held.values()),
               syllable_times_off_s=sigma, ranges_with_same_times=jitter_lines, lines=lines, flagged={}, median={})
    if app:
        ov = np.array(cutting["overlap"])
        out["app_cutting"] = dict(sentences=cutting["tried"], could_not_cut=cutting["failed"] / max(1, cutting["tried"]),
                                  syllables_half_inside=float(np.mean(ov > 0.5)) if len(ov) else None)
    if verbose and app:
        print(f"\n== cut by the app's own syllable cutting: {out['app_cutting']}")
    elif verbose:
        print(f"\n== syllable times off by ~{1000 * sigma:.0f} ms"
              + (" (ranges too)" if jitter_lines and sigma > 0 else "") + f" — range speakers {len(ranged)}, "
              f"held-out speakers {len(held)}, sentences {out['held_sentences']}")
        print("lines:", {k: round(v, 3) for k, v in lines.items()})
        print("flagged % (n)".ljust(16) + "".join(c[:11].rjust(12) for c in cols))
    for version in versions:
        if version not in table:
            continue
        row = {}
        cells = []
        for c in cols:
            v = table[version].get(c, [])
            if v:
                row[c] = dict(share=float(np.mean(v)), n=len(v))
                cells.append(f"{100 * np.mean(v):5.1f} ({len(v):4d})")
            else:
                cells.append("".rjust(12))
        out["flagged"][version] = row
        out["median"][version] = {k: float(np.median(v)) for k, v in values[version].items() if v}
        if verbose:
            print(version.ljust(16) + "".join(c.rjust(12) for c in cells))
    if verbose:
        print("median value".ljust(16) + "".join(k[:11].rjust(12) for k in TESTS))
        for version in versions:
            if version in out["median"]:
                print(version.ljust(16) + "".join(f"{out['median'][version].get(k, float('nan')):12.2f}" for k in TESTS))
    return out


# MARK: - with no syllable times at all (what the app can measure from the recording alone)

EDGE_LOUD = 20.0      # dB under the loudest frame: a voiced stretch quieter than this is a breath or a click
EDGE_RUN = 0.05       # s: the shortest voiced stretch that counts as speech
EDGE_BEFORE = 0.10    # s before the first voiced stretch (the first consonant)
EDGE_AFTER = 0.06     # s after the last one


def from_voice(s: dict) -> dict | None:
    """Speed, pauses and pitch range from the measured frames only: the speech runs from the first to the last voiced
    stretch (with a margin for the consonants), the rate is the number of syllables read over the time that sounds."""
    raw = s["raw"]
    t, db, tr = raw["times"].astype(float), raw["db"].astype(float), raw["track"]
    step = float(np.median(np.diff(t))) if len(t) > 1 else 0.01
    loud = db.max()
    voiced = ~np.isnan(tr)
    vi = np.where(voiced & (db > loud - EDGE_LOUD))[0]
    if len(vi) < 10:
        return None
    runs, start = [], vi[0]
    for x, y in zip(vi, vi[1:]):
        if y != x + 1:
            runs.append((start, x))
            start = y
    runs.append((start, vi[-1]))
    runs = [r for r in runs if (r[1] - r[0] + 1) * step >= EDGE_RUN]
    if not runs:
        return None
    a = max(0, runs[0][0] - int(round(EDGE_BEFORE / step)))
    b = min(len(t) - 1, runs[-1][1] + int(round(EDGE_AFTER / step)))
    quiet = ((db < loud - N.QUIET_DB) & ~voiced)[a:b + 1]
    pauses, n = 0, 0
    for q in list(quiet) + [False]:
        if q:
            n += 1
        else:
            pauses += n * step >= N.PAUSE
            n = 0
    sounding = (b - a + 1) * step - step * int(quiet.sum())
    v = tr[voiced]
    return dict(rate=len(s["syl"]) / sounding, pauses_per_syl=pauses / len(s["syl"]),
                range=float(np.percentile(v, 95) - np.percentile(v, 5)) if len(v) >= 20 else None)


def report_voice(cache: Path) -> dict:
    ranged = pickle.loads((cache / "range.pkl").read_bytes())
    held = pickle.loads((cache / "held.pkl").read_bytes())
    ref = defaultdict(list)
    for sents in ranged.values():
        for s in sents:
            m = from_voice(s)
            for k, v in (m or {}).items():
                if v is not None:
                    ref[k].append(v)
    lines = dict(rate=float(np.percentile(ref["rate"], 5)), pauses_per_syl=float(np.percentile(ref["pauses_per_syl"], 95)),
                 range=float(np.percentile(ref["range"], 5)))
    pct = (5, 10, 25, 50, 75, 90, 95)
    out = dict(lines=lines, norms={k: {f"p{p}": float(np.percentile(v, p)) for p in pct} for k, v in ref.items()},
               flagged={})
    print("\n== from the recording alone (no syllable times): lines", {k: round(v, 3) for k, v in lines.items()})
    versions = ["natural", "vocoded"] + [f"{k}@{s}" for k, sizes in CHANGES.items() for s in sizes]
    for version in versions:
        fl = defaultdict(list)
        for rows in held.values():
            for r in rows:
                m = from_voice(r[version]) if version in r else None
                if not m:
                    continue
                fl["speed"].append(m["rate"] < lines["rate"])
                fl["pauses"].append(m["pauses_per_syl"] > lines["pauses_per_syl"])
                if m["range"] is not None:
                    fl["range"].append(m["range"] < lines["range"])
        if fl:
            out["flagged"][version] = {k: dict(share=float(np.mean(v)), n=len(v)) for k, v in fl.items()}
            print(version.ljust(16) + "".join(f"{k} {100 * np.mean(v):5.1f}%   " for k, v in fl.items()))
    return out


def report_all(cache: Path):
    out = dict(source="Common Voice 台灣華語, speakers born in Taiwan; changes made with WORLD (totals only)",  # l10n-ignore
               exact=report(cache))
    held = pickle.loads((cache / "held.pkl").read_bytes())
    if any("raw" in s for rows in held.values() for r in rows for s in r.values()):
        for sigma in (0.03, 0.06):
            out[f"off_{int(sigma * 1000)}ms"] = report(cache, sigma)
            out[f"off_{int(sigma * 1000)}ms_ranges_too"] = report(cache, sigma, jitter_lines=True)
        out["app_cutting"] = report(cache, app=True)
        out["from_voice"] = report_voice(cache)
    Path(__file__).with_name("sentence_score.json").write_text(json.dumps(out, ensure_ascii=False, indent=1) + "\n")


def main():
    if sys.argv[1] == "report":
        report_all(Path(sys.argv[2]))
        return
    cv, aligned, cache = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
    workers = int(sys.argv[4]) if len(sys.argv) > 4 else 3
    n_range = int(sys.argv[5]) if len(sys.argv) > 5 else 200
    n_held = int(sys.argv[6]) if len(sys.argv) > 6 else 60
    per = int(sys.argv[7]) if len(sys.argv) > 7 else 6
    os.environ.setdefault("OMP_NUM_THREADS", "1")
    run(cv, aligned, cache, workers, n_range, n_held, per)
    report_all(cache)


if __name__ == "__main__":
    main()
