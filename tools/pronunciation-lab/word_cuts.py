"""Word syllable cuts from the AI ear (2026-12-08): does the HuBERT aligner cut a word's syllables better than the app's
own syllable finder, for the AI ear's tone head?

`tone_ear_words.py` found the AI ear's tone head right on 84.5 % of held-out Taiwanese natives' syllables when each
syllable is cut at the large aligner's times, but only 80.2 % at the app's own spans (`PhoneEar.toneSpans`, the
syllable finder on voicing and loudness): the loss comes from where the app puts the boundary between two syllables
said together. The test build already runs HuBERT's layer 10 for the ear, and `hubert_align.py` taught a small net to
read each layer-10 frame as silence / a syllable's first frame / inside a syllable, then placed the known number of
syllables by Viterbi — 96.8 % of a sentence's syllables mostly in the right place (the app's finder: 56 %). Here the
same aligner cuts the gate's word tokens (the first and last 1–3 syllables of a sentence and short sentences whole,
cut out at the large aligner's times and put in 0.3 s of silence, `cv_gate_eval.cut`), on the same HuBERT frames the
ear reads, and the tone head is learned and judged with each cut:

- P: the large aligner's times (the lab's upper bound, the app has no such aligner),
- C: the app's spans today (`PhoneEar.toneSpans`: the syllable's voice, 0.12 / 0.06 s before, 0.08 s after),
- V: the AI ear's aligner (Viterbi on the token), each syllable from its start to the next one's,
- W: V with 0.04 s more on both sides.

Clean aligners: `hubert_align.py` trained one aligner on every speaker but its 60 held-out ones (`all`) and two that
also leave out half of its 200 range speakers each (`fold0`, `fold1`). Each speaker here is cut by an aligner that
never heard that speaker when there is one (`clean`); the head's held-out speakers (`held_speaker`) are judged twice —
all of them, and only the clean ones.

Common Voice zh-TW speakers born in Taiwan (CC0): the clips, frames and per-syllable numbers stay in the lab; only the
totals (`results/word_cuts.json`) are kept.

    GATE_TAKES=<cvgate3.pkl,…> python -I word_cuts.py cv <cvtw dir> <cvtw_aligned_all.jsonl> <hubert dir> <halign dir> <out.npz> [per speaker]
    python -I word_cuts.py heads <out.npz>
"""
from __future__ import annotations

import json
import os
import pickle
import sys
import time
from collections import defaultdict
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from cv_gate_eval import PAD, SKIP, cut, load, tone_of, windows  # noqa: E402
from tone_ear_words import held_speaker  # noqa: E402

START_OFF, END_OFF = -0.0175, -0.0075   # hubert_align.offsets on its range speakers (README: コマの数え方のずれ)
WIDEN = 0.04
CUTS = ("P", "C", "V", "W")


def aligner_split(aligned: Path):
    """hubert_align.main's speakers: (held-out set, {range speaker: fold})."""
    every = defaultdict(list)
    for line in aligned.open():
        u = json.loads(line)
        if len(u["syllables"]) >= 3:
            every[u["spk"]].append(u)
    groups = {s: [u for u in us if len(u["syllables"]) >= 6] for s, us in every.items()}
    speakers = sorted(s for s in groups if len(groups[s]) >= 4)
    np.random.default_rng(23).shuffle(speakers)
    held, rng = speakers[:60], speakers[60:260]
    return set(held), {s: i % 2 for i, s in enumerate(rng)}


def viterbi_spans(ear, pca, frames: np.ndarray, n: int):
    """The AI ear's aligner on one token's layer-10 frames: [(start, end)] in the token's seconds, or None."""
    import hubert_align as H
    z = (frames - pca["mean"]) @ pca["comp"].T
    k = H.place(H.logp_of(ear, z), n)
    if k is None:
        return None
    t = H.times_of(k)
    t = [g - START_OFF for g in t[:-1]] + [t[-1] - END_OFF]
    return [(t[i], t[i + 1]) for i in range(n)]


def cv(root: Path, aligned: Path, hubert_dir: Path, halign: Path, out: Path, per: int):
    import engine as E  # noqa: F401  (the takes' classes)
    from tone_ai import hubert_runner, thirds
    held_set, fold = aligner_split(aligned)
    ears = {name: pickle.loads((halign / f"ear_{name}.pkl").read_bytes()) for name in ("all", "fold0", "fold1")}
    pca = pickle.loads((halign / "pca.pkl").read_bytes())

    def ear_for(spk):
        if spk in held_set:
            return ears["all"], True
        if spk in fold:
            return ears[f"fold{fold[spk]}"], True
        return ears["all"], False

    run = hubert_runner(hubert_dir)
    takes = {}
    for path in filter(None, os.environ.get("GATE_TAKES", "").split(",")):
        for r in pickle.loads(Path(path).read_bytes())["records"]:
            if r["take"] is not None:
                takes[(r["utt"], r["pos"], r["n"])] = r["take"]
    have = {k[0] for k in takes}
    by = defaultdict(list)
    for line in aligned.open():
        u = json.loads(line)
        if u["utt"] in have:
            by[u["spk"]].append(u)
    rows = defaultdict(list)
    err = defaultdict(list)        # boundary errors against the large aligner (inner boundaries of 2–3 syllable words)
    inside = defaultdict(list)     # does most of the cut lie inside the right syllable
    t0 = time.time()
    speakers = sorted(by)[:int(os.environ["SMOKE"])] if os.environ.get("SMOKE") else sorted(by)
    for i, spk in enumerate(speakers):
        ear, clean = ear_for(spk)
        for u in sorted(by[spk], key=lambda u: u["utt"])[:per]:
            syl = u["syllables"]
            x = load(root / "test" / "wav" / spk / u["utt"])
            for pos, window in windows(syl):
                if any(s["char"] in SKIP for s in window):
                    continue
                take = takes.get((u["utt"], pos, len(window)))
                if take is None or len(take.syllables) != len(window):
                    continue
                n = len(window)
                a0 = window[0]["start"]
                seg = cut(x, a0, window[-1]["end"])
                frames = run(seg)[4]
                centers = 0.02 * np.arange(len(frames)) + 0.0125
                ref = [(PAD + s["start"] - a0, PAD + s["end"] - a0) for s in window]
                ss = take.syllables
                spans = {"P": ref,
                         "C": [(max(0.0, ss[k].start - (0.12 if k == 0 else 0.06)), ss[k].end + 0.08) for k in range(n)]}
                v = viterbi_spans(ear, pca, frames, n)
                if v is None:
                    continue
                spans["V"] = v
                spans["W"] = [(max(0.0, a - WIDEN), b + WIDEN) for a, b in v]
                app_bounds = [ss[k].start for k in range(n)] + [ss[-1].end]
                if n >= 2:
                    want = np.array([r[0] for r in ref[1:]])
                    err["app"] += list(np.abs(np.array(app_bounds[1:n]) - want))
                    err["V"] += list(np.abs(np.array([b[0] for b in v[1:]]) - want))
                for name, sp in (("app", [(app_bounds[k], app_bounds[k + 1]) for k in range(n)]), ("V", v)):
                    for k in range(n):
                        a, b = sp[k]
                        ra, rb = ref[k]
                        ov = max(0.0, min(b, rb) - max(a, ra))
                        inside[name].append(ov / max(1e-6, b - a) > 0.5)
                nxt_after = tone_of(syl[syl.index(window[-1]) + 1]["pinyin"]) if syl.index(window[-1]) + 1 < len(syl) else 0
                for k, s in enumerate(window):
                    nxt = tone_of(window[k + 1]["pinyin"]) if k + 1 < n else nxt_after
                    if tone_of(s["pinyin"]) == 3 and nxt == 3:
                        continue
                    feats = {}
                    for name in CUTS:
                        a, b = spans[name][k]
                        sel = np.where((centers >= a) & (centers < b))[0]
                        if len(sel) < 2:
                            break
                        feats[name] = thirds(frames[sel]).astype(np.float16)
                    if len(feats) < len(CUTS):
                        continue
                    for name in CUTS:
                        rows[name].append(feats[name])
                    rows["spk"].append(spk)
                    rows["clean"].append(clean)
                    rows["tone"].append(tone_of(s["pinyin"]))
                    rows["n"].append(n)
                    rows["k"].append(k)
        if i % 20 == 0:
            print(f"{i + 1}/{len(by)} speakers, {len(rows['tone'])} syllables, {time.time() - t0:.0f} s", flush=True)
    np.savez(out, **{k: (np.stack(v) if k in CUTS else np.array(v)) for k, v in rows.items()})
    diag = {name: dict(boundaries=len(e), within_20ms=float(np.mean(np.array(e) <= 0.02)),
                       within_40ms=float(np.mean(np.array(e) <= 0.04)), median_ms=float(1000 * np.median(e)),
                       syllables_mostly_inside=float(np.mean(inside[name])))
            for name, e in err.items()}
    Path(str(out) + ".bounds.json").write_text(json.dumps(diag, indent=1))
    print("saved", len(rows["tone"]), json.dumps(diag))


def heads(path: Path):
    from sklearn.linear_model import LogisticRegression
    d = np.load(path)
    spk, y = d["spk"], d["tone"]
    test = np.array([held_speaker(str(s)) for s in spk])
    clean = d["clean"].astype(bool)
    res = {"syllables": int(len(y)), "held_out": int(test.sum()), "held_out_clean": int((test & clean).sum())}
    bounds = Path(str(path) + ".bounds.json")
    if bounds.exists():
        res["boundaries vs the large aligner (words of 2–3 syllables)"] = json.loads(bounds.read_text())
    for train_cut in CUTS:
        X = d[train_cut].astype(np.float32)
        mean, scale = X[~test].mean(0), X[~test].std(0) + 1e-6
        m = LogisticRegression(C=0.05, max_iter=2000).fit((X[~test] - mean) / scale, y[~test])
        for test_cut in CUTS:
            if test_cut != train_cut and not (train_cut in ("P", "C") and test_cut in ("V", "W")):
                continue
            Z = (d[test_cut].astype(np.float32) - mean) / scale
            pred = m.predict(Z)
            prob = m.predict_proba(Z)
            want = np.array([list(m.classes_).index(t) for t in y])
            p_right = prob[np.arange(len(y)), want]
            row = {}
            for name, mask in (("held-out", test), ("held-out, clean aligner", test & clean)):
                row[name] = dict(top_right=float(np.mean(pred[mask] == y[mask])),
                                 right_under_0005=float(np.mean(p_right[mask] < 0.0005)),
                                 right_under_001=float(np.mean(p_right[mask] < 0.01)),
                                 by_tone={int(t): float(np.mean(pred[mask & (y == t)] == t)) for t in (1, 2, 3, 4, 5)
                                          if (mask & (y == t)).sum() >= 30},
                                 by_place={f"{k + 1}/{n}": float(np.mean(pred[mask & (d['n'] == n) & (d['k'] == k)] ==
                                                                        y[mask & (d['n'] == n) & (d['k'] == k)]))
                                           for n in (1, 2, 3) for k in range(n)
                                           if (mask & (d['n'] == n) & (d['k'] == k)).sum() >= 30})
            res[f"head learned on {train_cut}, judged on {test_cut}"] = row
            print(train_cut, "→", test_cut, {k: round(v["top_right"], 4) for k, v in row.items()}, flush=True)
    out = HERE / "results" / "word_cuts.json"
    out.write_text(json.dumps(res, ensure_ascii=False, indent=1))
    print("wrote", out)


def main():
    if sys.argv[1] == "cv":
        cv(*(Path(a) for a in sys.argv[2:7]), int(sys.argv[7]) if len(sys.argv) > 7 else 15)
    elif sys.argv[1] == "heads":
        heads(Path(sys.argv[2]))


if __name__ == "__main__":
    main()
