"""The app's judges against teachers' ears on real learners (OMPAL: 46 French-speaking learners, every syllable marked
right or wrong by three teachers for tone, consonant and vowel; `ompal_prepare.py`, `align_aishell.py`).

Tones — the review gate's judge (`ToneJudge.json` with the dip rule, `careful_third.with_dip`) on the first and last
1–3 syllables of each sentence (cut at the aligner's boundaries, the closest a read sentence comes to a word said
alone, as in `cv_gate_eval.py`), each speaker's range from their own speech. A syllable is stopped when the chance of
its tone is under the gate's line (0.05; also reported at other lines, and by the tone wanted). 一 and 不, the first of
3 + 3 and neutral syllables are not judged.

Consonants and vowels — the AI ear (`PhoneEar.json`, Chinese HuBERT layer 10 by thirds of the aligned syllable) with
the app's rule (`PhoneEar.Verdict.named`: under the line and heard as a usual mix-up, or another sound e⁵ times as
likely) and with the rule before it (under the line).

For each judge: of the syllables every teacher marked right, the share stopped / named (false alarms on learners);
of the syllables most teachers (2 of 3) marked wrong, the share stopped / named; the same on the 3 native speakers;
and how well the judge's chance ranks wrong above right (AUC). Totals only (`results/ompal_eval.json`).

    python -I ompal_eval.py tones <layout dir> <aligned.jsonl> <labels.json> [workers]
    python -I ompal_eval.py phones <layout dir> <aligned.jsonl> <labels.json> <hubert dir>
"""
from __future__ import annotations

import base64
import json
import sys
from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
import improvement as I  # noqa: E402
from careful_third import with_dip  # noqa: E402
from citation_eval import AppJudge  # noqa: E402
from cv_gate_eval import SKIP, cut, load, speaker_pass, tone_of, windows  # noqa: E402
from cv_tone_judge import features, judged_syllables  # noqa: E402

APP = HERE.parents[1] / "ios" / "CatchWords" / "Resources" / "Pronunciation"
LINE = 0.05
RESULTS = HERE / "results" / "ompal_eval.json"


def auc(score_wrong, score_right) -> float | None:
    """P(a wrong syllable's score > a right one's) — 0.5 is chance."""
    a, b = np.asarray(score_wrong, float), np.asarray(score_right, float)
    if not len(a) or not len(b):
        return None
    allv = np.concatenate([a, b])
    order = allv.argsort(kind="mergesort")
    ranks = np.empty(len(allv))
    ranks[order] = np.arange(1, len(allv) + 1)
    for v in np.unique(allv):                     # ties share their mean rank
        same = allv == v
        ranks[same] = ranks[same].mean()
    return float((ranks[: len(a)].sum() - len(a) * (len(a) + 1) / 2) / (len(a) * len(b)))


def save(key: str, value: dict):
    RESULTS.parent.mkdir(exist_ok=True)
    out = json.loads(RESULTS.read_text()) if RESULTS.exists() else {}
    out[key] = value
    RESULTS.write_text(json.dumps(out, ensure_ascii=False, indent=1))


def groups(rows, labels, part):
    """rows: (utt, k, flagged, score) → the shares the docstring names."""
    out = defaultdict(list)
    for utt, k, flagged, score in rows:
        lab = labels[utt]
        share = lab["syllables"][k][part]
        if lab["native"]:
            out["native"].append((flagged, score))
        elif share == 0:
            out["learner_right"].append((flagged, score))
        elif share >= 2 / 3:
            out["learner_wrong"].append((flagged, score))
        else:
            out["learner_split"].append((flagged, score))
    res = {g: dict(n=len(v), flagged=round(float(np.mean([f for f, _ in v])), 4) if v else None)
           for g, v in out.items()}
    for g in ("native", "learner_right", "learner_wrong", "learner_split"):
        res.setdefault(g, dict(n=0, flagged=float("nan")))
    res["auc"] = auc([s for _, s in out["learner_wrong"]], [s for _, s in out["learner_right"]])
    if part == "tone":
        # the same groups at other lines (a syllable is stopped when its chance is under the line)
        res["at_lines"] = {str(line): {g: round(float(np.mean([s > -np.log(line) for _, s in v])), 4) if v else None
                                       for g, v in out.items()} for line in OTHER_LINES}
    return res


OTHER_LINES = (0.02, 0.03, 0.05, 0.08, 0.12, 0.2)


# MARK: - tones

def tone_tokens(args):
    spk, utts, root, rng = args
    out = []
    for u in utts:
        x = load(root / "test" / "wav" / spk / u["utt"])
        L = len(u["syllables"])
        for pos, window in windows(u["syllables"]):
            if any(s["char"] in SKIP for s in window):
                continue
            n = len(window)
            first = 0 if pos in ("first", "alone") else L - n
            take = E.analyze_frames(I.frames(cut(x, window[0]["start"], window[-1]["end"])), n)
            if take is None or len(take.syllables) != n:
                continue
            out.append(dict(spk=spk, utt=u["utt"][:-4], pos=pos, first=first,
                            tones=[tone_of(s["pinyin"]) for s in window], take=take))
    return out


def tones(root: Path, aligned: Path, labels_path: Path, workers: int):
    labels = json.loads(labels_path.read_text())
    utts = [json.loads(l) for l in aligned.open()]
    by = defaultdict(list)
    for u in utts:
        lab = labels.get(u["utt"][:-4])
        if lab and len(lab["syllables"]) == len(u["syllables"]):
            by[u["spk"]].append(u)
    with ProcessPoolExecutor(workers) as ex:
        ranges = {s: rg for s, rg, _ in ex.map(speaker_pass, [(s, us, root) for s, us in by.items()]) if rg}
        tokens = [t for ts in ex.map(tone_tokens, [(s, by[s], root, ranges[s]) for s in sorted(ranges)]) for t in ts]
    judge = AppJudge(APP / "ToneJudge.json")
    rows = defaultdict(list)
    heard_as = defaultdict(lambda: defaultdict(int))
    for t in tokens:
        nz = E.normalize(t["take"], ranges[t["spk"]])
        said = E.surface(t["tones"])
        for k in judged_syllables(t["tones"], said):
            p = judge.chances(features(nz, t["tones"], k, t["pos"]))
            want = with_dip(p[said[k]], nz[k].levels, said[k])
            stopped = want < LINE
            utt_k = (t["utt"], t["first"] + k)
            for key in (f"n{len(t['tones'])}", "all", f"tone{said[k]}"):
                rows[key].append((*utt_k, stopped, -np.log(max(want, 1e-9))))
            lab = labels[t["utt"]]
            if not lab["native"] and lab["syllables"][t["first"] + k]["tone"] >= 2 / 3 and len(t["tones"]) <= 2:
                heard_as[said[k]][max(p, key=p.get)] += 1
    out = {key: groups(r, labels, "tone") for key, r in rows.items()}
    out["learners' wrong tones (1–2 syllables): wanted → the judge's top tone"] = \
        {str(w): dict(sorted(h.items())) for w, h in sorted(heard_as.items())}
    out["tokens"] = len(tokens)
    out["speakers"] = len(ranges)
    for key in ("n1", "n2", "n3", "all", "tone1", "tone2", "tone3", "tone4"):
        r = out.get(key)
        if r:
            print(f"{key:4s} teachers right: stopped {r['learner_right']['flagged'] * 100:5.1f}% ({r['learner_right']['n']})"
                  f"  teachers wrong: stopped {r['learner_wrong']['flagged'] * 100:5.1f}% ({r['learner_wrong']['n']})"
                  f"  natives: {r['native']['flagged'] * 100:5.1f}% ({r['native']['n']})  AUC {r['auc'] or float('nan'):.3f}", flush=True)
    save("tones (sentence edges, gate line 0.05, dip rule)", out)


# MARK: - consonants and vowels

class AppEar:
    """`PhoneEar.swift`'s heads: standardise, logistic, log-softmax."""

    def __init__(self, path: Path):
        w = json.loads(path.read_text())

        def floats(s):
            return np.frombuffer(base64.b64decode(s), dtype="<f4").astype(np.float64)

        self.heads = {}
        for part, h in w["heads"].items():
            mean, scale = floats(h["mean"]), floats(h["scale"])
            W = floats(h["weights"]).reshape(len(h["classes"]), len(mean))
            self.heads[part] = dict(classes=h["classes"], mean=mean, scale=scale, W=W, b=np.array(h["bias"]),
                                    lines=h["lines"], thirds=h["thirds"])

    def logp(self, part: str, thirds768: np.ndarray) -> np.ndarray:
        h = self.heads[part]
        x = (thirds768[: h["thirds"] * 768] - h["mean"]) / h["scale"]
        z = h["W"] @ x + h["b"]
        return z - (np.log(np.exp(z - z.max()).sum()) + z.max())


MIX_UPS_EXTRA = [("-i(zh)", "i"), ("-i(z)", "u"), ("-i(zh)", "e"), ("-i(zh)", "er"), ("e", "ei"), ("ou", "o"),
                 ("uo", "o")]
TWINS = {frozenset(p) for p in [("zh", "z"), ("ch", "c"), ("sh", "s"), ("-i(zh)", "-i(z)"), ("eng", "en"),
                                ("ing", "in")]}


def phones(root: Path, aligned: Path, labels_path: Path, hubert_dir: Path):
    import phone_ai as P
    from tone_ai import hubert_runner, thirds
    labels = json.loads(labels_path.read_text())
    ear = AppEar(APP / "PhoneEar.json")
    run = hubert_runner(hubert_dir)
    layer = 4    # index of layer 10 in tone_ai.LAYERS
    usual = defaultdict(set)
    for w, s in list(P.INITIAL_PAIRS) + list(P.FINAL_PAIRS) + MIX_UPS_EXTRA:
        usual[w].add(s)

    def twin(a, b):
        return a == b or frozenset((a, b)) in TWINS

    rows = {"initial": defaultdict(list), "final": defaultdict(list)}
    named_as = {"initial": defaultdict(int), "final": defaultdict(int)}
    utts = [json.loads(l) for l in aligned.open()]
    for n, u in enumerate(utts):
        name = u["utt"][:-4]
        if name not in labels or len(labels[name]["syllables"]) != len(u["syllables"]):
            continue
        x = load(root / "test" / "wav" / u["spk"] / u["utt"])
        frames = run(x)[layer]
        centers = 0.02 * np.arange(len(frames)) + 0.0125
        for k, s in enumerate(u["syllables"]):
            sel = np.where((centers >= s["start"]) & (centers < s["end"]))[0]
            if len(sel) < 2:
                continue
            v = thirds(frames[sel])
            ini, fin = P.split(s["pinyin"])
            for part, want, key in (("initial", ini, "consonant"), ("final", fin, "vowel")):
                h = ear.heads[part]
                if want not in h["classes"]:
                    continue
                i = h["classes"].index(want)
                line = h["lines"][i]
                if line is None:
                    continue
                lp = ear.logp(part, v)
                heard = h["classes"][int(lp.argmax())]
                under = lp[i] < line
                before = under and not (heard != want and twin(want, heard))
                named = under and heard != want and not twin(want, heard) and \
                    (any(twin(t, heard) for t in usual[want]) or lp[int(lp.argmax())] - lp[i] >= 5.0)
                rows[part]["before"].append((name, k, before, -lp[i]))
                rows[part]["app"].append((name, k, named, -lp[i]))
                if named and not labels[name]["native"] and labels[name]["syllables"][k][key] >= 2 / 3:
                    named_as[part][f"{want}->{heard}"] += 1
        if n % 200 == 0:
            print(n, "of", len(utts), flush=True)
    out = {}
    for part, key in (("initial", "consonant"), ("final", "vowel")):
        for rule, r in rows[part].items():
            g = groups(r, labels, key)
            out[f"{key} ({rule})"] = g
            print(f"{key:9s} {rule:6s} teachers right: named {g['learner_right']['flagged'] * 100:5.1f}% "
                  f"({g['learner_right']['n']})  teachers wrong: named {g['learner_wrong']['flagged'] * 100:5.1f}% "
                  f"({g['learner_wrong']['n']})  natives {g['native']['flagged'] * 100:5.1f}%  AUC {g['auc'] or float('nan'):.3f}",
                  flush=True)
        out[f"{key}: teachers wrong and named as"] = dict(sorted(named_as[part].items(), key=lambda t: -t[1])[:15])
    save("consonants and vowels (AI ear)", out)


if __name__ == "__main__":
    if sys.argv[1] == "tones":
        tones(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]), int(sys.argv[5]) if len(sys.argv) > 5 else 4)
    elif sys.argv[1] == "phones":
        phones(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]), Path(sys.argv[5]))
