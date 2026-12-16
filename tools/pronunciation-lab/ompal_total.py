"""Does the app's one number for a spoken sentence (ネイティブ度) follow teachers' ratings of real learners? (2026-12-09, OMPAL)

The app's total (`SentenceResultPlan.total`) is a weighted mean of what the phone measures: 通じる度 .20, 声調 .25,
子音・母音 .25, 速さ .15, 間 .15 — Claude's choice of weights. Here each part is made as the phone makes it:

- 声調 / 子音 / 母音: the means of the sentence through the phone's own chain (`ompal_align_lab.py rescore`), put on
  `SentenceAccuracyNorms`' scales;
- 速さ / 間: `sentence_score.from_voice` on the recording (the rules `SentenceProsody` follows), scored as
  `SentenceNorms.results` does.
- 通じる度 needs the iPhone's recogniser and cannot be made here: the total is the weighted mean of the other four
  (the app does the same when the phone cannot recognise speech).

Reported: the rank correlation (Spearman) of each part and of the total with the teachers' accuracy, fluency and
prosody ratings and their mean (all sentences / inside the same text / per learner), the same for equal weights and
for the accuracy parts alone, and what natives and learners at each rating get. The clips stay in the lab (CC BY 4.0,
OMPAL); only totals leave it.

    OMPAL_MID=<mid tokens.pkl> python -I ompal_total.py <labels.json> <aligned.jsonl> <sentences cache.pkl> <app cache.pkl> <sentence judge.json>
"""
import json
import os
import pickle
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from ompal_sentence_accuracy import spearman, tone_means, within  # noqa: E402

RESULTS = HERE / "results" / "ompal_total.json"
RATINGS = ["accuracy", "fluency", "prosody"]

# SentenceAccuracyNorms (the app)
TONE = [(-3.06, 0), (-1.86, 60), (-1.46, 80), (-1.20, 100)]
INITIAL = [(-2.31, 0), (-1.10, 40), (-0.49, 60), (-0.33, 80), (-0.019, 100)]
FINAL = [(-1.96, 0), (-1.13, 40), (-0.71, 60), (-0.42, 80), (-0.038, 100)]
# SentenceNorms (the app)
RATE = [3.353, 3.604, 4.0, 4.636, 5.304, 6.131, 7.005]
PAUSES95 = 0.083
WEIGHTS = dict(tone=0.25, sound=0.25, speed=0.15, pauses=0.15)      # 通じる度 (.20) left out: no recogniser here


def scale(value: float, steps) -> int:
    if value <= steps[0][0]:
        return round(steps[0][1])
    if value >= steps[-1][0]:
        return round(steps[-1][1])
    for (a, sa), (b, sb) in zip(steps, steps[1:]):
        if value < b:
            return int(np.floor(sa + (sb - sa) * (value - a) / (b - a) + 0.5))
    return round(steps[-1][1])


def low_side(value: float, table, zero: float) -> int:
    p5, p25 = table[0], table[2]
    if value >= p25:
        return 100
    if value >= p5:
        return int(np.floor(70 + 30 * (value - p5) / (p25 - p5) + 0.5))
    return max(0, int(np.floor(70 * (value - zero) / (p5 - zero) + 0.5)))


def pause_score(per_syllable: float, syllables: int) -> int:
    pauses = int(round(per_syllable * syllables))
    extra = max(0, pauses - int(np.floor(PAUSES95 * syllables)))
    return max(0, 100 - 25 * extra)


def utterances(aligned: Path, labels: dict, rows: list) -> list:
    """The cache's rows have no utterance id: they were made in the order of `ompal_sentences.measure` (speakers as
    they come in the file, their sentences of four syllables or more in order). Put the ids back and check each row's
    text and ratings against the labels."""
    by = defaultdict(list)
    for line in aligned.open():
        u = json.loads(line)
        by[u["spk"]].append(u)
    order = [u for us in by.values() for u in us if len(u["syllables"]) >= 4 and u["utt"][:-4] in labels]
    assert len(order) == len(rows), (len(order), len(rows))
    out = []
    for u, r in zip(order, rows):
        lab = labels[u["utt"][:-4]]
        assert lab["text"] == r["text"] and lab["native"] == r["native"], u["utt"]
        assert all(lab.get(k) == r["ratings"][k] for k in RATINGS), u["utt"]
        out.append((u["utt"][:-4], len(u["syllables"])))
    return out


def main():
    labels = json.loads(Path(sys.argv[1]).read_text())
    rows = pickle.loads(Path(sys.argv[3]).read_bytes())
    ids = utterances(Path(sys.argv[2]), labels, rows)
    app = {u: v for u, v in pickle.loads(Path(sys.argv[4]).read_bytes()).items() if v is not None}
    ranges, _ = pickle.loads(Path(os.environ["OMPAL_MID"]).read_bytes())
    tones = tone_means(Path(sys.argv[5]), ranges, [t for v in app.values() for t in v["tokens"] if t["spk"] in ranges])

    def ear(u, part):
        v = [lp for _, p, lp, _ in app[u]["ears"] if p == part]
        return float(np.mean(v)) if v else None

    sents = []
    for (u, n), r in zip(ids, rows):
        m = r["m"]
        if u not in app or u not in tones or "voice_rate" not in m or "voice_pauses_per_syl" not in m:
            continue
        ini, fin = ear(u, "initial"), ear(u, "final")
        if ini is None or fin is None or any(r["ratings"][k] is None for k in RATINGS):
            continue
        tone = scale(float(np.mean(tones[u])), TONE)
        consonant, vowel = scale(ini, INITIAL), scale(fin, FINAL)
        parts = dict(tone=tone, sound=int(np.floor((consonant + vowel) / 2 + 0.5)),
                     speed=low_side(m["voice_rate"], RATE, 2.0), pauses=pause_score(m["voice_pauses_per_syl"], n))
        total = sum(parts[k] * w for k, w in WEIGHTS.items()) / sum(WEIGHTS.values())
        sents.append(dict(utt=u, native=r["native"], text=r["text"], speaker=labels[u]["speaker"], ratings=r["ratings"],
                          parts=parts, total=int(np.floor(total + 0.5)),
                          equal=float(np.mean(list(parts.values()))),
                          accuracy_only=(parts["tone"] + parts["sound"]) / 2,
                          fluency_only=(parts["speed"] + parts["pauses"]) / 2))
    learners = [s for s in sents if not s["native"]]
    natives = [s for s in sents if s["native"]]
    print(f"{len(learners)} learner sentences, {len(natives)} native ones")
    for s in learners:
        s["ratings"]["overall"] = float(np.mean([s["ratings"][k] for k in RATINGS]))
    texts = [s["text"] for s in learners]
    out = dict(learner_sentences=len(learners), native_sentences=len(natives), weights=WEIGHTS, spearman={},
               per_learner={})

    def series(name):
        return [s["parts"][name] if name in WEIGHTS else s[name] for s in learners]

    names = list(WEIGHTS) + ["total", "equal", "accuracy_only", "fluency_only"]
    print("\n Spearman with the teachers' ratings, all sentences / inside the same text")
    print(f"  {'':14s}" + "".join(f"{k:>18s}" for k in RATINGS + ["overall"]))
    for name in names:
        v = series(name)
        out["spearman"][name] = {}
        cells = []
        for k in RATINGS + ["overall"]:
            y = [s["ratings"][k] for s in learners]
            a, b = spearman(v, y), within(v, y, texts)
            out["spearman"][name][k] = dict(all=round(a, 3), within_text=round(b, 3))
            cells.append(f"{a:+.2f} / {b:+.2f}")
        print(f"  {name:14s}" + "".join(f"{c:>18s}" for c in cells))
    # per learner: the mean of each learner's sentences against the mean of the ratings they got
    by = defaultdict(list)
    for s in learners:
        by[s["speaker"]].append(s)
    print(f"\n per learner ({len(by)} learners): the mean of their sentences against the mean rating")
    for name in ("total", "equal", "accuracy_only", "fluency_only"):
        out["per_learner"][name] = {}
        cells = []
        for k in RATINGS + ["overall"]:
            x = [np.mean([s[name] for s in v]) for v in by.values()]
            y = [np.mean([s["ratings"][k] for s in v]) for v in by.values()]
            out["per_learner"][name][k] = round(spearman(x, y), 3)
            cells.append(f"{out['per_learner'][name][k]:+.2f}")
        print(f"  {name:14s}" + "".join(f"{c:>18s}" for c in cells))

    def summary(group):
        t = np.array([s["total"] for s in group])
        return dict(sentences=len(group), p10=float(np.percentile(t, 10)), p25=float(np.percentile(t, 25)),
                    median=float(np.median(t)), p75=float(np.percentile(t, 75)),
                    parts={k: float(np.median([s["parts"][k] for s in group])) for k in WEIGHTS})
    out["natives"] = summary(natives)
    print("\n the total by who read it (10th / 25th / median / 75th percentile; medians of the parts)")
    print(f"  natives        {out['natives']}")
    out["by_overall"] = {}
    for lo, hi, name in ((4.5, 5.01, "4.5–5"), (4.0, 4.5, "4–4.5"), (3.5, 4.0, "3.5–4"), (3.0, 3.5, "3–3.5"), (0, 3.0, "under 3")):
        g = [s for s in learners if lo <= s["ratings"]["overall"] < hi]
        if g:
            out["by_overall"][name] = summary(g)
            print(f"  rated {name:8s} {out['by_overall'][name]}")
    # how often a learner's sentence outscores the median native, by rating: 100 should mean 「ほぼネイティブ」
    med = out["natives"]["median"]
    out["at_or_over_native_median"] = {name: round(float(np.mean([s["total"] >= med for s in learners
                                                                    if lo <= s["ratings"]["overall"] < hi])), 3)
                                       for lo, hi, name in ((4.5, 5.01, "4.5–5"), (3.5, 4.5, "3.5–4.5"), (0, 3.5, "under 3.5"))}
    print(f"\n learners' sentences at or over the natives' median total ({med:.0f}):", out["at_or_over_native_median"])
    RESULTS.parent.mkdir(exist_ok=True)
    RESULTS.write_text(json.dumps(out, ensure_ascii=False, indent=1) + "\n")


if __name__ == "__main__":
    main()
