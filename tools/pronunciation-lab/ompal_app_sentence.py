"""A read sentence judged the way the phone can: do the numbers still follow the teachers? (2026-12-09)

`ompal_sentence_accuracy.py` found that the mean chance of the right tone (the sentence judge) and of the wanted
consonant and vowel (the AI ear), averaged over a sentence, follow the OMPAL teachers' accuracy rating (+0.57 together)
— with every syllable's time from the lab's large aligner, which the phone does not have. The phone has the AI ear
(Chinese HuBERT, layer 10) and `hubert_align.py`'s small reader of its frames (silence / a syllable's first frame /
inside) with a Viterbi placement of the known number of syllables. Here the whole sentence is judged with those times
only, as the app would:

1. layer-10 frames in windows of at most 8 s (the phone's model takes no more), 2 s of overlap, each window normalised
   by itself, the frames taken from the middle of an overlap;
2. the reader of frames (`ear_all.pkl`, trained on Common Voice zh-TW natives; OMPAL's speakers are all new to it) and
   the placement → each syllable's start and the last one's end, shifted by the frame convention measured there;
3. consonants and vowels: the AI ear's heads (`PhoneEar.json`) on each syllable's frames, as `PhoneEar.swift` does;
4. tones: the sentence cut into stretches of three at those times, each stretch measured by the app's own analyzer and
   judged by the sentence judge (`weights/SentenceToneJudge.json`), the speaker's range from their own speech.

Reported: how close the times are to the lab's on learners and on natives, and Spearman of each number with the
teachers' accuracy rating — next to the same sentences judged with the lab's times. Totals only
(`results/ompal_app_sentence.json`).

    python -I ompal_app_sentence.py extract <layout dir> <aligned.jsonl> <labels.json> <hubert dir> <halign dir> <cache.pkl>
    OMPAL_EAR=<lab ear cache.pkl> OMPAL_MID=<mid tokens.pkl> python -I ompal_app_sentence.py score <labels.json> <cache.pkl> <sentence judge.json>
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
import hubert_align as HA  # noqa: E402
import improvement as I  # noqa: E402
from citation_eval import AppJudge  # noqa: E402
from cv_gate_eval import cut, load, tone_of  # noqa: E402
from cv_tone_judge import features, judged_syllables  # noqa: E402
from ompal_eval import APP, MIX_UPS_EXTRA, TWINS, AppEar  # noqa: E402
from ompal_sentence_accuracy import spearman, tone_means, within  # noqa: E402
from sentence_tones import stretches  # noqa: E402

RESULTS = HERE / "results" / "ompal_app_sentence.json"
SR = 16_000
WINDOW = 8.0            # the phone's model takes 0.4–8 s
STEP = 6.0              # 2 s of overlap
SHIFT = (-0.0175, -0.0075)    # `hubert_align.json` frame_offset_ms: starts, last end
SKIP = set("一不")


def frames_in_windows(run, x: np.ndarray) -> np.ndarray:
    """Layer-10 frames of a recording of any length, from windows the phone's model can take."""
    if len(x) <= int(WINDOW * SR):
        return run(x)
    total = int(round((len(x) / SR - HA.FIRST) / HA.HOP))
    out = np.zeros((0, 768), np.float32)
    a = 0.0
    while True:
        seg = x[int(a * SR):int((a + WINDOW) * SR)]
        h = run(seg)
        t = a + HA.FIRST + HA.HOP * np.arange(len(h))
        last = a + WINDOW >= len(x) / SR
        lo = a + (WINDOW - STEP) / 2 if a > 0 else -1.0       # this window's frames from the middle of the overlap on
        hi = a + STEP + (WINDOW - STEP) / 2 if not last else 1e9
        out = np.concatenate([out, h[(t >= lo) & (t < hi)]])
        if last:
            break
        a += STEP
    return out[:max(total, 1)] if len(out) > total + 2 else out


def extract(root: Path, aligned: Path, labels: dict, hubert_dir: Path, halign: Path, cache: Path):
    import phone_ai as P
    from tone_ai import thirds
    run = HA.runner(hubert_dir)
    pca = pickle.loads((halign / "pca.pkl").read_bytes())
    reader = pickle.loads((halign / "ear_all.pkl").read_bytes())
    ear = AppEar(APP / "PhoneEar.json")
    usual = defaultdict(set)
    for w, s in list(P.INITIAL_PAIRS) + list(P.FINAL_PAIRS) + MIX_UPS_EXTRA:
        usual[w].add(s)

    def twin(a, b):
        return a == b or frozenset((a, b)) in TWINS

    out = pickle.loads(cache.read_bytes()) if cache.exists() else {}
    utts = [json.loads(l) for l in aligned.open()]
    for n, u in enumerate(utts):
        name = u["utt"][:-4]
        if name in out or name not in labels or len(labels[name]["syllables"]) != len(u["syllables"]):
            continue
        syl = u["syllables"]
        x = load(root / "test" / "wav" / u["spk"] / u["utt"])
        H = frames_in_windows(run, x)
        z = (H - pca["mean"]) @ pca["comp"].T
        at = HA.place(HA.logp_of(reader, z), len(syl))
        if at is None:
            out[name] = None
            continue
        times = HA.shifted(HA.times_of(at), SHIFT)
        centers = HA.HOP * np.arange(len(H)) + HA.FIRST
        ears = []
        for k, s in enumerate(syl):
            sel = np.where((centers >= times[k]) & (centers < times[k + 1]))[0]
            if len(sel) < 2:
                continue
            v = thirds(H[sel])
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
                ears.append((k, part, float(lp[i]), bool(named)))
        tones = [tone_of(s["pinyin"]) for s in syl]
        tokens = []
        for i, j in stretches(len(syl)):
            if any(s["char"] in SKIP for s in syl[i:j]):
                continue
            a, b = max(0.0, times[i]), min(len(x) / SR, times[j])
            if b - a < 0.06 * (j - i):
                continue
            take = E.analyze_frames(I.frames(cut(x, a, b)), j - i)
            if take is None or len(take.syllables) != j - i:
                continue
            tokens.append(dict(spk=u["spk"], utt=name, first=i, length=len(syl), tones=tones[i:j],
                               after=tones[j] if j < len(syl) else 0, take=take))
        want = np.array([s["start"] for s in syl] + [syl[-1]["end"]])
        mids = (np.array(times[:-1]) + np.array(times[1:])) / 2
        inside = float(np.mean([(m >= s["start"]) and (m < s["end"]) for m, s in zip(mids, syl)]))
        out[name] = dict(ears=ears, tokens=tokens, error=np.abs(np.array(times) - want).tolist(), inside=inside,
                         seconds=len(x) / SR)
        if n % 100 == 0:
            cache.write_bytes(pickle.dumps(out))
            print(n, "of", len(utts), flush=True)
    cache.write_bytes(pickle.dumps(out))
    print("sentences:", len(out), "placed:", sum(v is not None for v in out.values()))


def score(labels: dict, cache: Path, judge_path: Path):
    mine = pickle.loads(cache.read_bytes())
    lab_ears = pickle.loads(Path(os.environ["OMPAL_EAR"]).read_bytes())
    ranges, lab_tokens = pickle.loads(Path(os.environ["OMPAL_MID"]).read_bytes())
    placed = {u: v for u, v in mine.items() if v is not None}
    result = dict(sentences=len(mine), placed=len(placed))
    print(f"sentences {len(mine)}, placed {len(placed)}")
    for who, native in (("learners", False), ("natives", True)):
        us = [u for u in placed if labels[u]["native"] == native]
        err = np.concatenate([placed[u]["error"] for u in us])
        inside = np.mean([placed[u]["inside"] for u in us])
        result[f"times_{who}"] = dict(sentences=len(us), within20=float(np.mean(err <= 0.02)),
                                      within40=float(np.mean(err <= 0.04)), within80=float(np.mean(err <= 0.08)),
                                      median_ms=float(np.median(err) * 1000), middle_inside=float(inside))
        print(f"  times, {who} ({len(us)} sentences): ≤20 ms {np.mean(err <= 0.02):.1%}  ≤40 ms {np.mean(err <= 0.04):.1%}"
              f"  ≤80 ms {np.mean(err <= 0.08):.1%}  median {np.median(err) * 1000:.0f} ms"
              f"  syllable's middle inside the lab's syllable {inside:.1%}")
    app_tokens = [t for v in placed.values() for t in v["tokens"] if t["spk"] in ranges]
    tone_app = tone_means(judge_path, ranges, app_tokens)
    tone_lab = tone_means(judge_path, ranges, lab_tokens)

    def ear(src, u, part):
        v = [lp for _, p, lp, _ in src.get(u, []) if p == part]
        return float(np.mean(v)) if v else np.nan
    app_ears = {u: v["ears"] for u, v in placed.items()}
    utts = [u for u in placed if u in tone_app and u in tone_lab and u in lab_ears
            and labels[u].get("accuracy") is not None
            and not any(np.isnan(ear(s, u, p)) for s in (app_ears, lab_ears) for p in ("initial", "final"))]
    learners = [u for u in utts if not labels[u]["native"]]
    natives = [u for u in utts if labels[u]["native"]]
    everyone = learners + natives
    n = len(learners)
    acc = np.array([labels[u]["accuracy"] for u in learners])
    texts = [labels[u]["text"] for u in learners]
    result.update(learner_sentences=n, native_sentences=len(natives))
    print(f"compared on {n} learner sentences and {len(natives)} native ones; Spearman with the teachers' accuracy "
          f"rating (all / same text), the phone's times | the lab's times:")
    measures = {}
    for name, tone, ears in (("app", tone_app, app_ears), ("lab", tone_lab, lab_ears)):
        m = {
            "tone": [float(np.mean(tone[u])) for u in everyone],
            "initial": [ear(ears, u, "initial") for u in everyone],
            "final": [ear(ears, u, "final") for u in everyone],
        }
        ranks = {k: np.argsort(np.argsort(v)) / len(everyone) for k, v in m.items()}
        m["combined"] = list((ranks["tone"] + ranks["initial"] + ranks["final"]) / 3)
        measures[name] = m
    for k in ("tone", "initial", "final", "combined"):
        row = {}
        for name in ("app", "lab"):
            v = np.array(measures[name][k])
            row[name] = dict(spearman=spearman(v[:n], acc), within_text=within(v[:n], acc, texts))
        result[k] = row
        print(f"  {k:9s} {row['app']['spearman']:+.3f} / {row['app']['within_text']:+.3f}   |   "
              f"{row['lab']['spearman']:+.3f} / {row['lab']['within_text']:+.3f}")
    comb = np.array(measures["app"]["combined"])
    by_spk, rate_spk = defaultdict(list), defaultdict(list)
    for i, u in enumerate(learners):
        by_spk[labels[u]["speaker"]].append(comb[i])
        rate_spk[labels[u]["speaker"]].append(labels[u]["accuracy"])
    ks = sorted(by_spk)
    result["combined_per_learner"] = spearman([np.mean(by_spk[k]) for k in ks], [np.mean(rate_spk[k]) for k in ks])
    print(f"  per learner (the phone's times): {result['combined_per_learner']:+.3f}")
    # The natives' own numbers with the phone's times: where a score's 100 and its pass line can be put.
    nat = {k: np.array(measures["app"][k][n:]) for k in ("tone", "initial", "final")}
    result["natives"] = {k: dict(p10=float(np.percentile(v, 10)), p25=float(np.percentile(v, 25)),
                                 median=float(np.median(v)), p75=float(np.percentile(v, 75))) for k, v in nat.items()}
    lea = {k: np.array(measures["app"][k][:n]) for k in ("tone", "initial", "final")}
    result["by_rating"] = {}
    for a in (2, 3, 4, 5):
        m = (acc >= a - 0.5) & (acc < a + 0.5)
        result["by_rating"][a] = dict(sentences=int(m.sum()),
                                      **{k: float(np.median(v[m])) for k, v in lea.items()})
    print("  natives' medians:", {k: round(v["median"], 3) for k, v in result["natives"].items()},
          " 10th percentile:", {k: round(v["p10"], 3) for k, v in result["natives"].items()})
    for a, r in result["by_rating"].items():
        print(f"  rating ~{a} ({r['sentences']}): tone {r['tone']:.3f}  initial {r['initial']:.3f}  final {r['final']:.3f}")
    kept = Path(os.environ.get("OMPAL_APP_RESULTS", RESULTS))
    kept.parent.mkdir(exist_ok=True)
    kept.write_text(json.dumps(result, ensure_ascii=False, indent=1) + "\n")


if __name__ == "__main__":
    if sys.argv[1] == "extract":
        extract(Path(sys.argv[2]), Path(sys.argv[3]), json.loads(Path(sys.argv[4]).read_text()), Path(sys.argv[5]),
                Path(sys.argv[6]), Path(sys.argv[7]))
    elif sys.argv[1] == "score":
        score(json.loads(Path(sys.argv[2]).read_text()), Path(sys.argv[3]), Path(sys.argv[4]))
