"""Soft syllable times from the AI ear: does the expected boundary judge rhythm better than the one best placement?
(2026-12-08, a lab step)

`hubert_align.py` placed a read sentence's syllables with Viterbi — one best frame for every boundary — and the rhythm
test then caught only 49 % of all-even readings (81 % with the large aligner's times): about 3 in 10 boundaries were
more than 20 ms off, and a boundary can only move in whole 20 ms frames. The ear's frame probabilities say more than
the one best path: where two frames are about equally likely, the boundary lies between them. Here every boundary is
its *expected* time over all placements (forward–backward over the same segment model as `hubert_align.place`:
silence, syllable 1 … N, silence; a syllable 60 ms to 1.2 s), so syllable lengths move in steps smaller than a frame
and an unsure boundary sits in the middle instead of jumping to one side. A temperature τ first flattens (τ > 1) or
sharpens (τ < 1) the ear's frame probabilities; τ → 0 gives Viterbi back.

The same speakers, ears (each range speaker timed by the fold's ear that never heard them), WORLD versions and rhythm
test as `hubert_align.py`. The frame probabilities are kept in the work dir (`logp.pkl`, never in the repository), the
totals go to `hubert_soft.json`.

    python -I hubert_soft.py <cv dir> <aligned.jsonl> <sentence_score cache dir> <hubert dir> <hubert_align work dir>
    python -I hubert_soft.py report <hubert_align work dir> <sentence_score cache dir>
"""
from __future__ import annotations

import json
import pickle
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np
from numpy.lib.stride_tricks import sliding_window_view

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import hubert_align as HA  # noqa: E402
import sentence_score as SS  # noqa: E402
from cv_gate_eval import load  # noqa: E402

TEMPERATURES = [0.5, 1.0, 2.0, 4.0]
NEG = -np.inf


def _lse(m: np.ndarray) -> np.ndarray:
    """logsumexp over the last axis, -inf rows stay -inf."""
    top = np.max(m, axis=-1)
    safe = np.where(np.isfinite(top), top, 0.0)
    with np.errstate(divide="ignore"):
        return safe + np.log(np.sum(np.exp(m - safe[..., None]), axis=-1))


def lse_back(a: np.ndarray, lo: int, hi: int, n_out: int) -> np.ndarray:
    """out[j] = logsumexp(a[j-hi … j-lo]) over the indexes that exist, for j = 0 … n_out-1."""
    width = hi - lo + 1
    padded = np.concatenate([np.full(hi, NEG), a, np.full(max(0, n_out - len(a)), NEG)])
    win = sliding_window_view(padded, width)[:n_out]
    return _lse(win)


def lse_ahead(b: np.ndarray, lo: int, hi: int, n_out: int) -> np.ndarray:
    """out[s] = logsumexp(b[s+lo … s+hi]) over the indexes that exist, for s = 0 … n_out-1."""
    width = hi - lo + 1
    padded = np.concatenate([b, np.full(hi + n_out, NEG)])
    win = sliding_window_view(padded[lo:], width)[:n_out]
    return _lse(win)


def soft_place(logp: np.ndarray, n: int, tau: float = 1.0) -> list[float] | None:
    """The expected frame of each syllable's start and of the last one's end, under the segment model of
    `hubert_align.place` with the frame log-likelihoods divided by τ. Fractional frame indexes [s_1 … s_N, e]."""
    T = len(logp)
    if T < n * HA.MIN_SYL + 1:
        return None
    lp = logp / tau
    sil, start, inside = lp[:, 0], lp[:, 1], lp[:, 2]
    cs = np.concatenate([[0.0], np.cumsum(sil)])        # cs[t] = silence over frames 0 … t-1
    ci = np.concatenate([[0.0], np.cumsum(inside)])
    lo, hi = HA.MIN_SYL, HA.MAX_SYL
    # forward: F[k][s] = all ways to reach "syllable k+1 starts at frame s" (its own frames not yet counted)
    F = [cs[:T].copy()]
    for _ in range(1, n):
        a = F[-1] + start - ci[1:T + 1]
        F.append(ci[:T] + lse_back(a, lo, hi, T))
    a = F[-1] + start - ci[1:T + 1]
    G = ci + (cs[T] - cs) + lse_back(a, lo, hi, T + 1)    # the last syllable ends at e (silence after it)
    Z = _lse(G[None])[0]
    if not np.isfinite(Z):
        return None
    # backward: B[k][s] = all ways on from "syllable k+1 starts at s", its own frames included
    tail = ci + (cs[T] - cs)
    B = [None] * n
    B[n - 1] = start - ci[1:T + 1] + lse_ahead(tail, lo, hi, T)
    for k in range(n - 2, -1, -1):
        B[k] = start - ci[1:T + 1] + lse_ahead(ci[:T] + B[k + 1], lo, hi, T)
    frames = np.arange(T, dtype=float)
    out = []
    for k in range(n):
        p = np.exp(F[k] + B[k] - Z)
        if not np.isfinite(p).all() or p.sum() <= 0:
            return None
        out.append(float((frames * p).sum() / p.sum()))
    pe = np.exp(G - Z)
    out.append(float((np.arange(T + 1) * pe).sum() / pe.sum()))
    return out


def setup(aligned: Path, cache: Path):
    """The speakers, folds and sentences exactly as `hubert_align.main` chose them."""
    every = defaultdict(list)
    for line in aligned.open():
        u = json.loads(line)
        if len(u["syllables"]) >= 3:
            every[u["spk"]].append(u)
    groups = {s: [u for u in us if len(u["syllables"]) >= 6] for s, us in every.items()}
    speakers = sorted(s for s in groups if len(groups[s]) >= 4)
    np.random.default_rng(23).shuffle(speakers)
    held_spk, range_spk = speakers[:60], speakers[60:260]
    fold = {s: i % 2 for i, s in enumerate(range_spk)}
    ranged = pickle.loads((cache / "range.pkl").read_bytes())
    held = pickle.loads((cache / "held.pkl").read_bytes())
    by_key = {HA.key_of(u["spk"], u["syllables"]): u for us in groups.values() for u in us}
    return held_spk, range_spk, fold, ranged, held, by_key


def frame_probs(cv: Path, aligned: Path, cache: Path, model_dir: Path, work: Path):
    """The ear's frame log-likelihoods for every range sentence and every held-out version (resumable)."""
    held_spk, range_spk, fold, ranged, held, by_key = setup(aligned, cache)
    path = work / "logp.pkl"
    L = pickle.loads(path.read_bytes()) if path.exists() else {}
    run = HA.runner(model_dir)
    pca = pickle.loads((work / "pca.pkl").read_bytes())
    ears = {"all": pickle.loads((work / "ear_all.pkl").read_bytes())}
    for k in (0, 1):
        ears[k] = pickle.loads((work / f"ear_fold{k}.pkl").read_bytes())

    def probs(ear, y: np.ndarray) -> np.ndarray:
        h = run(y)
        return HA.logp_of(ear, (h - pca["mean"]) @ pca["comp"].T).astype(np.float32)

    for n, spk in enumerate(range_spk, 1):
        if ("range", spk) in L or spk not in ranged:
            continue
        out = []
        for s in ranged[spk]:
            u = by_key[HA.key_of(spk, s["syl"])]
            out.append(probs(ears[fold[spk]], load(cv / "test" / "wav" / spk / u["utt"])))
        L[("range", spk)] = out
        if n % 20 == 0:
            path.write_bytes(pickle.dumps(L))
            print(f"  range {n}/{len(range_spk)}", flush=True)
    path.write_bytes(pickle.dumps(L))
    for n, spk in enumerate(held_spk, 1):
        if ("held", spk) in L or spk not in held:
            continue
        rows = []
        for row in held[spk]:
            u = by_key[HA.key_of(spk, row["natural"]["syl"])]
            x = load(cv / "test" / "wav" / spk / u["utt"])
            w = SS.Sentence(x, u["syllables"])
            got = {}
            for version in HA.VERSIONS:
                if version not in row:
                    continue
                if version == "natural":
                    y = x
                elif version == "vocoded":
                    y, _ = w.render(None, 1.0)
                else:
                    kind, size = version.split("@")
                    y, _ = w.render(kind, float(size))
                got[version] = probs(ears["all"], y)
            rows.append(got)
        L[("held", spk)] = rows
        path.write_bytes(pickle.dumps(L))
        print(f"  held {n}/{len(held_spk)}", flush=True)
    return L


def times(L: dict, ranged: dict, held: dict, how) -> dict:
    """Times in the shape `hubert_align.report` reads, from each sentence's frame probabilities by `how`."""
    T = {}
    for key, rows in L.items():
        if key[0] == "range":
            T[key] = [None if (k := how(lp, len(s["syl"]))) is None else HA.times_of(k)
                      for lp, s in zip(rows, ranged[key[1]])]
        else:
            T[key] = [{ver: None if (k := how(lp, len(row[ver]["syl"]))) is None else HA.times_of(k)
                       for ver, lp in got.items()} for got, row in zip(rows, held[key[1]])]
    return T


def report(work: Path, cache: Path):
    ranged = pickle.loads((cache / "range.pkl").read_bytes())
    held = pickle.loads((cache / "held.pkl").read_bytes())
    L = pickle.loads((work / "logp.pkl").read_bytes())
    held_spk = [k[1] for k in L if k[0] == "held"]
    range_spk = [k[1] for k in L if k[0] == "range"]
    # the soft placement with a tiny τ must be the Viterbi placement (a check of the forward–backward)
    some = [lp for k, rows in L.items() if k[0] == "range" for lp in rows][:40]
    gaps = []
    for lp, s in zip(some, [s for k in L if k[0] == "range" for s in ranged[k[1]]][:40]):
        v, w = HA.place(lp.astype(float), len(s["syl"])), soft_place(lp.astype(float), len(s["syl"]), 0.02)
        if v is not None and w is not None:
            gaps.append(np.max(np.abs(np.array(v) - np.array(w))))
    print(f"check: soft τ=0.02 vs Viterbi, largest frame gap over {len(gaps)} sentences: {max(gaps):.3f}")
    summary = {"check_soft_vs_viterbi_max_frames": float(max(gaps))}
    variants = [("viterbi", lambda lp, n: HA.place(lp.astype(float), n))]
    variants += [(f"soft_tau{t:g}", (lambda t: lambda lp, n: soft_place(lp.astype(float), n, t))(t)) for t in TEMPERATURES]
    for name, how in variants:
        print(f"\n=== {name} ===")
        T = times(L, ranged, held, how)
        out_path = work / f"soft_{name}.json"
        HA.report(T, ranged, held, held_spk, range_spk, out_path)
        r = json.loads(out_path.read_text())
        flagged = r["rhythm_flagged"]
        summary[name] = dict(
            natural_within20=r["boundaries"]["natural"]["within20"],
            natural_within40=r["boundaries"]["natural"]["within40"],
            slow_p90_ms=r["boundaries"].get("slow@1.5", {}).get("p90"),
            half_inside=r["syllables_half_inside"],
            rhythm={v: flagged[v]["[rhythm]"]["share"] for v in flagged if "[rhythm]" in flagged[v]})
    HERE.joinpath("hubert_soft.json").write_text(json.dumps(summary, ensure_ascii=False, indent=1) + "\n")
    print("\n" + json.dumps(summary, indent=1))


if __name__ == "__main__":
    if sys.argv[1] == "report":
        report(Path(sys.argv[2]), Path(sys.argv[3]))
    else:
        cv, aligned, cache, model_dir, work = (Path(a) for a in sys.argv[1:6])
        frame_probs(cv, aligned, cache, model_dir, work)
        report(work, cache)
