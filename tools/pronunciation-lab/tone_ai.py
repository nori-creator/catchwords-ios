"""The AI layer for tones: a frozen Chinese HuBERT with a small judge on top, against the best judge the pitch track
alone can give — both on real native voices, both judged on speakers they never heard.

Why: the app judges tones by the pitch track (height, movement, length, loudness against native bands). Top
pronunciation apps judge with a speech model trained on large amounts of native speech, scoring each sound by how
likely the model thinks it is the sound the word wants (GOP, goodness of pronunciation). This asks, with numbers,
whether that helps for Mandarin tones before anything goes near the phone.

Data: AISHELL-3 syllables cut by align_aishell.py (read sentences, 212 native speakers, Apache 2.0; mainland
speakers — the Taiwan numbers come from Common Voice zh-TW and the lab recordings). The corpus writes the tone the
speaker says (一 and 不 already changed; most 3+3 already written as 2+3); the few 3+3 pairs left are dropped.

Two judges, the same syllables, the same 5 folds by speaker:
- pitch: the app's pitch track (SwiftF0 + YIN, `fusion.py`), normalized by the speaker's own range, 10 points of the
  contour, its slope, span, length and loudness — what a learned pitch judge can see.
- HuBERT: TencentGameMate/chinese-hubert-base (MIT, 10k hours of WenetSpeech), frozen; one layer's frames over the
  syllable, averaged in thirds (start, middle, end — a tone is a movement), 3 × 768 numbers.

The score is the judge's probability of the tone the word wants. As in the vowel lab, the line is set per wanted tone
where 5 % of natives' correct syllables fall under it, and we count how many syllables said with another tone (a
native's 2nd tone, judged as if the word wanted a 3rd) fall under it.

    python -I tone_ai.py extract <aishell3 dir> <aligned.jsonl> <hubert dir> <features.npz>
    python -I tone_ai.py evaluate <features.npz> [results.json]
"""
from __future__ import annotations

import json
import sys
import time
from collections import defaultdict
from pathlib import Path

import numpy as np
from scipy.io import wavfile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
import experiments as X  # noqa: E402
import fusion as F  # noqa: E402

LAYERS = [2, 4, 6, 8, 10, 12]
TONES = [1, 2, 3, 4, 5]
PITCH_POINTS = 10


def syllables(aligned: Path):
    utts = [json.loads(l) for l in aligned.read_text(encoding="utf-8").splitlines() if l.strip()]
    for u in utts:
        s = u["syllables"]
        drop = set()
        for k in range(len(s) - 1):
            if s[k]["pinyin"][-1] == "3" and s[k + 1]["pinyin"][-1] == "3":
                drop.add(k)
        u["keep"] = [k for k in range(len(s)) if k not in drop]
    return utts


def hubert_runner(model_dir: Path):
    import torch
    from transformers import HubertModel

    torch.set_num_threads(4)
    model = HubertModel.from_pretrained(str(model_dir)).eval()

    def run(x: np.ndarray):
        x = (x - x.mean()) / (x.std() + 1e-7)
        with torch.inference_mode():
            out = model(torch.from_numpy(x.astype(np.float32))[None], output_hidden_states=True)
        return [out.hidden_states[k][0].numpy() for k in LAYERS]

    return run


def thirds(frames: np.ndarray) -> np.ndarray:
    n = len(frames)
    idx = np.array_split(np.arange(n), 3) if n >= 3 else [np.arange(n)] * 3
    return np.concatenate([frames[i].mean(axis=0) for i in idx])


def pitch_track(x: np.ndarray):
    """(times, pitch in semitones above 65 Hz as the app's `track` gives it — nan where unvoiced, loudness dB)."""
    frames = F.frames(x, X.swiftf0_detect)
    pitch = E.track(frames)
    return np.array([f.time for f in frames]), np.array([np.nan if p is None else p for p in pitch]), \
        np.array([f.db for f in frames])


def extract(root: Path, aligned: Path, model_dir: Path, out: Path):
    utts = syllables(aligned)
    run = hubert_runner(model_dir)
    meta, hub, raw = [], [[] for _ in LAYERS], []
    t0 = time.time()
    for n, u in enumerate(utts):
        _, x = wavfile.read(root / "test" / "wav" / u["spk"] / u["utt"])
        x = x.astype(np.float32) / 32768
        layers = run(x)
        centers = 0.02 * np.arange(len(layers[0])) + 0.0125
        times, hz, db = pitch_track(x.astype(np.float64))
        loud = np.nanmax(db)
        for k in u["keep"]:
            s = u["syllables"][k]
            sel = np.where((centers >= s["start"]) & (centers < s["end"]))[0]
            if len(sel) < 2:
                continue
            for j, L in enumerate(layers):
                hub[j].append(thirds(L[sel]).astype(np.float16))
            inside = (times >= s["start"]) & (times < s["end"])
            raw.append(dict(t=times[inside] - s["start"], st=hz[inside], db=db[inside] - loud))
            meta.append((u["spk"], int(s["pinyin"][-1]), s["pinyin"], s["char"], n, k, s["end"] - s["start"]))
        if n % 200 == 0:
            print(f"{n}/{len(utts)} utterances, {len(meta)} syllables, {time.time() - t0:.0f} s", flush=True)
    # The speaker's own range: median and spread of every voiced frame they said (semitones).
    spk_st = defaultdict(list)
    for m, r in zip(meta, raw):
        spk_st[m[0]].extend(r["st"][~np.isnan(r["st"])])
    ref = {s: (np.median(v), max(1.0, np.std(v))) for s, v in spk_st.items()}
    pitch = np.array([pitch_features(r, *ref[m[0]]) for m, r in zip(meta, raw)])
    np.savez_compressed(out, spk=np.array([m[0] for m in meta]), tone=np.array([m[1] for m in meta]),
                        pinyin=np.array([m[2] for m in meta]), char=np.array([m[3] for m in meta]),
                        dur=np.array([m[6] for m in meta]), pitch=pitch,
                        **{f"hubert{L}": np.stack(h) for L, h in zip(LAYERS, hub)})
    print(f"saved {len(meta)} syllables in {time.time() - t0:.0f} s")


def pitch_features(r, median: float, spread: float) -> np.ndarray:
    """10 points of the speaker-normalized contour, slope, span, voiced share, length, loudness (nan when the
    syllable has fewer than 3 voiced frames)."""
    voiced = ~np.isnan(r["st"])
    length = r["t"][-1] - r["t"][0] + 0.01 if len(r["t"]) else 0.0
    if voiced.sum() < 3:
        return np.full(PITCH_POINTS + 5, np.nan)
    t, z = r["t"][voiced], (r["st"][voiced] - median) / spread
    grid = np.linspace(t[0], t[-1], PITCH_POINTS)
    contour = np.interp(grid, t, z)
    slope = np.polyfit(t - t[0], z, 1)[0] if t[-1] > t[0] else 0.0
    return np.concatenate([contour, [slope, z.max() - z.min(), voiced.mean(), length, np.nanmean(r["db"])]])


# ---------------------------------------------------------------------------------------------------------------------

def folds(spk: np.ndarray, k: int = 5, seed: int = 7):
    names = sorted(set(spk))
    rng = np.random.default_rng(seed)
    rng.shuffle(names)
    part = {s: i % k for i, s in enumerate(names)}
    return np.array([part[s] for s in spk])


def cross_probs(X_: np.ndarray, y: np.ndarray, fold: np.ndarray, make) -> np.ndarray:
    """Out-of-fold probabilities of the 5 tones: every syllable is judged by a model that never heard its speaker."""
    P = np.zeros((len(y), len(TONES)))
    for f in sorted(set(fold)):
        tr, te = fold != f, fold == f
        m = make().fit(X_[tr], y[tr])
        P[te] = m.predict_proba(X_[te])
    return P


def judge_numbers(P: np.ndarray, y: np.ndarray, flag_natives: float = 0.05) -> dict:
    """Accuracy; and per wanted tone, the line where `flag_natives` of correct syllables fall under, then the share
    of syllables said with each other tone that fall under it (caught)."""
    acc = float((P.argmax(1) + 1 == y).mean())
    logp = np.log(P + 1e-9)
    caught, lines = {}, {}
    total_caught, total = 0, 0
    for w in TONES:
        right = logp[y == w, w - 1]
        line = np.quantile(right, flag_natives)
        lines[w] = float(line)
        for said in TONES:
            if said == w:
                continue
            under = logp[y == said, w - 1] < line
            caught[f"{w}<-{said}"] = round(float(under.mean()), 4)
            if w != 5 and said != 5:
                total_caught += int(under.sum())
                total += int(len(under))
    return dict(accuracy=round(acc, 4), caught_full_tones=round(total_caught / total, 4), caught=caught)


def evaluate(path: Path, out: Path | None):
    from sklearn.linear_model import LogisticRegression
    from sklearn.neural_network import MLPClassifier
    from sklearn.pipeline import make_pipeline
    from sklearn.preprocessing import StandardScaler

    d = np.load(path)
    ok = ~np.isnan(d["pitch"]).any(axis=1)
    y, spk = d["tone"][ok], d["spk"][ok]
    fold = folds(spk)
    print(f"{ok.sum()} syllables with a pitch track (of {len(ok)}), {len(set(spk))} speakers; tones",
          {t: int((y == t).sum()) for t in TONES}, flush=True)
    results = {}

    def report(name, P):
        r = judge_numbers(P, y)
        results[name] = r
        c = r["caught"]
        print(f"{name:28s} accuracy {r['accuracy']:.3f}  caught (tones 1-4) {r['caught_full_tones']:.3f}  "
              f"2<-3 {c['2<-3']:.2f} 3<-2 {c['3<-2']:.2f} 1<-2 {c['1<-2']:.2f} 4<-1 {c['4<-1']:.2f} "
              f"1<-4 {c['1<-4']:.2f} 5<-4 {c['5<-4']:.2f}", flush=True)
        return P

    lr = lambda C: (lambda: make_pipeline(StandardScaler(), LogisticRegression(C=C, max_iter=2000)))  # noqa: E731
    mlp = lambda: make_pipeline(StandardScaler(), MLPClassifier((128,), alpha=1e-3, max_iter=300,  # noqa: E731
                                                                early_stopping=True, random_state=0))
    pitch = d["pitch"][ok]
    report("pitch, logistic", cross_probs(pitch, y, fold, lr(1.0)))
    report("pitch, network 128", cross_probs(pitch, y, fold, mlp))
    best = None
    for L in LAYERS:
        H = d[f"hubert{L}"][ok].astype(np.float32)
        P = report(f"HuBERT layer {L}, logistic", cross_probs(H, y, fold, lr(0.02)))
        acc = results[f"HuBERT layer {L}, logistic"]["accuracy"]
        if best is None or acc > best[1]:
            best = (L, acc)
    L = best[0]
    H = d[f"hubert{L}"][ok].astype(np.float32)
    report(f"HuBERT layer {L}, network 128", cross_probs(H, y, fold, mlp))
    report(f"HuBERT layer {L} + pitch, network", cross_probs(np.hstack([H, pitch]), y, fold, mlp))
    if out:
        out.write_text(json.dumps(results, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    if sys.argv[1] == "extract":
        extract(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]), Path(sys.argv[5]))
    else:
        evaluate(Path(sys.argv[2]), Path(sys.argv[3]) if len(sys.argv) > 3 else None)
