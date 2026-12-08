"""Breath after a consonant (有気・無気: b/p d/t g/k j/q zh/ch z/c) on real learners: the AI ear and the breath
length against teachers' marks (2026-12-08).

Japanese, like French, has no aspiration contrast; d → t and j → q were the teachers' commonest consonant errors that
the AI ear named on OMPAL (README). Two clues the app has:
- the AI ear (`PhoneEar.json`, HuBERT layer 10 by thirds of the aligned syllable): −log chance of the wanted initial,
  and how much likelier its aspiration twin is (log chance twin − wanted);
- the breath length (`consonants.onset`, the burst to the voice, as `ConsonantMeasure` measures it): longer is more
  aspirated, so the score is the length where an unaspirated one is wanted and minus it where an aspirated one is.
For syllables whose wanted initial has a twin: AUC (teacher-wrong over teacher-right) for each, and a logistic
regression of both (5 folds by learner); natives' share flagged at the line stopping 5 % of teacher-right.
Totals only (`results/ompal_aspiration.json`).

    OMPAL_ASP=<cache.pkl> python -I ompal_aspiration.py <layout dir> <aligned.jsonl> <labels.json> <hubert dir>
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
import consonants as C  # noqa: E402
import engine as E  # noqa: E402
from cv_gate_eval import load  # noqa: E402
from ompal_eval import APP, AppEar, auc  # noqa: E402

PAIRS = {"b": "p", "p": "b", "d": "t", "t": "d", "g": "k", "k": "g", "j": "q", "q": "j", "zh": "ch", "ch": "zh",
         "z": "c", "c": "z"}
ASPIRATED = set("ptkqc") | {"ch"}
RESULTS = HERE / "results" / "ompal_aspiration.json"


def measure(root: Path, aligned: Path, labels: dict, hubert_dir: Path):
    import phone_ai as P
    from tone_ai import hubert_runner, thirds
    ear = AppEar(APP / "PhoneEar.json")
    head = ear.heads["initial"]
    run = hubert_runner(hubert_dir)
    rows = []
    utts = [json.loads(l) for l in aligned.open()]
    for n, u in enumerate(utts):
        name = u["utt"][:-4]
        lab = labels.get(name)
        if not lab or len(lab["syllables"]) != len(u["syllables"]):
            continue
        x = load(root / "test" / "wav" / u["spk"] / u["utt"])
        frames = run(x)[4]
        centers = 0.02 * np.arange(len(frames)) + 0.0125
        yin = E.yin_frames(x)
        voiced = np.array([f.time for f in yin if f.f0 is not None])
        for k, s in enumerate(u["syllables"]):
            ini, _ = P.split(s["pinyin"])
            if ini not in PAIRS or ini not in head["classes"] or PAIRS[ini] not in head["classes"]:
                continue
            sel = np.where((centers >= s["start"]) & (centers < s["end"]))[0]
            if len(sel) < 2:
                continue
            lp = ear.logp("initial", thirds(frames[sel]))
            i, j = head["classes"].index(ini), head["classes"].index(PAIRS[ini])
            inside = voiced[(voiced >= s["start"] + 0.005) & (voiced < s["end"])]
            vot = None
            if len(inside):
                prev_end = u["syllables"][k - 1]["end"] if k else 0.0
                o = C.onset(x, max(prev_end - 0.015, s["start"] - 0.05, 0.0), float(inside[0]))
                vot = o.vot_ms
            rows.append(dict(spk=u["spk"], native=lab["native"], wrong=lab["syllables"][k]["consonant"], ini=ini,
                             ear=float(-lp[i]), twin=float(lp[j] - lp[i]), vot=vot,
                             heard=head["classes"][int(lp.argmax())]))
        if n % 300 == 0:
            print(n, "of", len(utts), flush=True)
    return rows


def main():
    root, aligned, labels = Path(sys.argv[1]), Path(sys.argv[2]), json.loads(Path(sys.argv[3]).read_text())
    cache = Path(os.environ.get("OMPAL_ASP", ""))
    if cache.name and cache.exists():
        rows = pickle.loads(cache.read_bytes())
    else:
        rows = measure(root, aligned, labels, Path(sys.argv[4]))
        if cache.name:
            cache.write_bytes(pickle.dumps(rows))
    rows = [r for r in rows if r["vot"] is not None]
    for r in rows:
        r["breath"] = -r["vot"] if r["ini"] in ASPIRATED else r["vot"]
    learners = [r for r in rows if not r["native"] and (r["wrong"] == 0 or r["wrong"] >= 2 / 3)]
    natives = [r for r in rows if r["native"]]
    y = np.array([r["wrong"] >= 2 / 3 for r in learners])
    print(f"learner syllables {len(y)} (teacher-wrong {y.sum()}), native {len(natives)}")
    result = dict(n=len(y), teacher_wrong=int(y.sum()), natives=len(natives), by_direction={})
    # breath length by group (median ms), to see whether it moves the way the teachers heard
    for asp in (False, True):
        side = [r for r in learners if (r["ini"] in ASPIRATED) == asp]
        right = [r["vot"] for r in side if r["wrong"] == 0]
        wrong = [r["vot"] for r in side if r["wrong"] >= 2 / 3]
        nat = [r["vot"] for r in natives if (r["ini"] in ASPIRATED) == asp]
        key = "aspirated wanted" if asp else "unaspirated wanted"
        yy = np.array([r["wrong"] >= 2 / 3 for r in side])
        d = dict(n_right=len(right), n_wrong=len(wrong), median_ms=dict(right=float(np.median(right)),
                 wrong=float(np.median(wrong)) if wrong else None, natives=float(np.median(nat)) if nat else None))
        for clue in ("ear", "twin", "breath"):
            s = np.array([r[clue] for r in side])
            d[f"auc_{clue}"] = auc(s[yy], s[~yy])
        result["by_direction"][key] = d
        print(f"{key}: breath ms median right {d['median_ms']['right']:.0f} / wrong {d['median_ms']['wrong'] or 0:.0f}"
              f" / natives {d['median_ms']['natives'] or 0:.0f}; AUC ear {d['auc_ear']:.3f} twin {d['auc_twin']:.3f}"
              f" breath {d['auc_breath']:.3f}  (n {len(right)}/{len(wrong)})")
    # both clues together, out of fold by learner
    from sklearn.linear_model import LogisticRegression
    from sklearn.pipeline import make_pipeline
    from sklearn.preprocessing import StandardScaler
    spk = np.array([r["spk"] for r in learners])
    asp = np.array([r["ini"] in ASPIRATED for r in learners], float)
    feats = {"ear": np.column_stack([[r["ear"] for r in learners], [r["twin"] for r in learners]]),
             "breath": np.column_stack([[r["breath"] for r in learners], asp]),
             "ear + breath": np.column_stack([[r["ear"] for r in learners], [r["twin"] for r in learners],
                                              [r["breath"] for r in learners], asp,
                                              asp * np.array([r["breath"] for r in learners])])}
    ids = np.array(sorted(set(spk)))
    fold_of = dict(zip(np.random.default_rng(3).permutation(ids), np.arange(len(ids)) % 5))
    fold = np.array([fold_of[s] for s in spk])
    nat_feats = {"ear": np.column_stack([[r["ear"] for r in natives], [r["twin"] for r in natives]]),
                 "breath": np.column_stack([[r["breath"] for r in natives],
                                            [r["ini"] in ASPIRATED for r in natives]]).astype(float)}
    na = np.array([r["ini"] in ASPIRATED for r in natives], float)
    nb = np.array([r["breath"] for r in natives])
    nat_feats["ear + breath"] = np.column_stack([nat_feats["ear"], nb, na, na * nb])
    result["combined"] = {}
    for name, X in feats.items():
        s = np.zeros(len(y))
        for f in range(5):
            m = make_pipeline(StandardScaler(), LogisticRegression(max_iter=2000)).fit(X[fold != f], y[fold != f])
            s[fold == f] = m.predict_proba(X[fold == f])[:, 1]
        line = np.quantile(s[~y], 0.95)
        full = make_pipeline(StandardScaler(), LogisticRegression(max_iter=2000)).fit(X, y)
        nat = full.predict_proba(nat_feats[name])[:, 1]
        r = dict(auc=auc(s[y], s[~y]), caught_at_5pct=float(np.mean(s[y] > line)), natives_flagged=float(np.mean(nat > line)))
        result["combined"][name] = r
        print(f"  {name:13s} AUC {r['auc']:.3f}  caught at 5 % of teacher-right {100 * r['caught_at_5pct']:.1f}%"
              f"  natives flagged {100 * r['natives_flagged']:.1f}%")
    heard = defaultdict(int)
    for r in learners:
        if r["wrong"] >= 2 / 3:
            heard[f"{r['ini']}->{r['heard']}"] += 1
    result["teacher-wrong: wanted -> the ear's top"] = dict(sorted(heard.items(), key=lambda t: -t[1])[:15])
    RESULTS.parent.mkdir(exist_ok=True)
    RESULTS.write_text(json.dumps(result, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
