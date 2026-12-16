"""How close is the review gate to a teacher's own ear? And would a line per tone and neighbour help? (OMPAL, 2026-12-09)

OMPAL marks every learner syllable by three teachers (`labels.json`: the share who marked the tone wrong, 0, 1/3, 2/3
or 1). The gate is scored against "two of three said wrong" (`ompal_eval.py`), but teachers disagree too, so a number
like "stops 52–60 %" means little until it sits next to what one teacher does against the others.

1. A teacher against the other two. Hold one teacher out; where the other two agree (both wrong / both right), how
   often does the held-out teacher say wrong? From the counts alone (which teacher said what is not in OMPAL, so each
   syllable with k of 3 "wrong" counts for every way to pick the held-out teacher): caught = n3 / (n3 + n2/3),
   false alarm = (n1/3) / (n0 + n1/3). The gate is scored on the same reference, each syllable weighted by the chance
   the two left are both wrong (k=3: 1, k=2: 1/3) or both right (k=0: 1, k=1: 1/3). The gate is also read at the line
   that gives the teacher's false-alarm rate, and its AUC on the same weights.

2. A line per context. The gate stops a syllable when the chance of its tone is under one line (0.05) whatever the
   tone and its neighbours. A logistic calibration per context (tone said × the tone before it, or alone) on the
   judge's log chance, fitted on half the learners and tried on the other half (speaker folds, 2 × 5 repeats), at the
   line that stops the same share of teacher-right syllables as the one line does. Natives (3 in OMPAL) are reported
   at the same lines. A context line is worth shipping only if it catches more on held-out learners at the same false
   alarms — the French-speaking learners' own habits are in the fit, so a gain that small could be theirs, not tones'.

With the AI ear's tone head (`ompal_tone_ear.py`: `OMPAL_TONE_EAR` and the head), part 1 also scores "both" (the
mean of the pitch judge's and the ear's log chances) against the same teacher.

Uses the review gate's cut cached by `ompal_eval.py tones` (`OMPAL_EDGES`: the first and last 1–3 syllables of each
sentence). Totals only (`results/ompal_agreement.json`). OMPAL: CC BY 4.0.

    OMPAL_EDGES=<edge tokens.pkl> [OMPAL_TONE_EAR=<cache.pkl>] python -I ompal_agreement.py <labels.json> [<head.npz>]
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
from careful_third import with_dip  # noqa: E402
from citation_eval import AppJudge  # noqa: E402
from cv_tone_judge import features, judged_syllables  # noqa: E402
from ompal_eval import APP, LINE  # noqa: E402

RESULTS = HERE / "results" / "ompal_agreement.json"


def weighted_auc(wrong: np.ndarray, ww: np.ndarray, right: np.ndarray, wr: np.ndarray) -> float:
    """P(a wrong syllable's score > a right one's), each pair weighted by the product of the two weights."""
    order = np.argsort(right)
    r, w = right[order], wr[order]
    cum = np.concatenate([[0.0], np.cumsum(w)])
    lo = np.searchsorted(r, wrong, side="left")
    hi = np.searchsorted(r, wrong, side="right")
    below = cum[lo] + 0.5 * (cum[hi] - cum[lo])
    return float(np.sum(ww * below) / (ww.sum() * w.sum()))


def rows_from(tokens, ranges, labels, judge, ear=None):
    out = []
    for t in tokens:
        nz = E.normalize(t["take"], ranges[t["spk"]])
        said = E.surface(t["tones"])
        for k in judged_syllables(t["tones"], said):
            p = judge.chances(features(nz, t["tones"], k, t["pos"]))
            want = with_dip(p[said[k]], nz[k].levels, said[k])
            lab = labels[t["utt"]]
            votes = round(lab["syllables"][t["first"] + k]["tone"] * 3)
            before = said[k - 1] if k > 0 else 0
            row = dict(spk=t["spk"], native=lab["native"], votes=votes, tone=said[k], before=before,
                       logp=float(np.log(max(want, 1e-6))))
            if ear is not None:
                head, classes, thirds_by = ear
                key = (t["utt"], t["first"] + k)
                if key not in thirds_by or said[k] not in classes:
                    continue
                from ompal_tone_ear import ear_chances
                e = ear_chances(head, thirds_by[key])[classes.index(said[k])]
                row["both"] = 0.5 * row["logp"] + 0.5 * float(np.log(max(e, 1e-6)))
            out.append(row)
    return out


def teacher_against_two(rows) -> dict:
    n = defaultdict(int)
    for r in rows:
        if not r["native"]:
            n[r["votes"]] += 1
    caught = n[3] / (n[3] + n[2] / 3)
    false_alarm = (n[1] / 3) / (n[0] + n[1] / 3)
    return dict(counts={str(k): v for k, v in sorted(n.items())}, caught=caught, false_alarm=false_alarm)


def gate_on_two(rows, field: str = "logp") -> dict:
    learners = [r for r in rows if not r["native"]]
    wrong = [r for r in learners if r["votes"] >= 2]
    right = [r for r in learners if r["votes"] <= 1]
    ww = np.array([1.0 if r["votes"] == 3 else 1 / 3 for r in wrong])
    wr = np.array([1.0 if r["votes"] == 0 else 1 / 3 for r in right])
    sw = -np.array([r[field] for r in wrong])           # higher = more surely not the tone wanted
    sr = -np.array([r[field] for r in right])
    line = -np.log(LINE)
    out = dict(caught=float(np.sum(ww * (sw > line)) / ww.sum()),
               false_alarm=float(np.sum(wr * (sr > line)) / wr.sum()),
               auc=weighted_auc(sw, ww, sr, wr))
    return out, (sw, ww, sr, wr)


def at_false_alarm(scores, target: float) -> dict:
    sw, ww, sr, wr = scores
    order = np.argsort(-sr)
    cum = np.cumsum(wr[order]) / wr.sum()
    i = int(np.searchsorted(cum, target))
    line = sr[order][min(i, len(order) - 1)]
    return dict(line_chance=float(np.exp(-line)), caught=float(np.sum(ww * (sw > line)) / ww.sum()),
                false_alarm=float(np.sum(wr * (sr > line)) / wr.sum()))


# MARK: - a line per context

def context(r, kind: str) -> str:
    if kind == "tone":
        return f"{r['tone']}"
    if kind == "tone×before":
        return f"{r['tone']}|{r['before']}"
    raise ValueError(kind)


def fit_logistic(x: np.ndarray, y: np.ndarray, ctx: list[str], keys: list[str], l2: float = 1.0, steps: int = 400):
    """y ~ σ(a_c · x + b_c), a_c = a + da_c, b_c = b + db_c, the per-context parts shrunk toward 0 (L2)."""
    idx = np.array([keys.index(c) for c in ctx])
    K = len(keys)
    a, b = 0.0, 0.0
    da, db = np.zeros(K), np.zeros(K)
    lr = 0.5
    n = len(x)
    for _ in range(steps):
        z = (a + da[idx]) * x + (b + db[idx])
        p = 1 / (1 + np.exp(-z))
        g = p - y
        ga, gb = np.sum(g * x) / n, np.sum(g) / n
        gda = np.bincount(idx, g * x, K) / n + l2 * da / n
        gdb = np.bincount(idx, g, K) / n + l2 * db / n
        a -= lr * ga
        b -= lr * gb
        da -= lr * gda
        db -= lr * gdb
    return lambda xs, cs: (a + da[np.array([keys.index(c) if c in keys else -1 for c in cs])] * (np.array([c in keys for c in cs]))) * xs \
        + (b + db[np.array([keys.index(c) if c in keys else -1 for c in cs])] * (np.array([c in keys for c in cs])))


def per_context(rows, kind: str, seeds: int = 5) -> dict:
    learners = [r for r in rows if not r["native"] and r["votes"] != 1 and r["votes"] != 2 or
                (not r["native"] and r["votes"] == 2)]
    natives = [r for r in rows if r["native"]]
    speakers = sorted({r["spk"] for r in learners})
    one, ctxl, natl = [], [], []
    for seed in range(seeds):
        rng = np.random.default_rng(seed)
        perm = rng.permutation(speakers)
        halves = [set(perm[: len(perm) // 2]), set(perm[len(perm) // 2:])]
        for test in halves:
            train = [r for r in learners if r["spk"] not in test and r["votes"] in (0, 2, 3)]
            held = [r for r in learners if r["spk"] in test and r["votes"] in (0, 2, 3)]
            x = np.array([-r["logp"] for r in train])
            y = np.array([1.0 if r["votes"] >= 2 else 0.0 for r in train])
            ctx = [context(r, kind) for r in train]
            keys = sorted(set(ctx))
            f = fit_logistic(x, y, ctx, keys)
            hx = np.array([-r["logp"] for r in held])
            hy = np.array([r["votes"] >= 2 for r in held])
            hc = [context(r, kind) for r in held]
            # the one line: its false alarms on these held-out learners
            fa_one = float(np.mean(hx[~hy] > -np.log(LINE)))
            caught_one = float(np.mean(hx[hy] > -np.log(LINE)))
            # the context score at the same false alarms (a line on the held-out right syllables — the false-alarm
            # target is matched, not tuned on the wrong ones)
            s = f(hx, hc)
            line = np.quantile(s[~hy], 1 - fa_one)
            caught_ctx = float(np.mean(s[hy] > line))
            nx = np.array([-r["logp"] for r in natives])
            nat_one = float(np.mean(nx > -np.log(LINE)))
            nat_ctx = float(np.mean(f(nx, [context(r, kind) for r in natives]) > line))
            one.append((fa_one, caught_one, nat_one))
            ctxl.append(caught_ctx)
            natl.append(nat_ctx)
    one = np.array(one)
    return dict(kind=kind, folds=len(ctxl), false_alarm=float(one[:, 0].mean()),
                caught_one_line=float(one[:, 1].mean()), caught_per_context=float(np.mean(ctxl)),
                gain_points=float(100 * (np.mean(ctxl) - one[:, 1].mean())),
                gain_sd_points=float(100 * np.std(np.array(ctxl) - one[:, 1])),
                natives_one_line=float(one[:, 2].mean()), natives_per_context=float(np.mean(natl)))


def main():
    labels = json.loads(Path(sys.argv[1]).read_text())
    ranges, tokens = pickle.loads(Path(os.environ["OMPAL_EDGES"]).read_bytes())
    judge = AppJudge(APP / "ToneJudge.json")
    ear = None
    if len(sys.argv) > 2 and os.environ.get("OMPAL_TONE_EAR"):
        h = dict(np.load(sys.argv[2]))
        ear = (h, list(h["classes"]), pickle.loads(Path(os.environ["OMPAL_TONE_EAR"]).read_bytes()))
    rows = rows_from(tokens, ranges, labels, judge, ear)
    res = {}
    teacher = teacher_against_two(rows)
    gate, scores = gate_on_two(rows)
    res["1. one teacher against the other two (judged syllables)"] = dict(
        teacher=teacher, gate_at_0_05=gate, gate_at_teacher_false_alarm=at_false_alarm(scores, teacher["false_alarm"]))
    print(f"teacher vs other two: caught {100 * teacher['caught']:.1f}%  false alarm {100 * teacher['false_alarm']:.1f}%"
          f"  counts {teacher['counts']}")
    print(f"gate (0.05) on the same reference: caught {100 * gate['caught']:.1f}%  false alarm "
          f"{100 * gate['false_alarm']:.1f}%  AUC {gate['auc']:.3f}")
    t = res["1. one teacher against the other two (judged syllables)"]["gate_at_teacher_false_alarm"]
    print(f"gate at the teacher's false alarm: line {t['line_chance']:.4f}  caught {100 * t['caught']:.1f}%")
    if ear is not None:
        both, bscores = gate_on_two(rows, "both")
        bt = at_false_alarm(bscores, teacher["false_alarm"])
        res["1. one teacher against the other two (judged syllables)"]["both_auc"] = both["auc"]
        res["1. one teacher against the other two (judged syllables)"]["both_at_teacher_false_alarm"] = bt
        print(f"pitch judge + AI ear: AUC {both['auc']:.3f}  at the teacher's false alarm caught {100 * bt['caught']:.1f}%")
    res["2. a line per context (speaker halves, 5 repeats)"] = [per_context(rows, k) for k in ("tone", "tone×before")]
    for r in res["2. a line per context (speaker halves, 5 repeats)"]:
        print(f"{r['kind']:12s} false alarm {100 * r['false_alarm']:.1f}%  caught one line {100 * r['caught_one_line']:.1f}%"
              f" → per context {100 * r['caught_per_context']:.1f}% ({r['gain_points']:+.1f} ± {r['gain_sd_points']:.1f})"
              f"  natives {100 * r['natives_one_line']:.1f}% → {100 * r['natives_per_context']:.1f}%")
    RESULTS.parent.mkdir(exist_ok=True)
    RESULTS.write_text(json.dumps(res, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
