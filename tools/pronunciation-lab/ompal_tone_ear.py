"""Does the AI ear (HuBERT) hearing the tone add to the pitch judge on real learners? (OMPAL, 2026-12-08)

The tone judge reads the pitch only (`ToneJudge.swift`, `weights/SentenceToneJudge.json`). The AI ear already on the
test build (chinese-hubert-base cut at layer 10, `PhoneEar`) also hears the voice quality, creak and the length, which
a learner's wrong tone can change. Here a small tone head is learned on the AI ear's layer 10 from Taiwanese natives
only (Common Voice zh-TW, born in Taiwan, `cvtw_features.npz` of `tone_ai.extract`; 一 and 不 and the 3rd before a
3rd left out), and tried on OMPAL learners against the teachers' tone marks (OMPAL is in no training):
the pitch judge alone, the AI ear alone, and both (the mean of their log chances — fixed before looking, weights only as
a reported variant). The head sees the whole syllable, so it can lean on which syllable it is (the morph test in the
README: 42–80 %); on real learners that shows as a lower AUC, not a higher one. Totals only
(`results/ompal_tone_ear.json`).

    python -I ompal_tone_ear.py head <cvtw_features.npz> <head.npz>
    OMPAL_TONE_EAR=<cache.pkl> python -I ompal_tone_ear.py ear <layout dir> <aligned.jsonl> <labels.json> <hubert dir>
    OMPAL_TONE_EAR=<cache.pkl> OMPAL_MID=<mid tokens.pkl> python -I ompal_tone_ear.py score <labels.json> <head.npz> <sentence judge.json>
    OMPAL_TONE_EAR=<cache.pkl> OMPAL_EDGES=<edge tokens.pkl> python -I ompal_tone_ear.py score-edges <labels.json> <head.npz> <ToneJudge.json>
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
from citation_eval import AppJudge  # noqa: E402
from cv_tone_judge import features, judged_syllables  # noqa: E402
from ompal_eval import auc  # noqa: E402

RESULTS = HERE / "results" / "ompal_tone_ear.json"
TONES = [1, 2, 3, 4, 5]


def head(features_path: Path, out: Path):
    from sklearn.linear_model import LogisticRegression
    d = np.load(features_path)
    keep = np.array([c not in "一不" for c in d["char"]])
    X = d["hubert10"][keep].astype(np.float32)
    y = d["tone"][keep]
    spk = d["spk"][keep]
    mean, scale = X.mean(0), X.std(0) + 1e-6
    Z = (X - mean) / scale
    # a check on held-out Taiwanese speakers first (every 5th speaker), then the head on everyone
    speakers = sorted(set(spk))
    test = np.isin(spk, speakers[::5])
    m = LogisticRegression(C=0.05, max_iter=2000).fit(Z[~test], y[~test])
    print(f"held-out natives: top tone right {np.mean(m.predict(Z[test]) == y[test]):.3f} ({test.sum()} syllables)")
    m = LogisticRegression(C=0.05, max_iter=2000).fit(Z, y)
    np.savez(out, mean=mean, scale=scale, coef=m.coef_, intercept=m.intercept_, classes=m.classes_)
    print("saved", out, X.shape)


def ear(root: Path, aligned: Path, labels: dict, hubert_dir: Path) -> dict:
    """(utt, syllable index) → layer-10 thirds, as `tone_ai.extract` cuts them."""
    from cv_gate_eval import load
    from tone_ai import hubert_runner, thirds
    run = hubert_runner(hubert_dir)
    out = {}
    utts = [json.loads(l) for l in aligned.open()]
    for n, u in enumerate(utts):
        name = u["utt"][:-4]
        if name not in labels or len(labels[name]["syllables"]) != len(u["syllables"]):
            continue
        frames = run(load(root / "test" / "wav" / u["spk"] / u["utt"]))[4]
        centers = 0.02 * np.arange(len(frames)) + 0.0125
        for k, s in enumerate(u["syllables"]):
            sel = np.where((centers >= s["start"]) & (centers < s["end"]))[0]
            if len(sel) >= 2:
                out[(name, k)] = thirds(frames[sel]).astype(np.float16)
        if n % 300 == 0:
            print(n, "of", len(utts), flush=True)
    return out


def ear_chances(h, v: np.ndarray) -> np.ndarray:
    z = (v.astype(np.float32) - h["mean"]) / h["scale"]
    s = h["coef"] @ z + h["intercept"]
    e = np.exp(s - s.max())
    return e / e.sum()


def catch_at(arr: dict, rate: float, lowest_native: np.ndarray | None = None) -> dict:
    line = float(np.quantile(arr["learner_right"], rate))
    out = dict(line=line, wrong=float(np.mean(arr["learner_wrong"] < line)),
               native=float(np.mean(arr["native"] < line)))
    return out


def score(labels: dict, head_path: Path, judge_path: Path):
    thirds_by = pickle.loads(Path(os.environ["OMPAL_TONE_EAR"]).read_bytes())
    ranges, tokens = pickle.loads(Path(os.environ["OMPAL_MID"]).read_bytes())
    h = dict(np.load(head_path))
    classes = list(h["classes"])
    judge = AppJudge(judge_path)
    pitch = defaultdict(list)       # (utt, index) → log chance of the said tone, over the stretches it is judged in
    said_of = {}
    for t in tokens:
        nz = E.normalize(t["take"], ranges[t["spk"]])
        said = E.surface(t["tones"])
        for k in judged_syllables(t["tones"], said):
            if k == len(said) - 1 and said[k] == 3 and t["after"] == 3:
                continue
            key = (t["utt"], t["first"] + k)
            pitch[key].append(np.log(max(judge.chances(features(nz, t["tones"], k))[said[k]], 1e-6)))
            said_of[key] = said[k]
    rows = []                        # (group, speaker, log pitch, log ear)
    for key, lps in pitch.items():
        if key not in thirds_by or said_of[key] not in classes:
            continue
        lab = labels[key[0]]
        share = lab["syllables"][key[1]]["tone"]
        group = ("native" if lab["native"] else "learner_right" if share == 0
                 else "learner_wrong" if share >= 2 / 3 else "learner_split")
        p_ear = ear_chances(h, thirds_by[key])[classes.index(said_of[key])]
        seg = lab["syllables"][key[1]]
        rows.append((group, lab["speaker"], float(np.mean(lps)), float(np.log(max(p_ear, 1e-6))),
                     seg["consonant"] == 0 and seg["vowel"] == 0, said_of[key]))
    print("syllables:", {g: sum(r[0] == g for r in rows) for g in ("learner_right", "learner_wrong", "learner_split", "native")})
    result = {}
    variants = {"pitch judge": (1.0, 0.0), "AI ear": (0.0, 1.0), "both (mean of logs)": (0.5, 0.5),
                "both, pitch 0.75": (0.75, 0.25), "both, pitch 0.25": (0.25, 0.75)}

    def arrays(w, only=lambda r: True):
        g = defaultdict(list)
        for r in rows:
            if only(r):
                g[r[0]].append(w[0] * r[2] + w[1] * r[3])
        return {k: np.array(v) for k, v in g.items()}
    # the AI ear also reacts to a wrong consonant or vowel: the same, on syllables whose consonant and vowel the
    # teachers all marked right (natives kept whole)
    result["segments_right_only"] = {}
    for name, w in variants.items():
        arr = arrays(w, lambda r: r[4] or r[0] == "native")
        out = dict(n={k: len(v) for k, v in arr.items()}, auc=auc(-arr["learner_wrong"], -arr["learner_right"]),
                   at_right_3=catch_at(arr, 0.03))
        result["segments_right_only"][name] = out
        print(f"[consonant+vowel right] {name:22s} AUC {out['auc']:.3f}  teacher-right 3%: wrong "
              f"{100 * out['at_right_3']['wrong']:.1f}% natives {100 * out['at_right_3']['native']:.1f}%  n {out['n']}")
    # by the tone that should be said
    result["by_tone"] = {}
    for tone in TONES:
        result["by_tone"][tone] = {}
        for name in ("pitch judge", "AI ear", "both (mean of logs)"):
            arr = arrays(variants[name], lambda r: r[5] == tone)
            if len(arr.get("learner_wrong", [])) < 30:
                continue
            result["by_tone"][tone][name] = dict(auc=auc(-arr["learner_wrong"], -arr["learner_right"]),
                                                 wrong=len(arr["learner_wrong"]))
        print("tone", tone, {k: round(v["auc"], 3) for k, v in result["by_tone"][tone].items()})
    for name, w in variants.items():
        arr = arrays(w)
        out = dict(auc=auc(-arr["learner_wrong"], -arr["learner_right"]),
                   at_right_3=catch_at(arr, 0.03), at_right_5=catch_at(arr, 0.05))
        # the same share of natives' syllables stopped (2 %)
        line = float(np.quantile(arr["native"], 0.02))
        out["at_native_2"] = dict(line=line, wrong=float(np.mean(arr["learner_wrong"] < line)),
                                  right=float(np.mean(arr["learner_right"] < line)))
        result[name] = out
        print(f"{name:22s} AUC {out['auc']:.3f}  teacher-right 3%: wrong {100 * out['at_right_3']['wrong']:.1f}% "
              f"natives {100 * out['at_right_3']['native']:.1f}%  | natives 2%: wrong {100 * out['at_native_2']['wrong']:.1f}% "
              f"right {100 * out['at_native_2']['right']:.1f}%")
    # learners resampled (paired): both − pitch judge
    spk = sorted({r[1] for r in rows if r[0] != "native"})
    by = defaultdict(list)
    for r in rows:
        by[r[1]].append(r)
    rng = np.random.default_rng(7)
    diffs = []
    for _ in range(300):
        pick = rng.choice(spk, len(spk))
        sub = [r for s in pick for r in by[s]]
        a = {g: np.array([x[2] for x in sub if x[0] == g]) for g in ("learner_right", "learner_wrong")}
        b = {g: np.array([0.5 * x[2] + 0.5 * x[3] for x in sub if x[0] == g]) for g in ("learner_right", "learner_wrong")}
        diffs.append(auc(-b["learner_wrong"], -b["learner_right"]) - auc(-a["learner_wrong"], -a["learner_right"]))
    lo, hi = np.percentile(diffs, [2.5, 97.5])
    result["both_minus_pitch_auc_95"] = [float(lo), float(hi)]
    print(f"both − pitch judge, AUC: 95% {lo:+.3f} to {hi:+.3f}")
    RESULTS.parent.mkdir(exist_ok=True)
    RESULTS.write_text(json.dumps(result, ensure_ascii=False, indent=1))


def score_edges(labels: dict, head_path: Path, judge_path: Path):
    """The review gate's cut (`ompal_eval.tones`): the first and last 1–3 syllables of each sentence, the app's word
    judge with its place and the dip rule — at the gate's line 0.05 — next to both (the mean of the logs) at the line
    that stops the same share of teacher-right syllables."""
    from careful_third import with_dip
    thirds_by = pickle.loads(Path(os.environ["OMPAL_TONE_EAR"]).read_bytes())
    ranges, tokens = pickle.loads(Path(os.environ["OMPAL_EDGES"]).read_bytes())
    h = dict(np.load(head_path))
    classes = list(h["classes"])
    judge = AppJudge(judge_path)
    rows = []
    for t in tokens:
        nz = E.normalize(t["take"], ranges[t["spk"]])
        said = E.surface(t["tones"])
        for k in judged_syllables(t["tones"], said):
            key = (t["utt"], t["first"] + k)
            if key not in thirds_by or said[k] not in classes:
                continue
            p = judge.chances(features(nz, t["tones"], k, t["pos"]))
            want = with_dip(p[said[k]], nz[k].levels, said[k])
            lab = labels[t["utt"]]
            share = lab["syllables"][key[1]]["tone"]
            group = ("native" if lab["native"] else "learner_right" if share == 0
                     else "learner_wrong" if share >= 2 / 3 else "learner_split")
            ear_p = ear_chances(h, thirds_by[key])[classes.index(said[k])]
            rows.append((group, np.log(max(want, 1e-6)), np.log(max(ear_p, 1e-6))))
    result = {}
    for name, w in (("gate (pitch judge + dip rule)", (1.0, 0.0)), ("AI ear", (0.0, 1.0)),
                    ("both (mean of logs)", (0.5, 0.5))):
        arr = defaultdict(list)
        for g, a, b in rows:
            arr[g].append(w[0] * a + w[1] * b)
        arr = {k: np.array(v) for k, v in arr.items()}
        out = dict(n={k: len(v) for k, v in arr.items()}, auc=auc(-arr["learner_wrong"], -arr["learner_right"]))
        if w == (1.0, 0.0):
            line = np.log(0.05)
            gate_right = float(np.mean(arr["learner_right"] < line))
        else:
            line = float(np.quantile(arr["learner_right"], gate_right))
        out.update(line=float(line), right=float(np.mean(arr["learner_right"] < line)),
                   wrong=float(np.mean(arr["learner_wrong"] < line)), native=float(np.mean(arr["native"] < line)))
        result[name] = out
        print(f"[edges] {name:30s} AUC {out['auc']:.3f}  stops right {100 * out['right']:.1f}%  wrong "
              f"{100 * out['wrong']:.1f}%  natives {100 * out['native']:.1f}%  n {out['n']}")
    return result


def main():
    cmd = sys.argv[1]
    if cmd == "head":
        head(Path(sys.argv[2]), Path(sys.argv[3]))
    elif cmd == "ear":
        labels = json.loads(Path(sys.argv[4]).read_text())
        out = ear(Path(sys.argv[2]), Path(sys.argv[3]), labels, Path(sys.argv[5]))
        Path(os.environ["OMPAL_TONE_EAR"]).write_bytes(pickle.dumps(out))
    elif cmd == "score":
        score(json.loads(Path(sys.argv[2]).read_text()), Path(sys.argv[3]), Path(sys.argv[4]))
    elif cmd == "score-edges":
        out = score_edges(json.loads(Path(sys.argv[2]).read_text()), Path(sys.argv[3]), Path(sys.argv[4]))
        res = json.loads(RESULTS.read_text()) if RESULTS.exists() else {}
        res["gate cut (sentence edges)"] = out
        RESULTS.write_text(json.dumps(res, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
