"""Syllable times from the AI ear: can the phone place a sentence's syllables precisely enough to judge its rhythm?
(2026-12-07, a lab step)

`sentence_score.py` showed that the rhythm of a read sentence (how unevenly long its syllables are, the light neutral
particles) can be judged only with syllable times about ±30 ms or better: the app's own cutting (voicing and loudness
dips) gets only 56 % of a sentence's syllables mostly right. The lab's times come from a large CTC aligner
(wav2vec2-large, too big for the phone). The test build already carries the AI ear — Chinese HuBERT cut after layer
10 (`build_hubert_coreml.py`, 50 frames a second) — so here:

1. a small network reads each layer-10 frame and says how likely it is silence, the first frame of a syllable, or
   inside a syllable (trained on the large aligner's times, never on the held-out speakers);
2. knowing how many syllables were read, the best placement of them (Viterbi over the frames: silence, syllable 1 …
   syllable N, silence; a syllable 60 ms to 1.2 s) gives each syllable's start and the last one's end;
3. its times are compared with the large aligner's on the held-out speakers of `sentence_score.py`, and the rhythm
   test is run again with them — on the same WORLD versions (even, slow, flat) and with the natives' ranges built from
   the ear's times too (each range speaker timed by an ear that never heard that speaker: two folds).

Writes totals only (`hubert_align.json`); the frames and times stay in the lab.

    python -I hubert_align.py <cv dir> <aligned.jsonl> <sentence_score cache dir> <hubert dir> <work dir>
    AUG=1 python -I hubert_align.py …   (also trains on slower / more even readings: ears and times with "_aug")
    python -I hubert_align.py report <work dir> <sentence_score cache dir> [times file name] [out json]
    SNAP=0.02 python -I hubert_align.py report …   (inner boundaries moved to the quietest frame within ±20 ms)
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
import sentence_score as SS  # noqa: E402
from cv_gate_eval import load  # noqa: E402

LAYER = 10
HOP = 0.02
FIRST = 0.0125          # time of HuBERT frame 0's centre (`tone_ai.extract`)
PCA_DIMS = 128
MIN_SYL, MAX_SYL = 3, 60        # frames: 60 ms … 1.2 s
PER_SPEAKER = 15                # training sentences per speaker
VERSIONS = ["natural", "vocoded", "even@0.33", "even@0.67", "even@1.0", "slow@1.5", "flat@0.5"]


def runner(model_dir: Path):
    import torch
    from transformers import HubertModel
    torch.set_num_threads(int(os.environ.get("HUBERT_THREADS", "4")))
    model = HubertModel.from_pretrained(str(model_dir)).eval()
    model.encoder.layers = torch.nn.ModuleList(list(model.encoder.layers)[:LAYER])

    def run(x: np.ndarray) -> np.ndarray:
        x = (x - x.mean()) / (x.std() + 1e-7)
        with torch.inference_mode():
            out = model(torch.from_numpy(x.astype(np.float32))[None], output_hidden_states=True)
        return out.hidden_states[LAYER][0].numpy()

    return run


def labels(n_frames: int, syl: list[dict]) -> np.ndarray:
    """0 silence, 1 first frame of a syllable, 2 inside a syllable."""
    t = FIRST + HOP * np.arange(n_frames)
    y = np.zeros(n_frames, np.int8)
    a, b = syl[0]["start"], syl[-1]["end"]
    y[(t >= a) & (t < b)] = 2
    for s in syl:
        y[int(np.argmin(np.abs(t - s["start"])))] = 1
    return y


def place(logp: np.ndarray, n: int) -> list[int] | None:
    """Viterbi: frames 0…s1-1 silence, syllable i from s_i to s_{i+1}-1 (its first frame 'start', the rest 'inside'),
    the last syllable to e-1, then silence. Returns the frame indexes [s_1 … s_N, e]."""
    T = len(logp)
    if T < n * MIN_SYL + 1:
        return None
    sil, start, inside = logp[:, 0], logp[:, 1], logp[:, 2]
    cs = np.concatenate([[0.0], np.cumsum(sil)])
    ci = np.concatenate([[0.0], np.cumsum(inside)])
    neg = -1e18
    F = cs[:T].copy()                       # the current syllable starts at s; its start frame not yet counted
    back = []
    idx = np.arange(T)
    for _ in range(1, n):
        G = np.full(T, neg)
        arg = np.zeros(T, int)
        base = F + start
        for s in range(MIN_SYL, T):
            lo, hi = max(0, s - MAX_SYL), s - MIN_SYL
            sp = idx[lo:hi + 1]
            v = base[sp] + (ci[s] - ci[sp + 1])
            j = int(np.argmax(v))
            G[s], arg[s] = v[j], sp[j]
        back.append(arg)
        F = G
    best, best_s, best_e = neg, -1, -1
    for s in range(T):
        if F[s] <= neg / 2:
            continue
        e = np.arange(s + MIN_SYL, min(T, s + MAX_SYL) + 1)
        if not len(e):
            continue
        v = F[s] + start[s] + (ci[e] - ci[s + 1]) + (cs[T] - cs[e])
        j = int(np.argmax(v))
        if v[j] > best:
            best, best_s, best_e = float(v[j]), s, int(e[j])
    if best_s < 0:
        return None
    starts = [best_s]
    for arg in reversed(back):
        starts.append(int(arg[starts[-1]]))
    return list(reversed(starts)) + [best_e]


def times_of(frames_at: list[int]) -> list[float]:
    """Frame indexes → seconds (a boundary sits where its frame begins)."""
    return [FIRST - HOP / 2 + HOP * k for k in frames_at]


def with_times(syl: list[dict], bounds: list[float]) -> list[dict]:
    return [dict(s, start=float(bounds[i]), end=float(bounds[i + 1])) for i, s in enumerate(syl)]


def key_of(spk: str, syl: list[dict]) -> tuple:
    return (spk, "".join(s["char"] for s in syl), round(float(syl[0]["start"]), 3))


# MARK: - training

def fit_pca(cv: Path, pool: list[dict], run, work: Path):
    path = work / "pca.pkl"
    if path.exists():
        return pickle.loads(path.read_bytes())
    rng = np.random.default_rng(3)
    H = []
    for i in rng.choice(len(pool), size=min(300, len(pool)), replace=False):
        u = pool[i]
        try:
            H.append(run(load(cv / "test" / "wav" / u["spk"] / u["utt"])))
        except (OSError, ValueError, AssertionError):
            continue
    X = np.concatenate(H)
    mean = X.mean(0)
    _, _, vt = np.linalg.svd(X - mean, full_matrices=False)
    d = dict(mean=mean.astype(np.float32), comp=vt[:PCA_DIMS].astype(np.float32))
    path.write_bytes(pickle.dumps(d))
    print(f"  PCA from {len(X)} frames", flush=True)
    return d


def frames_of(cv: Path, pool: list[dict], run, proj, work: Path):
    """Layer-10 frames of the training sentences, projected to PCA_DIMS (float16), with labels and speaker."""
    path = work / "train_frames.pkl"
    if path.exists():
        return pickle.loads(path.read_bytes())
    out = []
    for n, u in enumerate(pool, 1):
        try:
            x = load(cv / "test" / "wav" / u["spk"] / u["utt"])
        except (OSError, ValueError, AssertionError):
            continue
        h = run(x)
        out.append((u["spk"], proj(h).astype(np.float16), labels(len(h), u["syllables"])))
        if n % 200 == 0:
            print(f"  train frames {n}/{len(pool)}", flush=True)
    path.write_bytes(pickle.dumps(out))
    return out


AUG_VERSIONS = [("slow", 1.3), ("slow", 1.6), ("even", 0.67)]


def aug_frames(cv: Path, pool: list[dict], run, proj, work: Path):
    """The same training speakers read slower and more evenly (WORLD, as `sentence_score` makes its learner-like
    versions; labels from the moved syllable times): the first run's ear placed the syllables of a 1.5 times slower
    reading badly (p90 161 ms), and learners read slowly. Every third training sentence; resumable."""
    path = work / "aug_frames.pkl"
    done = pickle.loads(path.read_bytes()) if path.exists() else dict(n=0, data=[])
    some = pool[::3]
    for n, u in enumerate(some, 1):
        if n <= done["n"]:
            continue
        try:
            x = load(cv / "test" / "wav" / u["spk"] / u["utt"])
            w = SS.Sentence(x, u["syllables"])
            for kind, size in AUG_VERSIONS:
                y, syl = w.render(kind, size)
                h = run(y)
                done["data"].append((u["spk"], proj(h).astype(np.float16), labels(len(h), syl)))
        except (OSError, ValueError, AssertionError, IndexError, FloatingPointError):
            pass
        done["n"] = n
        if n % 50 == 0 or n == len(some):
            path.write_bytes(pickle.dumps(done))
            print(f"  augmented {n}/{len(some)}", flush=True)
    return done["data"]


def train_ear(data, leave_out: set[str], name: str, work: Path):
    from sklearn.neural_network import MLPClassifier
    path = work / f"ear_{name}.pkl"
    if path.exists():
        return pickle.loads(path.read_bytes())
    X = np.concatenate([z for spk, z, y in data if spk not in leave_out]).astype(np.float32)
    y = np.concatenate([y for spk, z, y in data if spk not in leave_out])
    rng = np.random.default_rng(3)
    n1 = int((y == 1).sum())
    keep = np.concatenate([np.where(y == 1)[0]] + [rng.choice(np.where(y == c)[0], size=min(int((y == c).sum()), 3 * n1),
                                                                replace=False) for c in (0, 2)])
    sd = X[keep].std(0) + 1e-6
    net = MLPClassifier(hidden_layer_sizes=(256, 128), alpha=1e-3, max_iter=80, early_stopping=True, random_state=3)
    net.fit(X[keep] / sd, y[keep])
    # the balancing changed the class shares: divide them out, so Viterbi sees likelihoods
    share = np.array([np.mean(y[keep] == c) for c in range(3)])
    ear = dict(net=net, sd=sd, prior=np.log(share))
    print(f"  ear {name}: {len(keep)} frames, validation {net.best_validation_score_:.3f}", flush=True)
    path.write_bytes(pickle.dumps(ear))
    return ear


def logp_of(ear, z: np.ndarray) -> np.ndarray:
    p = np.clip(ear["net"].predict_proba(z.astype(np.float32) / ear["sd"]), 1e-6, 1.0)
    return np.log(p) - ear["prior"]      # likelihood up to a frame constant


# MARK: - the run

def main():
    cv, aligned, cache, model_dir, work = (Path(a) for a in sys.argv[1:6])
    work.mkdir(parents=True, exist_ok=True)
    every = defaultdict(list)
    for line in aligned.open():
        u = json.loads(line)
        if len(u["syllables"]) >= 3:
            every[u["spk"]].append(u)
    groups = {s: [u for u in us if len(u["syllables"]) >= 6] for s, us in every.items()}
    speakers = sorted(s for s in groups if len(groups[s]) >= 4)
    np.random.default_rng(23).shuffle(speakers)          # the same order as sentence_score.run
    held_spk, range_spk = speakers[:60], speakers[60:260]
    fold = {s: i % 2 for i, s in enumerate(range_spk)}
    held_set = set(held_spk)
    ranged = pickle.loads((cache / "range.pkl").read_bytes())
    held = pickle.loads((cache / "held.pkl").read_bytes())
    used = {key_of(spk, s["syl"]) for spk, sents in ranged.items() for s in sents}
    pool = []
    for spk, us in every.items():
        if spk in held_set:
            continue
        free = [u for u in us if key_of(spk, u["syllables"]) not in used]
        pool += free[:PER_SPEAKER]
    print(f"training pool: {len(pool)} sentences from {len({u['spk'] for u in pool})} speakers", flush=True)

    run = runner(model_dir)
    pca = fit_pca(cv, pool, run, work)

    def proj(h):
        return (h - pca["mean"]) @ pca["comp"].T

    data = frames_of(cv, pool, run, proj, work)
    aug = os.environ.get("AUG") == "1"
    tag = "_aug" if aug else ""
    if aug:
        data = data + aug_frames(cv, pool, run, proj, work)
    ears = {"all": train_ear(data, held_set, "all" + tag, work)}
    for k in (0, 1):
        ears[k] = train_ear(data, held_set | {s for s in range_spk if fold[s] == k}, f"fold{k}{tag}", work)

    def timed(ear, y: np.ndarray, n: int):
        k = place(logp_of(ear, proj(run(y))), n)
        return None if k is None else times_of(k)

    times_path = work / f"times{tag}.pkl"
    T = pickle.loads(times_path.read_bytes()) if times_path.exists() else {}
    by_key = {key_of(u["spk"], u["syllables"]): u for us in groups.values() for u in us}
    for n, spk in enumerate(range_spk, 1):
        if ("range", spk) in T or spk not in ranged:
            continue
        out = []
        for s in ranged[spk]:
            u = by_key[key_of(spk, s["syl"])]
            out.append(timed(ears[fold[spk]], load(cv / "test" / "wav" / spk / u["utt"]), len(s["syl"])))
        T[("range", spk)] = out
        if n % 20 == 0:
            times_path.write_bytes(pickle.dumps(T))
            print(f"  range {n}/{len(range_spk)}", flush=True)
    times_path.write_bytes(pickle.dumps(T))

    # held-out speakers: each version made again exactly as sentence_score made it (same WORLD settings, same noise)
    for n, spk in enumerate(held_spk, 1):
        if ("held", spk) in T or spk not in held:
            continue
        rows = []
        for row in held[spk]:
            u = by_key[key_of(spk, row["natural"]["syl"])]
            x = load(cv / "test" / "wav" / spk / u["utt"])
            w = SS.Sentence(x, u["syllables"])
            got = {}
            for version in VERSIONS:
                if version not in row:
                    continue
                if version == "natural":
                    y = x
                elif version == "vocoded":
                    y, _ = w.render(None, 1.0)
                else:
                    kind, size = version.split("@")
                    y, _ = w.render(kind, float(size))
                got[version] = timed(ears["all"], y, len(u["syllables"]))
            rows.append(got)
        T[("held", spk)] = rows
        times_path.write_bytes(pickle.dumps(T))
        print(f"  held {n}/{len(held_spk)}", flush=True)
    report(T, ranged, held, held_spk, range_spk)


# MARK: - report

def boundary_errors(ref: list[dict], got: list[float]) -> np.ndarray:
    want = np.array([s["start"] for s in ref] + [ref[-1]["end"]])
    return np.abs(np.array(got) - want)


def offsets(T, ranged, range_spk) -> tuple[float, float]:
    """The frame convention: the aligner gives a boundary on its 20 ms grid as the start of a frame, the ear's labels
    took the frame whose centre is nearest — a constant lag. Measured on the range speakers only (each timed by the
    ear that never heard them), never on the held-out speakers: the median signed error of the syllable starts and of
    the last syllable's end."""
    starts, ends = [], []
    for spk in range_spk:
        for s, got in zip(ranged.get(spk, []), T.get(("range", spk), [])):
            if got is None:
                continue
            want = [x["start"] for x in s["syl"]] + [s["syl"][-1]["end"]]
            d = np.array(got) - np.array(want)
            starts += list(d[:-1])
            ends.append(d[-1])
    return float(np.median(starts)), float(np.median(ends))


def shifted(got: list[float] | None, off: tuple[float, float]) -> list[float] | None:
    if got is None:
        return None
    return [g - off[0] for g in got[:-1]] + [got[-1] - off[1]]


def snapped(raw: dict, got: list[float], window: float) -> list[float]:
    """Each inner boundary moved to the quietest 10 ms frame within ±`window` of it (the gap between two syllables is
    usually a loudness dip; the ear only knows its 20 ms frames). The first start and the last end stay."""
    t, db = raw["times"].astype(float), raw["db"].astype(float)
    out = list(got)
    for i in range(1, len(got) - 1):
        k = np.where((t >= got[i] - window - 1e-9) & (t <= got[i] + window + 1e-9))[0]
        if len(k) >= 3:
            out[i] = float(t[k[np.argmin(db[k])]])
    for i in range(1, len(out)):
        out[i] = max(out[i], out[i - 1] + 0.03)
    return out


def report(T, ranged, held, held_spk, range_spk, out_path: Path | None = None):
    out = {}
    off = offsets(T, ranged, range_spk)
    out["frame_offset_ms"] = dict(starts=1000 * off[0], last_end=1000 * off[1])
    print(f"frame convention: starts {1000 * off[0]:+.1f} ms, last end {1000 * off[1]:+.1f} ms (taken off)")
    T = {k: [shifted(v, off) if k[0] == "range" else {ver: shifted(g, off) for ver, g in v.items()} for v in rows]
         for k, rows in T.items()}
    snap = float(os.environ.get("SNAP", "0"))
    if snap:
        out["snap_ms"] = 1000 * snap
        print(f"inner boundaries snapped to the quietest frame within ±{1000 * snap:.0f} ms")
        for spk in range_spk:
            T[("range", spk)] = [None if g is None else snapped(s["raw"], g, snap)
                                 for s, g in zip(ranged.get(spk, []), T.get(("range", spk), []))]
        for spk in held_spk:
            T[("held", spk)] = [{ver: None if g is None else snapped(row[ver]["raw"], g, snap) for ver, g in got_row.items()}
                                for got_row, row in zip(T.get(("held", spk), []), held.get(spk, []))]
    errs = defaultdict(list)
    for spk in range_spk:
        for s, got in zip(ranged.get(spk, []), T.get(("range", spk), [])):
            if got is not None:
                errs["natural (range speakers)"].append(boundary_errors(s["syl"], got))
    for spk in held_spk:
        for got_row, row in zip(T.get(("held", spk), []), held.get(spk, [])):
            for version, got in got_row.items():
                if got is not None:
                    errs[version].append(boundary_errors(row[version]["syl"], got))
    print("\nboundaries against the large aligner (ms): median, p90, within 20 / 40 ms")
    out["boundaries"] = {}
    for version, e in errs.items():
        e = np.concatenate(e) * 1000
        out["boundaries"][version] = dict(median=float(np.median(e)), p90=float(np.percentile(e, 90)),
                                          within20=float(np.mean(e <= 20)), within40=float(np.mean(e <= 40)), n=int(len(e)))
        print(f"  {version:26s} {np.median(e):6.1f} {np.percentile(e, 90):6.1f}   {100 * np.mean(e <= 20):5.1f}% "
              f"{100 * np.mean(e <= 40):5.1f}%   ({len(e)})")
    halves = []
    for spk in held_spk:
        for got_row, row in zip(T.get(("held", spk), []), held.get(spk, [])):
            got = got_row.get("natural")
            if got is not None:
                halves += [SS.overlap(a, b) > 0.5 for a, b in zip(with_times(row["natural"]["syl"], got),
                                                                    row["natural"]["syl"])]
    out["syllables_half_inside"] = float(np.mean(halves)) if halves else None
    if halves:
        print(f"  natural syllables at least half inside the aligner's: {100 * np.mean(halves):.1f}%")

    rhythm = ("npvi", "varco", "particle")
    stats = defaultdict(list)
    for spk in range_spk:
        sents = ranged.get(spk)
        ref = SS.ref_of(sents) if sents else None
        if ref is None:
            continue
        for s, b in zip(sents, T.get(("range", spk), [])):
            if b is None:
                continue
            m = SS.measures(SS.measure_raw(s["raw"], with_times(s["syl"], b)), ref)
            for k in rhythm:
                if k in m:
                    stats[k].append(m[k])
    lines = {k: float(np.percentile(v, SS.TESTS[k][1])) for k, v in stats.items()}
    print("\nrhythm with the ear's times (ranges too) — lines", {k: round(v, 3) for k, v in lines.items()})
    out["rhythm_lines"] = lines
    out["rhythm_flagged"] = {}
    for version in VERSIONS:
        fl = defaultdict(list)
        for spk in held_spk:
            rows = held.get(spk, [])
            ref = SS.ref_of([r["natural"] for r in rows]) if rows else None
            if ref is None:
                continue
            for got_row, row in zip(T.get(("held", spk), []), rows):
                b = got_row.get(version)
                if b is None or version not in row:
                    continue
                s = row[version]
                m = SS.measures(SS.measure_raw(s["raw"], with_times(s["syl"], b)), ref)
                f = {k: (m[k] < lines[k] if SS.TESTS[k][0] == "low" else m[k] > lines[k]) for k in lines if k in m}
                for k, v in f.items():
                    fl[k].append(v)
                if f:
                    fl["[rhythm]"].append(any(f.values()))
        out["rhythm_flagged"][version] = {k: dict(share=float(np.mean(v)), n=len(v)) for k, v in fl.items()}
        print(f"  {version:10s} " + "  ".join(f"{k} {100 * np.mean(v):5.1f}% ({len(v)})" for k, v in fl.items()))
    (out_path or Path(__file__).with_name("hubert_align.json")).write_text(json.dumps(out, ensure_ascii=False, indent=1) + "\n")


if __name__ == "__main__":
    if sys.argv[1] == "report":
        work, cache = Path(sys.argv[2]), Path(sys.argv[3])
        T = pickle.loads((work / (sys.argv[4] if len(sys.argv) > 4 else "times.pkl")).read_bytes())
        ranged = pickle.loads((cache / "range.pkl").read_bytes())
        held = pickle.loads((cache / "held.pkl").read_bytes())
        report(T, ranged, held, [k[1] for k in T if k[0] == "held"], [k[1] for k in T if k[0] == "range"],
               Path(sys.argv[5]) if len(sys.argv) > 5 else None)
    else:
        main()
