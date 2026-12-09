"""The phone's sentence aligner on real learners: where it goes wrong, and placements that allow for it (2026-12-09).

`ompal_app_sentence.py` showed the phone's own chain (the AI ear's frames → `hubert_align.py`'s reader → Viterbi)
places natives' syllables as on Common Voice (90 % of boundaries within 40 ms of the lab's large aligner) but learners'
far worse (67 %; a syllable's middle inside the lab's syllable 71 %), and the sentence numbers follow the teachers
less for it. `hubert_align.place` lets silence stand only before the first syllable and after the last: a learner
stops inside a sentence. This keeps each sentence's frame readings and tries placements on them.

    python -I ompal_align_lab.py frames <layout dir> <aligned.jsonl> <labels.json> <hubert dir> <halign dir> <cache.pkl>
    python -I ompal_align_lab.py times <labels.json> <aligned.jsonl> <cache.pkl> [kind:reader:cost-or-lam:min-gap …]
    python -I ompal_align_lab.py rescore <layout dir> <labels.json> <aligned.jsonl> <cache.pkl> <out stem> [lam]

`frames` keeps, per sentence: the readings (log likelihoods of silence / first frame / inside) by the reader and by
the one also trained on slowed and evened readings ("aug"), and the AI ear's heads per frame (the heads are linear in
a third's mean frame, so any syllable's verdict can be made from these without the model again). No audio, no text.
"""
from __future__ import annotations

import json
import pickle
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import hubert_align as HA  # noqa: E402
from cv_gate_eval import load  # noqa: E402
from ompal_app_sentence import SHIFT, frames_in_windows  # noqa: E402
from ompal_eval import APP, AppEar  # noqa: E402

MIN_SYL, MAX_SYL = HA.MIN_SYL, HA.MAX_SYL


def head_frames(ear: AppEar, H: np.ndarray) -> dict:
    """Per frame and third: each class's logit share, so a syllable's logits are its thirds' mean frames added up
    (the heads are linear after their standardisation)."""
    out = {}
    d = H.shape[1]
    for part in ("initial", "final"):
        h = ear.heads[part]
        scale = np.where(h["scale"] == 0, 1, h["scale"])
        Ws = h["W"] / scale                                                             # classes × (thirds · 768)
        per = [H.astype(np.float64) @ Ws[:, j * d:(j + 1) * d].T for j in range(h["thirds"])]
        const = h["b"] - Ws @ h["mean"]
        out[part] = dict(per=np.stack(per).astype(np.float16), const=const.astype(np.float32))
    return out


def frames(root: Path, aligned: Path, labels: dict, hubert_dir: Path, halign: Path, cache: Path):
    run = HA.runner(hubert_dir)
    pca = pickle.loads((halign / "pca.pkl").read_bytes())
    readers = {k: pickle.loads((halign / f"ear_{k}.pkl").read_bytes()) for k in ("all", "all_aug")}
    ear = AppEar(APP / "PhoneEar.json")
    out = pickle.loads(cache.read_bytes()) if cache.exists() else {}
    utts = [json.loads(l) for l in aligned.open()]
    for n, u in enumerate(utts):
        name = u["utt"][:-4]
        if name in out or name not in labels or len(labels[name]["syllables"]) != len(u["syllables"]):
            continue
        x = load(root / "test" / "wav" / u["spk"] / u["utt"])
        H = frames_in_windows(run, x)
        z = (H - pca["mean"]) @ pca["comp"].T
        out[name] = dict(logp={k: HA.logp_of(r, z).astype(np.float32) for k, r in readers.items()},
                         heads=head_frames(ear, H), seconds=len(x) / 16_000)
        if n % 200 == 0:
            cache.write_bytes(pickle.dumps(out))
            print(n, "of", len(utts), flush=True)
    cache.write_bytes(pickle.dumps(out))
    print("sentences:", len(out))


def place_gaps(logp: np.ndarray, n: int, gap_cost: float = 0.0, min_gap: int = 0) -> list[tuple[int, int]] | None:
    """Viterbi with silence allowed between syllables: syllable i runs s_i…e_i-1 (its first frame 'start', the rest
    'inside'), frames between e_i and s_{i+1} are silence (none, or `min_gap` and more, each gap costing `gap_cost`).
    Returns [(s_i, e_i)]."""
    T = len(logp)
    if T < n * MIN_SYL + 1:
        return None
    sil, start, inside = logp[:, 0].astype(float), logp[:, 1].astype(float), logp[:, 2].astype(float)
    cs = np.concatenate([[0.0], np.cumsum(sil)])
    ci = np.concatenate([[0.0], np.cumsum(inside)])
    neg = -1e18
    B = cs[:T].copy()                           # best with the next syllable starting at s (silence before it)
    back_s, back_e = [], []
    E = None
    for i in range(n):
        # E[e]: syllable i ends before frame e (e in 1…T)
        E = np.full(T + 1, neg)
        arg_s = np.zeros(T + 1, int)
        base = B + start                        # start at s: its first frame
        for e in range(MIN_SYL, T + 1):
            lo, hi = max(0, e - MAX_SYL), e - MIN_SYL
            v = base[lo:hi + 1] + (ci[e] - ci[lo + 1:hi + 2])
            j = int(np.argmax(v))
            E[e], arg_s[e] = v[j], lo + j
        back_s.append(arg_s)
        if i == n - 1:
            break
        # next start s: straight after (e = s), or after a gap (e ≤ s - max(min_gap, 1)) paying gap_cost
        B = np.full(T, neg)
        arg_e = np.zeros(T, int)
        run_best, run_at = neg, 0
        for s in range(T):
            direct = E[s]
            g = s - max(min_gap, 1)
            if g >= 1:
                cand = E[g] - cs[g]
                if cand > run_best:
                    run_best, run_at = cand, g
            gap = run_best + cs[s] - gap_cost if run_best > neg / 2 else neg
            if gap > direct:
                B[s], arg_e[s] = gap, run_at
            else:
                B[s], arg_e[s] = direct, s
        back_e.append(arg_e)
    final = E[1:] + (cs[T] - cs[1:])            # e = 1…T
    e = int(np.argmax(final)) + 1
    if E[e] <= neg / 2:
        return None
    spans = []
    for i in range(n - 1, -1, -1):
        s = int(back_s[i][e])
        spans.append((s, e))
        if i > 0:
            e = int(back_e[i - 1][s])
    return spans[::-1]


def seconds_of(spans: list[tuple[int, int]]) -> tuple[list[float], list[float]]:
    edge = HA.FIRST - HA.HOP / 2
    starts = [edge + HA.HOP * s - SHIFT[0] for s, _ in spans]
    ends = [edge + HA.HOP * e - SHIFT[1] for _, e in spans]
    return starts, ends


def span_table(per: np.ndarray, const: np.ndarray) -> np.ndarray:
    """table[L - MIN_SYL][s][c]: the head's log P(class c) on the L frames from s (thirds as `tone_ai.thirds`);
    -inf where they run past the recording."""
    J, T, C = per.shape
    P = np.concatenate([np.zeros((J, 1, C)), np.cumsum(per.astype(np.float64), axis=1)], axis=1)
    out = np.full((MAX_SYL - MIN_SYL + 1, T, C), -np.inf, np.float32)
    for L in range(MIN_SYL, min(MAX_SYL, T) + 1):
        n = T - L + 1
        z = np.tile(const.astype(np.float64), (n, 1))
        b = 0
        for j in range(3):                       # the span in three; a head reads the first J of them
            size = L // 3 + (1 if j < L % 3 else 0)
            if j < J:
                lo = np.arange(n) + b
                z += (P[j][lo + size] - P[j][lo]) / size
            b += size
        z -= z.max(axis=1, keepdims=True)
        out[L - MIN_SYL, :n] = z - np.log(np.exp(z).sum(axis=1, keepdims=True))
    return out


def place_ident(logp: np.ndarray, tables: dict, wants: list[tuple], lam: float, gap_cost: float = 5.0,
                min_gap: int = 5) -> list[tuple[int, int]] | None:
    """`place_gaps` with what each syllable is: a span also scores `lam` × (log P(its consonant) + log P(its vowel
    part)) by the AI ear's heads on the frames its score will read (the frame after its first to its last). A learner
    who repeats a syllable or fills a pause puts sounds in the recording the sentence does not have; counting starts
    alone, every syllable after them is placed one off. `wants`: per syllable, the class index in each head or None."""
    T, n = len(logp), len(wants)
    if T < n * MIN_SYL + 1:
        return None
    sil, start, inside = logp[:, 0].astype(float), logp[:, 1].astype(float), logp[:, 2].astype(float)
    cs = np.concatenate([[0.0], np.cumsum(sil)])
    ci = np.concatenate([[0.0], np.cumsum(inside)])
    neg = -1e18
    B = cs[:T].copy()
    back_s, back_e = [], []
    E = None
    for i in range(n):
        E = np.full(T + 1, neg)
        arg_s = np.zeros(T + 1, int)
        base = B + start
        for L in range(MIN_SYL, min(MAX_SYL, T) + 1):
            s = np.arange(0, T - L + 1)
            e = s + L
            v = base[s] + (ci[e] - ci[s + 1])
            if lam:
                ident = np.zeros(len(s))
                ok = e <= T - 1                  # frames s+1 … e
                for part, w in zip(("initial", "final"), wants[i]):
                    if w is None:
                        continue
                    ident[ok] += tables[part][L - MIN_SYL, s[ok] + 1, w]
                    if L - 1 >= MIN_SYL and not ok[-1]:      # the span ending with the recording: one frame less
                        ident[-1] += tables[part][L - 1 - MIN_SYL, s[-1] + 1, w]
                v = v + lam * ident
            better = v > E[e]
            E[e] = np.where(better, v, E[e])
            arg_s[e] = np.where(better, s, arg_s[e])
        back_s.append(arg_s)
        if i == n - 1:
            break
        B = np.full(T, neg)
        arg_e = np.zeros(T, int)
        run_best, run_at = neg, 0
        for s in range(T):
            direct = E[s]
            g = s - max(min_gap, 1)
            if g >= 1:
                cand = E[g] - cs[g]
                if cand > run_best:
                    run_best, run_at = cand, g
            gap = run_best + cs[s] - gap_cost if run_best > neg / 2 else neg
            if gap > direct:
                B[s], arg_e[s] = gap, run_at
            else:
                B[s], arg_e[s] = direct, s
        back_e.append(arg_e)
    final = E[1:] + (cs[T] - cs[1:])
    e = int(np.argmax(final)) + 1
    if E[e] <= neg / 2:
        return None
    spans = []
    for i in range(n - 1, -1, -1):
        s = int(back_s[i][e])
        spans.append((s, e))
        if i > 0:
            e = int(back_e[i - 1][s])
    return spans[::-1]


_DATA: dict = {}


def _one(job):
    """One sentence under one placement (run in a worker): the starts and ends, or None."""
    kind, reader, cost, min_gap, u, n = job
    logp = _DATA[u]["logp"][reader].astype(float)
    if kind == "plain":
        at = HA.place(logp, n)
        if at is None:
            return None
        t = HA.shifted(HA.times_of(at), SHIFT)
        return t[:-1], t[1:]
    if kind == "ident":
        d = _DATA[u]
        tables = {part: span_table(d["heads"][part]["per"], d["heads"][part]["const"]) for part in ("initial", "final")}
        spans = place_ident(logp, tables, d["wants"], cost, 5.0, min_gap)   # `cost` carries lam here
        return None if spans is None else seconds_of(spans)
    spans = place_gaps(logp, n, cost, min_gap)
    return None if spans is None else seconds_of(spans)


def times(labels: dict, aligned: Path, cache: Path, variants: list[tuple] | None = None):
    """Each placement's syllable times against the lab's large aligner, learners and natives apart, and split by the
    recording's length and by whether the lab's times have a pause of 150 ms or more inside the sentence."""
    from multiprocessing import Pool
    global _DATA
    import phone_ai as P
    ear = AppEar(APP / "PhoneEar.json")
    classes = {part: ear.heads[part]["classes"] for part in ("initial", "final")}
    _DATA = pickle.loads(cache.read_bytes())
    utts = {json.loads(l)["utt"][:-4]: json.loads(l) for l in aligned.open()}
    names = [u for u in _DATA if u in utts]
    for u in names:
        wants = []
        for syl in utts[u]["syllables"]:
            ini, fin = P.split(syl["pinyin"])
            wants.append((classes["initial"].index(ini) if ini in classes["initial"] else None,
                          classes["final"].index(fin) if fin in classes["final"] else None))
        _DATA[u]["wants"] = wants
    variants = variants or [("plain", "all", 0.0, 0), ("gaps", "all", 0.0, 1), ("gaps", "all", 2.0, 3),
                            ("gaps", "all", 5.0, 5), ("gaps", "all", 10.0, 5), ("plain", "all_aug", 0.0, 0),
                            ("gaps", "all_aug", 2.0, 3)]
    kept = HERE / "results" / "ompal_align_lab.json"
    out = json.loads(kept.read_text()) if kept.exists() else {}
    with Pool(4) as pool:
        for kind, reader, cost, min_gap in variants:
            tag = f"{kind}_{reader}" + ("" if kind == "plain" else f"_c{cost:g}_m{min_gap}")
            if tag in out:
                continue
            got_all = pool.map(_one, [(kind, reader, cost, min_gap, u, len(utts[u]["syllables"])) for u in names],
                               chunksize=16)
            rows = {}
            for who, native in (("learners", False), ("natives", True)):
                err, inside, longs, pauses, n_utts, failed = [], [], [], [], 0, 0
                for u, got in zip(names, got_all):
                    if labels[u]["native"] != native:
                        continue
                    syl = utts[u]["syllables"]
                    n_utts += 1
                    if got is None:
                        failed += 1
                        continue
                    starts, ends = got
                    want_s = np.array([s["start"] for s in syl])
                    err.append(np.abs(np.array(starts) - want_s))
                    mids = (np.array(starts) + np.array(ends)) / 2
                    inside.append(np.array([(m >= s["start"]) and (m < s["end"]) for m, s in zip(mids, syl)]))
                    longs.append(_DATA[u]["seconds"] > 8.0)
                    gaps = np.array([syl[k + 1]["start"] - syl[k]["end"] for k in range(len(syl) - 1)])
                    pauses.append(bool((gaps >= 0.15).any()))
                E, I = np.concatenate(err), np.concatenate(inside)
                longs_a, pauses_a = np.array(longs), np.array(pauses)

                def sub(mask):
                    if not mask.any():
                        return float("nan")
                    return float(np.mean(np.concatenate([inside[k] for k in np.where(mask)[0]])))
                r = rows[who] = dict(sentences=n_utts, failed=failed, within20=float(np.mean(E <= 0.02)),
                                     within40=float(np.mean(E <= 0.04)), within80=float(np.mean(E <= 0.08)),
                                     inside=float(np.mean(I)),
                                     inside_short=sub(~longs_a), inside_long=sub(longs_a),
                                     inside_no_pause=sub(~pauses_a), inside_pause=sub(pauses_a),
                                     share_long=float(longs_a.mean()), share_pause=float(pauses_a.mean()))
                print(f"  {tag:24s} {who:8s} ≤20 {r['within20']:.1%} ≤40 {r['within40']:.1%} ≤80 {r['within80']:.1%}"
                      f" inside {r['inside']:.1%} | ≤8 s {r['inside_short']:.1%}  >8 s {r['inside_long']:.1%}"
                      f" ({r['share_long']:.0%}) | no pause {r['inside_no_pause']:.1%}  pause {r['inside_pause']:.1%}"
                      f" ({r['share_pause']:.0%})  failed {failed}", flush=True)
            out[tag] = rows
            (HERE / "results" / "ompal_align_lab.json").write_text(json.dumps(out, indent=1) + "\n")


_UTTS: dict = {}
_ROOT: Path | None = None
_EAR: AppEar | None = None


def _rescore_one(job):
    """One sentence judged with the identity-aware placement, in `ompal_app_sentence.extract`'s form: the AI ear's
    log P of each syllable's consonant and vowel on its own frames, and the tone stretches as the app's analyzer
    takes them — cut three by three over the sentence (`tokens`) and three by three inside each run of speech, a
    pause of 0.1 s or more ending a run (`tokens_runs`)."""
    import engine as E
    import improvement as I
    from cv_gate_eval import cut, tone_of
    from sentence_tones import stretches
    name, lam = job
    d, u = _DATA[name], _UTTS[name]
    syl = u["syllables"]
    n = len(syl)
    logp = d["logp"]["all"].astype(float)
    tables = {part: span_table(d["heads"][part]["per"], d["heads"][part]["const"]) for part in ("initial", "final")}
    spans = place_ident(logp, tables, d["wants"], lam, 5.0, 5)
    if spans is None:
        return name, None
    starts, ends = seconds_of(spans)
    centers = HA.HOP * np.arange(len(logp)) + HA.FIRST
    ears = []
    for k in range(n):
        sel = np.where((centers >= starts[k]) & (centers < ends[k]))[0]
        if len(sel) < 2:
            continue
        idx = np.array_split(sel, 3) if len(sel) >= 3 else [sel] * 3
        for part, w in zip(("initial", "final"), d["wants"][k]):
            if w is None or _EAR.heads[part]["lines"][w] is None:
                continue
            per = d["heads"][part]["per"]
            z = d["heads"][part]["const"].astype(float) + sum(per[j][idx[j]].astype(float).mean(axis=0)
                                                              for j in range(per.shape[0]))
            lp = z - (np.log(np.exp(z - z.max()).sum()) + z.max())
            ears.append((k, part, float(lp[w]), False))
    x = load(_ROOT / "test" / "wav" / u["spk"] / u["utt"])
    tones = [tone_of(s["pinyin"]) for s in syl]

    def tokens(groups):
        out = []
        for i, j, after in groups:
            if any(s["char"] in "一不" for s in syl[i:j]):
                continue
            a, b = max(0.0, starts[i]), min(len(x) / 16_000, ends[j - 1])
            if b - a < 0.06 * (j - i):
                continue
            take = E.analyze_frames(I.frames(cut(x, a, b)), j - i)
            if take is None or len(take.syllables) != j - i:
                continue
            out.append(dict(spk=u["spk"], utt=name, first=i, length=n, tones=tones[i:j], after=after, take=take))
        return out
    plain = [(i, j, tones[j] if j < n else 0) for i, j in stretches(n)]
    runs, first = [], 0
    for k in range(n - 1):
        if starts[k + 1] - ends[k] >= 0.1 - 1e-9:
            runs.append((first, k + 1))
            first = k + 1
    runs.append((first, n))
    by_run = [(ra + i, ra + j, tones[ra + j] if ra + j < rb else 0) for ra, rb in runs for i, j in stretches(rb - ra)]
    want = np.array([s["start"] for s in syl] + [syl[-1]["end"]])
    got = np.array(list(starts) + [ends[-1]])
    mids = (np.array(starts) + np.array(ends)) / 2
    inside = float(np.mean([(m >= s["start"]) and (m < s["end"]) for m, s in zip(mids, syl)]))
    return name, dict(ears=ears, tokens=tokens(plain), tokens_runs=tokens(by_run), error=np.abs(got - want).tolist(),
                      inside=inside, seconds=len(x) / 16_000, runs=len(runs))


def rescore(root: Path, labels: dict, aligned: Path, cache: Path, out: Path, lam: float):
    """Every sentence with the identity-aware placement, kept as two caches `ompal_app_sentence.py score` reads:
    `<out>.pkl` (stretches of three over the sentence) and `<out>_runs.pkl` (inside each run of speech)."""
    from multiprocessing import Pool
    import phone_ai as P
    global _DATA, _UTTS, _ROOT, _EAR
    _ROOT, _EAR = root, AppEar(APP / "PhoneEar.json")
    classes = {part: _EAR.heads[part]["classes"] for part in ("initial", "final")}
    _DATA = pickle.loads(cache.read_bytes())
    _UTTS = {json.loads(l)["utt"][:-4]: json.loads(l) for l in aligned.open()}
    names = [u for u in _DATA if u in _UTTS and u in labels]
    for u in names:
        _DATA[u]["wants"] = [tuple(classes[part].index(v) if v in classes[part] else None
                                   for part, v in zip(("initial", "final"), P.split(syl["pinyin"])))
                             for syl in _UTTS[u]["syllables"]]
    got = {}
    with Pool(4) as pool:
        for k, (name, v) in enumerate(pool.imap_unordered(_rescore_one, [(u, lam) for u in names], chunksize=8)):
            got[name] = v
            if k % 200 == 0:
                print(k, "of", len(names), flush=True)
    plain = {u: (None if v is None else {k: w for k, w in v.items() if k != "tokens_runs"}) for u, v in got.items()}
    runs = {u: (None if v is None else dict({k: w for k, w in v.items() if k not in ("tokens", "tokens_runs")},
                                            tokens=v["tokens_runs"])) for u, v in got.items()}
    out.with_suffix(".pkl").write_bytes(pickle.dumps(plain))
    out.with_name(out.stem + "_runs.pkl").write_bytes(pickle.dumps(runs))
    placed = [v for v in got.values() if v is not None]
    print("sentences:", len(got), "placed:", len(placed), "with a pause:", sum(v["runs"] > 1 for v in placed))


if __name__ == "__main__":
    if sys.argv[1] == "frames":
        frames(Path(sys.argv[2]), Path(sys.argv[3]), json.loads(Path(sys.argv[4]).read_text()), Path(sys.argv[5]),
               Path(sys.argv[6]), Path(sys.argv[7]))
    elif sys.argv[1] == "rescore":
        rescore(Path(sys.argv[2]), json.loads(Path(sys.argv[3]).read_text()), Path(sys.argv[4]), Path(sys.argv[5]),
                Path(sys.argv[6]), float(sys.argv[7]) if len(sys.argv) > 7 else 1.0)
    else:
        chosen = None
        if len(sys.argv) > 5:       # e.g. plain:all:0:0 ident:all:1:5
            chosen = [(k, r, float(c), int(m)) for k, r, c, m in (a.split(":") for a in sys.argv[5:])]
        times(json.loads(Path(sys.argv[2]).read_text()), Path(sys.argv[3]), Path(sys.argv[4]), chosen)
