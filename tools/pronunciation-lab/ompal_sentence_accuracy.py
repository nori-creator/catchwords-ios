"""Do the app's syllable judgments, added up over a read sentence, follow the teachers' accuracy rating? (2026-12-08)

OMPAL (CC BY 4.0) gives every learner sentence a 1–5 accuracy rating from three teachers, and marks every syllable's
tone, consonant and vowel. A sentence-reading practice needs a 正確さ (accuracy) number that moves with that rating.
Per sentence, from what the app can measure:
- tones: the sentence judge (`weights/SentenceToneJudge.json`, `sentence_judge.py`) on stretches of three
  (`ompal_eval.tones-mid` tokens) — the mean log chance of the right tone, and the share of syllables under 0.02;
- consonants and vowels: the AI ear (`PhoneEar.json`) — the mean log chance of the wanted initial / final, and the
  share it would name as another sound (`PhoneEar.Verdict.named`'s rule as in `ompal_eval.phones`).
Spearman with the teachers' accuracy rating (learners only), within the same sentence text too (so the text's own
difficulty does not carry it), and the same for the teachers' own syllable error share (the ceiling). Totals only
(`results/ompal_sentence_accuracy.json`).

    OMPAL_EAR=<ear cache.pkl> python -I ompal_sentence_accuracy.py ear <layout dir> <aligned.jsonl> <labels.json> <hubert dir>
    OMPAL_EAR=<ear cache.pkl> OMPAL_MID=<mid tokens.pkl> python -I ompal_sentence_accuracy.py score <labels.json> <judge.json>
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
from ompal_eval import APP, MIX_UPS_EXTRA, TWINS, AppEar  # noqa: E402

RESULTS = HERE / "results" / "ompal_sentence_accuracy.json"


def ear_pass(root: Path, aligned: Path, labels: dict, hubert_dir: Path) -> dict:
    """utt → [(syllable index, part, log chance wanted, named?)] for every syllable the ear has a class for."""
    import phone_ai as P
    from cv_gate_eval import load
    from tone_ai import hubert_runner, thirds
    ear = AppEar(APP / "PhoneEar.json")
    run = hubert_runner(hubert_dir)
    usual = defaultdict(set)
    for w, s in list(P.INITIAL_PAIRS) + list(P.FINAL_PAIRS) + MIX_UPS_EXTRA:
        usual[w].add(s)

    def twin(a, b):
        return a == b or frozenset((a, b)) in TWINS
    out = {}
    utts = [json.loads(l) for l in aligned.open()]
    for n, u in enumerate(utts):
        name = u["utt"][:-4]
        if name not in labels or len(labels[name]["syllables"]) != len(u["syllables"]):
            continue
        x = load(root / "test" / "wav" / u["spk"] / u["utt"])
        frames = run(x)[4]
        centers = 0.02 * np.arange(len(frames)) + 0.0125
        rows = []
        for k, s in enumerate(u["syllables"]):
            sel = np.where((centers >= s["start"]) & (centers < s["end"]))[0]
            if len(sel) < 2:
                continue
            v = thirds(frames[sel])
            ini, fin = P.split(s["pinyin"])
            for part, want in (("initial", ini), ("final", fin)):
                h = ear.heads[part]
                if want not in h["classes"]:
                    continue
                i = h["classes"].index(want)
                line = h["lines"][i]
                if line is None:
                    continue
                lp = ear.logp(part, v)
                heard = h["classes"][int(lp.argmax())]
                named = lp[i] < line and heard != want and not twin(want, heard) and \
                    (any(twin(t, heard) for t in usual[want]) or lp[int(lp.argmax())] - lp[i] >= 5.0)
                rows.append((k, part, float(lp[i]), bool(named)))
        out[name] = rows
        if n % 300 == 0:
            print(n, "of", len(utts), flush=True)
    return out


def spearman(a, b) -> float:
    ra, rb = np.argsort(np.argsort(a)), np.argsort(np.argsort(b))
    return float(np.corrcoef(ra, rb)[0, 1])


def within(values, ratings, texts) -> float:
    """Spearman after taking out each sentence text's mean (rank-based, the same text read by many learners)."""
    v, r = np.argsort(np.argsort(values)).astype(float), np.argsort(np.argsort(ratings)).astype(float)
    by = defaultdict(list)
    for i, t in enumerate(texts):
        by[t].append(i)
    for idx in by.values():
        v[idx] -= v[idx].mean()
        r[idx] -= r[idx].mean()
    return float(np.corrcoef(v, r)[0, 1])


def score(labels: dict, judge_path: Path):
    ears = pickle.loads(Path(os.environ["OMPAL_EAR"]).read_bytes())
    ranges, tokens = pickle.loads(Path(os.environ["OMPAL_MID"]).read_bytes())
    judge = AppJudge(judge_path)
    tone = defaultdict(list)
    for t in tokens:
        nz = E.normalize(t["take"], ranges[t["spk"]])
        said = E.surface(t["tones"])
        for k in judged_syllables(t["tones"], said):
            if k == len(said) - 1 and said[k] == 3 and t["after"] == 3:
                continue
            p = judge.chances(features(nz, t["tones"], k))[said[k]]
            tone[t["utt"]].append(float(np.log(max(p, 1e-6))))
    feats = defaultdict(dict)
    for utt, lab in labels.items():
        if utt not in tone or utt not in ears:
            continue
        lp_t = np.array(tone[utt])
        ear = ears[utt]
        ini = [lp for _, part, lp, _ in ear if part == "initial"]
        fin = [lp for _, part, lp, _ in ear if part == "final"]
        named = [nm for _, _, _, nm in ear]
        f = feats[utt]
        f["tone_mean"] = float(lp_t.mean()) if len(lp_t) else np.nan
        f["tone_off"] = -float(np.mean(lp_t < np.log(0.02))) if len(lp_t) else np.nan
        f["initial_mean"] = float(np.mean(ini)) if ini else np.nan
        f["final_mean"] = float(np.mean(fin)) if fin else np.nan
        f["named"] = -float(np.mean(named)) if named else np.nan
        f["all"] = np.nan
        syl = lab["syllables"]
        f["teachers_errors"] = -float(np.mean([max(s["tone"], s["consonant"], s["vowel"]) >= 2 / 3 for s in syl]))
    rows = [(u, f) for u, f in feats.items() if not labels[u]["native"] and labels[u].get("accuracy") is not None
            and not any(np.isnan(v) for k, v in f.items() if k != "all")]
    # a simple sum: each measure as a rank among learners' sentences, averaged (no fitting)
    keys = ["tone_mean", "initial_mean", "final_mean"]
    ranks = {k: np.argsort(np.argsort([f[k] for _, f in rows])) / len(rows) for k in keys}
    for i, (_, f) in enumerate(rows):
        f["all"] = float(np.mean([ranks[k][i] for k in keys]))
    acc = np.array([labels[u]["accuracy"] for u, _ in rows])
    texts = [labels[u]["text"] for u, _ in rows]
    result = dict(sentences=len(rows))
    print(f"learner sentences {len(rows)}; Spearman with the teachers' accuracy rating (all / within the same text):")
    for k in ("tone_mean", "tone_off", "initial_mean", "final_mean", "named", "all", "teachers_errors"):
        v = np.array([f[k] for _, f in rows])
        result[k] = dict(spearman=spearman(v, acc), within_text=within(v, acc, texts))
        print(f"  {k:16s} {result[k]['spearman']:+.3f} / {result[k]['within_text']:+.3f}")
    # natives vs learners on the combined measure is not comparable (ranks are among learners); report tone_mean
    nat = [f["tone_mean"] for u, f in feats.items() if labels[u]["native"] and not np.isnan(f["tone_mean"])]
    lrn = [f["tone_mean"] for _, f in rows]
    result["tone_mean_natives_vs_learners_median"] = [float(np.median(nat)), float(np.median(lrn))]
    RESULTS.parent.mkdir(exist_ok=True)
    RESULTS.write_text(json.dumps(result, ensure_ascii=False, indent=1))


def main():
    if sys.argv[1] == "ear":
        labels = json.loads(Path(sys.argv[4]).read_text())
        out = ear_pass(Path(sys.argv[2]), Path(sys.argv[3]), labels, Path(sys.argv[5]))
        Path(os.environ["OMPAL_EAR"]).write_bytes(pickle.dumps(out))
    elif sys.argv[1] == "score":
        score(json.loads(Path(sys.argv[2]).read_text()), Path(sys.argv[3]))


if __name__ == "__main__":
    main()
