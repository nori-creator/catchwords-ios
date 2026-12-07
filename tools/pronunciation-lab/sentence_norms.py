"""Native sentence rhythm and intonation norms from Taiwanese speakers' read sentences (2026-12-07, a lab step).

The owner's goal (12-07 night): the minimum is to be understood; the final goal is to read sentences and talk with
the rhythm and pronunciation of a native. So the app needs, beside each syllable's tone, the native range of how a
whole sentence moves in time and in pitch. This builds those ranges from Common Voice 台灣華語 (speakers born in
Taiwan; `cv_prepare.py`) with the syllable times of `cv_gate_eval.py`'s alignment.

What it measures, per sentence (pitch with the app's tracker, `improvement.frames` = SwiftF0 + YIN):
- pauses: stretches of 150 ms or more, quiet and unvoiced, inside the sentence. The alignment gives every frame to
  a syllable (a pause is swallowed by the syllable before it), so pauses come from the sound, and each syllable's
  "sounding" length is its aligned span minus the quiet frames in it;
- the articulation rate (syllables per second of sounding time) and the pause rate;
- the lengthening at the end of a sentence and before a pause (that syllable over the median of the others);
- the length of the neutral-tone particles (的 了 嗎 呢 吧 …) against full-tone syllables. Only particles: the
  pinyin of the alignment marks many other syllables neutral the way the mainland reads them (東西, 朋友), while
  Taiwanese often say them with their tone, so other "5" syllables are left out;
- the variability of syllable lengths (nPVI and the coefficient of variation);
- the pitch range (5th to 95th percentile, semitones) and the declination (slope of each syllable's mean pitch
  over the sentence, semitones per second), and the reset after a pause.

And one model: a syllable's sounding length (log) from its tone, being a particle, being last or before a pause, its
place in the sentence and the speaker's rate — fitted on most speakers and tested on speakers held out. Its error on
new natives is how finely the app can tell "this syllable is longer or shorter than a native would make it".

Writes the aggregates only (percentiles and the model's numbers) to `sentence_norms.json`; never a clip or a
per-sentence row (Common Voice: no re-hosting, no identifying speakers).

    python -I sentence_norms.py <cv dir> <aligned.jsonl> <work.pkl> [speakers] [per speaker] [workers]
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

sys.path.insert(0, str(Path(__file__).resolve().parent))
import engine as E  # noqa: E402
import improvement as I  # noqa: E402
from cv_gate_eval import load, tone_of  # noqa: E402

PAUSE = 0.15            # s of quiet, unvoiced sound inside a sentence = a pause
QUIET_DB = 30.0         # a frame this far under the sentence's loudest is quiet
PARTICLES = set("的了嗎吗呢吧啊呀嘛們们著着")  # l10n-ignore


def semitones(st: float, ref: float) -> float:
    """The tracker already gives semitones (`engine.track`); relative to the speaker's median."""
    return st - ref


def sentence(x: np.ndarray, syl: list[dict], fr=None):
    fr = I.frames(x) if fr is None else fr
    track = E.track(fr)
    return sentence_arrays(np.array([f.time for f in fr]), np.array([f.db for f in fr]), track, syl)


def sentence_arrays(times: np.ndarray, db: np.ndarray, track: list, syl: list[dict]):
    """`sentence` on a measured recording (frame times, loudness, the pitch track with None where unvoiced), so a lab
    step can measure the same recording again with other syllable times."""
    step = float(np.median(np.diff(times))) if len(times) > 1 else 0.01
    loud = db.max() if len(db) else 0
    quiet = (db < loud - QUIET_DB) & np.array([p is None for p in track])
    a, b = syl[0]["start"], syl[-1]["end"]
    # pauses: runs of quiet frames inside the sentence
    pauses = []
    run = None
    for k, t in enumerate(times):
        inside = a + 0.05 < t < b - 0.05
        if inside and quiet[k]:
            run = t if run is None else run
        else:
            if run is not None and t - run >= PAUSE:
                pauses.append((run, t))
            run = None
    rows = []
    for i, s in enumerate(syl):
        idx = np.where((times >= s["start"]) & (times < s["end"]))[0]
        span = s["end"] - s["start"]
        sounding = max(span - step * int(quiet[idx].sum()), 0.02)
        pitch = [track[k] for k in idx if track[k] is not None]
        mid = (s["start"] + s["end"]) / 2
        before_pause = any(abs(p0 - s["end"]) < 0.25 or (s["start"] < p0 < s["end"]) for p0, _ in pauses)
        rows.append(dict(char=s["char"], pinyin=s["pinyin"], tone=tone_of(s["pinyin"]), dur=sounding, t=mid,
                         pitch=float(np.median(pitch)) if len(pitch) >= 3 else None, before_pause=before_pause))
    voiced = [p for p in track if p is not None]
    return dict(rows=rows, pauses=[(p0, p1 - p0) for p0, p1 in pauses], voiced=voiced, span=b - a)


def speaker_pass(args):
    spk, utts, cv = args
    out = []
    for u in utts:
        try:
            x = load(cv / "test" / "wav" / spk / u["utt"])
        except (OSError, ValueError, AssertionError):
            continue
        if len(u["syllables"]) < 4:
            continue
        out.append(sentence(x, u["syllables"]))
    return spk, out


def particle(r) -> bool:
    return r["tone"] == 5 and r["char"] in PARTICLES


def usable(r) -> bool:
    """Full tones and the particles; other neutral marks are the mainland reading (see the top)."""
    return r["tone"] in (1, 2, 3, 4) or particle(r)


def npvi(d: list[float]) -> float:
    return 100 * np.mean([abs(a - b) / ((a + b) / 2) for a, b in zip(d, d[1:])])


def per_sentence(s, ref: float):
    rows = s["rows"]
    d = [r["dur"] for r in rows]
    sounding = sum(d)
    out = dict(rate=len(rows) / sounding, pauses_per_syl=len(s["pauses"]) / len(rows),
               npvi=npvi(d), varco=100 * np.std(d) / np.mean(d))
    full = [r["dur"] for r in rows[:-1] if r["tone"] in (1, 2, 3, 4) and not r["before_pause"]]
    if len(full) >= 3:
        med = float(np.median(full))
        if rows[-1]["tone"] in (1, 2, 3, 4):
            out["final"] = rows[-1]["dur"] / med
        pre = [r["dur"] / med for r in rows[:-1] if r["before_pause"] and r["tone"] in (1, 2, 3, 4)]
        if pre:
            out["pre_pause"] = float(np.mean(pre))
        parts = [r["dur"] / med for r in rows if particle(r)]
        if parts:
            out["particle"] = float(np.mean(parts))
    v = [semitones(p, ref) for p in s["voiced"]]
    if len(v) >= 20:
        out["range"] = float(np.percentile(v, 95) - np.percentile(v, 5))
    pts = [(r["t"], semitones(r["pitch"], ref)) for r in rows if r["pitch"] and usable(r)]
    if len(pts) >= 4 and s["span"] > 0.8 and not s["pauses"]:
        t, p = np.array(pts).T
        out["declination"] = float(np.polyfit(t - t[0], p, 1)[0])
    if s["pauses"]:
        # pitch of the two syllables after the first pause against the two before it
        p0 = s["pauses"][0][0]
        before = [semitones(r["pitch"], ref) for r in rows if r["pitch"] and r["t"] < p0][-2:]
        after = [semitones(r["pitch"], ref) for r in rows if r["pitch"] and r["t"] > p0][:2]
        if len(before) == 2 and len(after) == 2:
            out["reset"] = float(np.mean(after) - np.mean(before))
    return out


WORDS = os.environ.get("RHYTHM_WORDS", "") == "1"   # experiment: the word's edges (jieba's cut of the sentence)
SOUNDS = os.environ.get("RHYTHM_SOUNDS", "") == "1"  # experiment: what the syllable is made of (from its pinyin)
INITIALS = [("zh", "un"), ("ch", "asp"), ("sh", "fric"), ("b", "un"), ("d", "un"), ("g", "un"), ("z", "un"), ("j", "un"),
            ("p", "asp"), ("t", "asp"), ("k", "asp"), ("c", "asp"), ("q", "asp"), ("f", "fric"), ("s", "fric"),
            ("x", "fric"), ("h", "fric"), ("r", "fric"), ("m", "son"), ("n", "son"), ("l", "son")]


def sounds(pinyin: str) -> list[float]:
    """Initial class (unaspirated stop or affricate / aspirated / fricative / nasal or l / none), a glide (i u ü before
    the vowel), a diphthong, a nasal coda (-n / -ng)."""
    py = pinyin.rstrip("012345").replace("v", "ü")
    kind, rest = "none", py
    for ini, k in INITIALS:
        if py.startswith(ini):
            kind, rest = k, py[len(ini):]
            break
    if kind == "none" and py[:1] in ("y", "w"):
        rest = py[1:]
    glide = len(rest) > 1 and rest[0] in "iuü" and rest[1] in "aeo"
    coda_ng = rest.endswith("ng")
    coda_n = rest.endswith("n") and not coda_ng
    diph = any(rest.endswith(d) for d in ("ai", "ei", "ao", "ou"))
    return [1.0 if kind == k else 0.0 for k in ("un", "asp", "fric", "son")] + [float(glide), float(diph), float(coda_n), float(coda_ng)]


def word_places(rows) -> list[tuple[int, int]]:
    """Each syllable's (place in its word, the word's length), from jieba's cut of the sentence's characters."""
    import jieba  # only for the experiment
    text = "".join(r["char"] for r in rows)
    out = []
    for w in jieba.cut(text, HMM=False):
        out += [(k, len(w)) for k in range(len(w))]
    return out if len(out) == len(rows) else [(0, 1)] * len(rows)


def features(r, i, n, rate, place=(0, 1)):
    tone = [1.0 if r["tone"] == k else 0.0 for k in (1, 2, 3, 4)]
    base = [1.0 if particle(r) else 0.0, 1.0 if i == n - 1 else 0.0, 1.0 if r["before_pause"] and i < n - 1 else 0.0,
            i / max(n - 1, 1), np.log(rate)]
    if SOUNDS:
        base += sounds(r.get("pinyin", ""))
    if WORDS:
        k, size = place
        base += [1.0 if size > 1 and k == size - 1 else 0.0, 1.0 if size > 1 and k == 0 else 0.0, 1.0 if size == 1 else 0.0]
    return tone + base + [1.0]


def duration_model(by_spk: dict, rng: np.random.Generator):
    speakers = sorted(by_spk)
    rng.shuffle(speakers)
    test = set(speakers[: max(1, len(speakers) // 5)])
    X = {True: [], False: []}
    y = {True: [], False: []}
    for spk, sents in by_spk.items():
        for s in sents:
            rows = s["rows"]
            rate = len(rows) / sum(r["dur"] for r in rows)
            places = word_places(rows) if WORDS else [(0, 1)] * len(rows)
            for i, r in enumerate(rows):
                if usable(r):
                    X[spk in test].append(features(r, i, len(rows), rate, places[i]))
                    y[spk in test].append(np.log(r["dur"]))
    Xa, ya = np.array(X[False]), np.array(y[False])
    w, *_ = np.linalg.lstsq(Xa, ya, rcond=None)
    Xt, yt = np.array(X[True]), np.array(y[True])
    pred = Xt @ w
    resid = yt - pred
    base = yt - yt.mean()
    names = (["tone1", "tone2", "tone3", "tone4", "particle", "last", "before_pause", "place", "log_rate"]
             + (["unaspirated", "aspirated", "fricative", "nasal_or_l", "glide", "diphthong", "coda_n", "coda_ng"] if SOUNDS else [])
             + (["word_final", "word_initial", "one_syllable_word"] if WORDS else []) + ["bias"])
    return dict(weights=dict(zip(names, map(float, w))), heldout_speakers=len(test), heldout_syllables=int(len(yt)),
                r2=float(1 - (resid ** 2).sum() / (base ** 2).sum()), resid_sd_log=float(resid.std()),
                resid_p10_p90_ratio=[float(np.exp(np.percentile(resid, 10))), float(np.exp(np.percentile(resid, 90)))])


def main():
    cv, aligned, work = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
    speakers = int(sys.argv[4]) if len(sys.argv) > 4 else 80
    per = int(sys.argv[5]) if len(sys.argv) > 5 else 20
    workers = int(sys.argv[6]) if len(sys.argv) > 6 else 2
    if work.exists():
        by_spk = pickle.loads(work.read_bytes())
    else:
        groups = defaultdict(list)
        for line in aligned.open():
            u = json.loads(line)
            groups[u["spk"]].append(u)
        rng = np.random.default_rng(5)
        chosen = sorted(groups)
        rng.shuffle(chosen)
        jobs = [(s, groups[s][:per], cv) for s in chosen[:speakers]]
        by_spk = {}
        with ProcessPoolExecutor(workers) as ex:
            for n, (spk, sents) in enumerate(ex.map(speaker_pass, jobs), 1):
                if sents:
                    by_spk[spk] = sents
                print(f"  {n}/{len(jobs)} speakers", flush=True)
        work.write_bytes(pickle.dumps(by_spk))
    stats = defaultdict(list)
    for spk, sents in by_spk.items():
        voiced = [p for s in sents for p in s["voiced"]]
        if len(voiced) < 200:
            continue
        ref = float(np.median(voiced))
        for s in sents:
            for k, v in per_sentence(s, ref).items():
                stats[k].append(v)
    pct = (5, 10, 25, 50, 75, 90, 95)
    norms = {k: dict(n=len(v), **{f"p{p}": float(np.percentile(v, p)) for p in pct}) for k, v in sorted(stats.items())}
    model = duration_model(by_spk, np.random.default_rng(11))
    out = dict(source="Common Voice 台灣華語, speakers born in Taiwan (aggregates only)",  # l10n-ignore
               speakers=len(by_spk), sentences=sum(len(s) for s in by_spk.values()), norms=norms, duration_model=model)
    if not (WORDS or SOUNDS):
        Path(__file__).with_name("sentence_norms.json").write_text(json.dumps(out, ensure_ascii=False, indent=1) + "\n")
    for k, v in norms.items():
        print(f"{k:12s} n={v['n']:5d}  p10 {v['p10']:7.2f}  p50 {v['p50']:7.2f}  p90 {v['p90']:7.2f}")
    print("duration model (held-out speakers):", json.dumps({k: v for k, v in model.items() if k != "weights"}))
    print("weights:", {k: round(v, 3) for k, v in model["weights"].items()})


if __name__ == "__main__":
    main()
