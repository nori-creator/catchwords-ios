"""Does a small layer on top of the tone judge, learned from teachers' marks, tell a learner's wrong tone from a right
one better than the judge's own chance (2026-12-08)?

OMPAL (CC BY 4.0: 46 French-speaking learners, every syllable marked right or wrong for tone by three teachers) —
the syllables the review gate would judge: the first and last 1–3 syllables of each sentence (`ompal_eval.tone_tokens`),
each speaker's range from their own speech. Teacher-right = all three right, teacher-wrong = two or three wrong.

Scores, all out of fold (5 folds by learner, so a learner is never judged by a layer that heard them):
- **judge** — the gate's score: −log of the chance of the tone said (`ToneJudge.json`, dip rule);
- **calibrated** — logistic regression on the judge's five log chances, the tone wanted, and their products;
- **full** — gradient boosting on those plus the judge's own features (the pitch of the syllable and its neighbours).
For each: AUC (wrong over right), and the share of teacher-wrong stopped at the line that stops 3 / 5 / 10 % of
teacher-right. A layer learned on all learners is then put on natives — OMPAL's 3 and Common Voice zh-TW's Taiwanese
words said alone (`cv_gate_eval` cache) — at those same lines: a layer that stops more natives is no gain.
Totals only (`results/ompal_teacher_ear.json`).

    OMPAL_EDGES=<cache.pkl> python -I ompal_teacher_ear.py <layout dir> <aligned.jsonl> <labels.json> <cvgate.pkl> [workers]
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

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
from careful_third import with_dip  # noqa: E402
from citation_eval import AppJudge  # noqa: E402
from cv_gate_eval import speaker_pass  # noqa: E402
from cv_tone_judge import features, judged_syllables  # noqa: E402
from ompal_eval import APP, auc, tone_tokens  # noqa: E402

RATES = (0.03, 0.05, 0.1)
RESULTS = HERE / "results" / "ompal_teacher_ear.json"


def edge_tokens(root: Path, aligned: Path, labels: dict, workers: int):
    cache = Path(os.environ.get("OMPAL_EDGES", ""))
    if cache.name and cache.exists():
        return pickle.loads(cache.read_bytes())
    by = defaultdict(list)
    for u in (json.loads(l) for l in aligned.open()):
        lab = labels.get(u["utt"][:-4])
        if lab and len(lab["syllables"]) == len(u["syllables"]):
            by[u["spk"]].append(u)
    with ProcessPoolExecutor(workers) as ex:
        ranges = {s: rg for s, rg, _ in ex.map(speaker_pass, [(s, us, root) for s, us in by.items()]) if rg}
        tokens = [t for ts in ex.map(tone_tokens, [(s, by[s], root, ranges[s]) for s in sorted(ranges)]) for t in ts]
    if cache.name:
        cache.write_bytes(pickle.dumps((ranges, tokens)))
    return ranges, tokens


def row(judge: AppJudge, nz, tones, k, place):
    """(gate score, layer inputs, judge features) for syllable k."""
    said = E.surface(tones)
    f = features(nz, tones, k, place)
    p = judge.chances(f)
    want = with_dip(p[said[k]], nz[k].levels, said[k])
    logs = np.log(np.maximum([p[t] for t in judge.tones], 1e-6))
    hot = np.array([said[k] == t for t in judge.tones], float)
    lw = np.log(max(want, 1e-6))
    layer = np.concatenate([logs, hot, np.outer(hot, logs).ravel(), [lw]])
    return -lw, layer, np.array(f, float)


def models():
    from sklearn.ensemble import HistGradientBoostingClassifier
    from sklearn.linear_model import LogisticRegression
    from sklearn.pipeline import make_pipeline
    from sklearn.preprocessing import StandardScaler
    return {"calibrated": lambda: make_pipeline(StandardScaler(), LogisticRegression(C=0.3, max_iter=2000)),
            "full": lambda: HistGradientBoostingClassifier(max_iter=250, learning_rate=0.05, max_leaf_nodes=15,
                                                           l2_regularization=1.0, random_state=0)}


def caught(wrong, right, rate):
    line = np.quantile(right, 1 - rate)           # scores: higher = more likely wrong
    return float(np.mean(wrong > line)), float(line)


def main():
    root, aligned, labels = Path(sys.argv[1]), Path(sys.argv[2]), json.loads(Path(sys.argv[3]).read_text())
    cv_cache, workers = Path(sys.argv[4]), int(sys.argv[5]) if len(sys.argv) > 5 else 4
    ranges, tokens = edge_tokens(root, aligned, labels, workers)
    judge = AppJudge(APP / "ToneJudge.json")
    X, F, G, y, spk, natives = [], [], [], [], [], []
    for t in tokens:
        lab = labels[t["utt"]]
        nz = E.normalize(t["take"], ranges[t["spk"]])
        said = E.surface(t["tones"])
        for k in judged_syllables(t["tones"], said):
            g, layer, f = row(judge, nz, t["tones"], k, t["pos"])
            if lab["native"]:
                natives.append((g, layer, f))
                continue
            share = lab["syllables"][t["first"] + k]["tone"]
            if 0 < share < 2 / 3:
                continue
            G.append(g); X.append(layer); F.append(f); y.append(share >= 2 / 3); spk.append(t["spk"])
    G, X, F, y, spk = np.array(G), np.array(X), np.array(F), np.array(y), np.array(spk)
    XF = np.hstack([X, F])
    print(f"learner syllables {len(y)} (teacher-wrong {y.sum()}), learners {len(set(spk))}, native syllables {len(natives)}")
    # out-of-fold scores, folds by learner
    learners = np.array(sorted(set(spk)))
    rng = np.random.default_rng(3)
    fold_of = dict(zip(rng.permutation(learners), np.arange(len(learners)) % 5))
    fold = np.array([fold_of[s] for s in spk])
    scores = {"judge": G}
    for name, make in models().items():
        inputs = X if name == "calibrated" else XF
        out = np.zeros(len(y))
        for f in range(5):
            m = make().fit(inputs[fold != f], y[fold != f])
            out[fold == f] = m.predict_proba(inputs[fold == f])[:, 1]
        scores[name] = out
    result = dict(learner_syllables=int(len(y)), teacher_wrong=int(y.sum()), learners=int(len(learners)))
    for name, s in scores.items():
        r = dict(auc=auc(s[y], s[~y]))
        for rate in RATES:
            r[f"caught_at_{rate}"] = caught(s[y], s[~y], rate)[0]
        result[name] = r
        print(f"{name:10s} AUC {r['auc']:.3f}  " + "  ".join(f"right {int(100 * q)}% → wrong {100 * r[f'caught_at_{q}']:.1f}%"
                                                         for q in RATES), flush=True)
    # paired bootstrap over learners: layer − judge
    by = defaultdict(list)
    for i, s in enumerate(spk):
        by[s].append(i)
    draws = defaultdict(list)
    for _ in range(300):
        idx = np.concatenate([by[s] for s in rng.choice(learners, len(learners), replace=True)])
        yy = y[idx]
        base = (auc(G[idx][yy], G[idx][~yy]), caught(G[idx][yy], G[idx][~yy], 0.03)[0])
        for name in models():
            s = scores[name][idx]
            draws[name].append((auc(s[yy], s[~yy]) - base[0], caught(s[yy], s[~yy], 0.03)[0] - base[1]))
    for name, d in draws.items():
        d = np.array(d)
        result[name]["vs_judge_ci"] = dict(auc=np.quantile(d[:, 0], [0.025, 0.975]).tolist(),
                                           caught_3pct=np.quantile(d[:, 1], [0.025, 0.975]).tolist())
        print(f"{name} − judge, 95 %: AUC {np.round(result[name]['vs_judge_ci']['auc'], 4)}"
              f"  caught at 3 % {np.round(100 * np.array(result[name]['vs_judge_ci']['caught_3pct']), 1)} pt")
    # layers learned on every learner, put on natives at the learners' lines
    fitted = {name: make().fit(X if name == "calibrated" else XF, y) for name, make in models().items()}
    cv_rows = cv_native_rows(judge, cv_cache)
    for name in scores:
        s_right = scores[name][~y]
        for who, rows in (("ompal_natives", natives), ("cv_taiwanese_words", cv_rows)):
            if name == "judge":
                s = np.array([g for g, _, _ in rows])
            else:
                inputs = np.array([l for _, l, _ in rows]) if name == "calibrated" else \
                    np.array([np.concatenate([l, f]) for _, l, f in rows])
                s = fitted[name].predict_proba(inputs)[:, 1]
            result[name][who] = {str(rate): float(np.mean(s > np.quantile(s_right, 1 - rate))) for rate in RATES}
            print(f"{name:10s} {who:20s} stopped at the learners' 3/5/10 % lines: " +
                  " / ".join(f"{100 * result[name][who][str(r)]:.1f}%" for r in RATES), flush=True)
    # the fair view: each score with its own line, set so that the same share of Taiwanese natives' syllables is stopped
    cv_scores = {"judge": np.array([g for g, _, _ in cv_rows]),
                 "calibrated": fitted["calibrated"].predict_proba(np.array([l for _, l, _ in cv_rows]))[:, 1],
                 "full": fitted["full"].predict_proba(np.array([np.concatenate([l, f]) for _, l, f in cv_rows]))[:, 1]}
    for name, s in scores.items():
        result[name]["same_native_rate"] = {}
        for rate in (0.02, 0.05, 0.1):
            line = np.quantile(cv_scores[name], 1 - rate)
            r = dict(teacher_wrong=float(np.mean(s[y] > line)), teacher_right=float(np.mean(s[~y] > line)))
            result[name]["same_native_rate"][str(rate)] = r
            print(f"{name:10s} Taiwanese natives stopped {100 * rate:3.0f}% → teacher-wrong {100 * r['teacher_wrong']:5.1f}%"
                  f"  teacher-right {100 * r['teacher_right']:5.1f}%", flush=True)
    RESULTS.parent.mkdir(exist_ok=True)
    RESULTS.write_text(json.dumps(result, ensure_ascii=False, indent=1))


def cv_native_rows(judge: AppJudge, cache: Path, limit: int = 20_000):
    """Taiwanese natives' words as they said them (`cv_gate_eval` records: the take, not its variants), each speaker's
    range. The app's judge learned from these speakers, so its own false stops here are lower than on new natives."""
    data = pickle.loads(cache.read_bytes())
    records, ranges = data["records"], data["ranges"]
    rng = np.random.default_rng(5)
    out = []
    for i in rng.permutation(len(records)):
        t = records[i]
        if t["spk"] not in ranges or t.get("take") is None or len(t["take"].syllables) != len(t["tones"]):
            continue
        nz = E.normalize(t["take"], ranges[t["spk"]])
        said = E.surface(t["tones"])
        for k in judged_syllables(t["tones"], said):
            out.append(row(judge, nz, t["tones"], k, t["pos"]))
        if len(out) >= limit:
            break
    return out


if __name__ == "__main__":
    main()
