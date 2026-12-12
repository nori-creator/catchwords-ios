"""Do the app's syllable judgments, added up over a read sentence, follow the teachers' accuracy rating? (2026-12-08)

OMPAL (CC BY 4.0) gives every learner sentence a 1–5 accuracy rating from three teachers, and marks every syllable's
tone, consonant and vowel. A sentence-reading practice needs a 正確さ (accuracy) number that moves with that rating.
Per sentence, from what the app can measure:
- tones: the sentence judge (`weights/SentenceToneJudge.json`, `sentence_judge.py`) on stretches of three
  (`ompal_eval.tones-mid` tokens) — the mean log chance of the right tone, and the share of syllables under 0.02;
- consonants and vowels: the AI ear (`PhoneEar.json`) — the mean log chance of the wanted initial / final, and the
  share it would name as another sound (`PhoneEar.Verdict.named`'s rule as in `ompal_eval.phones`).
Spearman with the teachers' accuracy rating (learners only), within the same sentence text too (so the text's own
difficulty does not carry it), and the same for the teachers' own syllable error share (the ceiling); the app's word
judge for comparison; a combined number (tone, initial and final as ranks among all sentences, averaged — nothing fitted
to the ratings), per sentence and per learner, and where natives' sentences fall on it. Totals only
(`results/ompal_sentence_accuracy.json`).

    OMPAL_EAR=<ear cache.pkl> python -I ompal_sentence_accuracy.py ear <layout dir> <aligned.jsonl> <labels.json> <hubert dir>
    OMPAL_EAR=<ear cache.pkl> OMPAL_MID=<mid tokens.pkl> python -I ompal_sentence_accuracy.py score <labels.json> <sentence judge.json> <word judge.json>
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


def tone_means(judge_path: Path, ranges: dict, tokens: list) -> dict:
    """utt → mean log chance of the right tone over its judged syllables (stretches of three)."""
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
    return {u: v for u, v in tone.items() if v}


def score(labels: dict, judge_path: Path, word_judge_path: Path):
    ears = pickle.loads(Path(os.environ["OMPAL_EAR"]).read_bytes())
    ranges, tokens = pickle.loads(Path(os.environ["OMPAL_MID"]).read_bytes())
    tone = tone_means(judge_path, ranges, tokens)
    word_tone = tone_means(word_judge_path, ranges, tokens)

    def ear(u, part):
        v = [lp for _, p, lp, _ in ears.get(u, []) if p == part]
        return float(np.mean(v)) if v else np.nan
    utts = [u for u in labels if u in tone and u in word_tone and u in ears and labels[u].get("accuracy") is not None
            and not np.isnan(ear(u, "initial")) and not np.isnan(ear(u, "final"))]
    learners = [u for u in utts if not labels[u]["native"]]
    natives = [u for u in utts if labels[u]["native"]]
    everyone = learners + natives
    acc = np.array([labels[u]["accuracy"] for u in learners])
    texts = [labels[u]["text"] for u in learners]
    n = len(learners)
    measures = {
        "tone_mean": [float(np.mean(tone[u])) for u in everyone],
        "tone_mean_word_judge": [float(np.mean(word_tone[u])) for u in everyone],
        "tone_off": [-float(np.mean(np.array(tone[u]) < np.log(0.02))) for u in everyone],
        "initial_mean": [ear(u, "initial") for u in everyone],
        "final_mean": [ear(u, "final") for u in everyone],
        "named": [-float(np.mean([nm for *_, nm in ears[u]])) for u in everyone],
        "teachers_errors": [-float(np.mean([max(s["tone"], s["consonant"], s["vowel"]) >= 2 / 3
                                            for s in labels[u]["syllables"]])) for u in everyone],
    }
    # the combined number: each of tone / initial / final as a rank among everyone (learners and natives), averaged
    # (no fitting to the ratings); tone counted twice as a variant, chosen here, so it is reported, not adopted
    ranks = {k: np.argsort(np.argsort(measures[k])) / len(everyone) for k in ("tone_mean", "initial_mean", "final_mean")}
    measures["combined"] = list((ranks["tone_mean"] + ranks["initial_mean"] + ranks["final_mean"]) / 3)
    measures["combined_tone_twice"] = list((2 * ranks["tone_mean"] + ranks["initial_mean"] + ranks["final_mean"]) / 4)
    result = dict(learner_sentences=n, native_sentences=len(natives), learners=len({labels[u]["speaker"] for u in learners}))
    print(f"learner sentences {n}, native {len(natives)}; Spearman with the teachers' accuracy rating (all / same text):")
    for k, v in measures.items():
        v = np.array(v)
        result[k] = dict(spearman=spearman(v[:n], acc), within_text=within(v[:n], acc, texts))
        print(f"  {k:22s} {result[k]['spearman']:+.3f} / {result[k]['within_text']:+.3f}")
    comb = np.array(measures["combined"])
    by_spk, rate_spk = defaultdict(list), defaultdict(list)
    for i, u in enumerate(learners):
        by_spk[labels[u]["speaker"]].append(comb[i])
        rate_spk[labels[u]["speaker"]].append(labels[u]["accuracy"])
    ks = sorted(by_spk)
    result["combined_per_learner_spearman"] = spearman([np.mean(by_spk[k]) for k in ks], [np.mean(rate_spk[k]) for k in ks])
    print(f"  per learner (mean of their sentences): {result['combined_per_learner_spearman']:+.3f}")
    p10 = float(np.percentile(comb[n:], 10))
    result["combined_natives_median"] = float(np.median(comb[n:]))
    result["by_rating"] = {}
    for a in (2, 3, 4, 5):
        m = (acc >= a - 0.5) & (acc < a + 0.5)
        result["by_rating"][a] = dict(sentences=int(m.sum()), median=float(np.median(comb[:n][m])),
                                      below_native_p10=float(np.mean(comb[:n][m] < p10)))
        print(f"  rating ~{a}: {m.sum()} sentences, median {np.median(comb[:n][m]):.2f}, "
              f"under the natives' 10th percentile {np.mean(comb[:n][m] < p10):.0%}")
    RESULTS.parent.mkdir(exist_ok=True)
    RESULTS.write_text(json.dumps(result, ensure_ascii=False, indent=1))


def main():
    if sys.argv[1] == "ear":
        labels = json.loads(Path(sys.argv[4]).read_text())
        out = ear_pass(Path(sys.argv[2]), Path(sys.argv[3]), labels, Path(sys.argv[5]))
        Path(os.environ["OMPAL_EAR"]).write_bytes(pickle.dumps(out))
    elif sys.argv[1] == "score":
        score(json.loads(Path(sys.argv[2]).read_text()), Path(sys.argv[3]), Path(sys.argv[4]))


if __name__ == "__main__":
    main()
