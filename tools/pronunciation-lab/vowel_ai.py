"""A learned vowel judge (the "AI layer" for vowels) against the app's formant estimate, on real native voices.

Data: AISHELL-3 syllables cut by align_aishell.py (native Mandarin, Apache 2.0), the plain-vowel syllables of
vowel_real.py (a o e i u ü). Features of each vowel: the log-mel spectrum (40 bands, 25 ms / 10 ms) of the middle 40 %
of the syllable's voiced part — mean and spread over its frames — and the voice's median pitch (it lets the model
account for a high voice's wider harmonics). Small enough for the phone: a two-layer network of a few thousand
weights, or logistic regression.

The judge: the model's probability that the syllable is the vowel the word wants (a GOP — goodness of pronunciation —
for vowels). Every evaluation keeps speakers apart: the model never heard the speaker it judges (5-fold by speaker).
As with the formant metrics, the line is set where 5 % of natives' right vowels are flagged, and we count how many
wrong vowels (a native's ü judged as the i a word wanted, …) fall under it.

    python -I tools/pronunciation-lab/vowel_ai.py <aishell3 dir> <alignments.jsonl>
    python -I tools/pronunciation-lab/vowel_ai.py <aishell3 dir> <alignments.jsonl> --export <weights.json> <fixture.json>
"""
from __future__ import annotations

import json
import random
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np
from scipy.io import wavfile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
import vowel_check as V  # noqa: E402
import vowel_real as R  # noqa: E402

SR = 16_000
VOWELS = ["a", "o", "e", "i", "u", "ü"]


def mel_bank(n_mels=40, n_fft=512, fmin=60, fmax=7600):
    def hz2mel(f):
        return 2595 * np.log10(1 + f / 700)

    def mel2hz(m):
        return 700 * (10 ** (m / 2595) - 1)

    pts = mel2hz(np.linspace(hz2mel(fmin), hz2mel(fmax), n_mels + 2))
    bins = np.floor((n_fft + 1) * pts / SR).astype(int)
    fb = np.zeros((n_mels, n_fft // 2 + 1))
    for m in range(1, n_mels + 1):
        a, b, c = bins[m - 1], bins[m], bins[m + 1]
        for k in range(a, b):
            fb[m - 1, k] = (k - a) / max(1, b - a)
        for k in range(b, c):
            fb[m - 1, k] = (c - k) / max(1, c - b)
    return fb


FB = mel_bank()


def features(x, start, end):
    a, b = int(start * SR), int(end * SR)
    seg = x[a:b]
    if len(seg) < 400:
        return None
    frames = []
    for s in range(0, len(seg) - 400 + 1, 160):
        w = seg[s:s + 400] * np.hamming(400)
        p = np.abs(np.fft.rfft(w, 512)) ** 2
        frames.append(np.log(FB @ p + 1e-10))
    f = np.array(frames)
    f = f - f.mean()            # loudness out
    return np.concatenate([f.mean(axis=0), f.std(axis=0)])


def collect(root: Path, aligned: Path, per_speaker_vowel=30, seed=3):
    rng = random.Random(seed)
    utts = [json.loads(l) for l in aligned.read_text(encoding="utf-8").splitlines() if l.strip()]
    rng.shuffle(utts)
    count = defaultdict(int)
    X, y, spk, f0s, formants = [], [], [], [], []
    for u in utts:
        wants = [(s, R.vowel_of(s["pinyin"])) for s in u["syllables"]]
        wants = [(s, v) for s, v in wants if v and count[(u["spk"], v)] < per_speaker_vowel]
        if not wants:
            continue
        _, x = wavfile.read(root / "test" / "wav" / u["spk"] / u["utt"])
        x = x.astype(np.float64) / 32768
        whole = features(x, 0, len(x) / SR)
        frames = V.frames(x)
        pitch = E.track(frames)
        times = [f.time for f in frames]
        for s, v in wants:
            idx = [i for i, t in enumerate(times) if s["start"] <= t < s["end"] and pitch[i] is not None]
            if len(idx) < 6:
                continue
            a, b = times[idx[0]], times[idx[-1]]
            d = b - a
            feat = features(x, a + 0.3 * d, b - 0.3 * d)
            if feat is None:
                continue
            st = float(np.median([pitch[i] for i in idx]))
            fm = V.formants(x, a + 0.3 * d, b - 0.3 * d, order=18)
            utt_norm = feat[:40] - whole[:40] if whole is not None else feat[:40]
            fmv = [np.log2(v) / 10 for v in fm] if fm else [0.0, 0.0, 0.0]
            X.append(np.concatenate([feat, [st / 12], utt_norm, fmv, [1.0 if fm else 0.0]]))
            y.append(VOWELS.index(v))
            spk.append(u["spk"])
            f0s.append(st)
            formants.append(fm)
            count[(u["spk"], v)] += 1
    return np.array(X), np.array(y), np.array(spk), formants


def judge_rates(p_target_native, p_target_wrong):
    """Line where 5 % of natives fall under it; the share of wrong vowels under it."""
    line = float(np.quantile(p_target_native, 0.05))
    return line, {k: float(np.mean(np.array(v) < line)) for k, v in p_target_wrong.items()}


def main():
    root, aligned = Path(sys.argv[1]), Path(sys.argv[2])
    from sklearn.linear_model import LogisticRegression
    from sklearn.neural_network import MLPClassifier
    from sklearn.model_selection import GroupKFold
    from sklearn.preprocessing import StandardScaler
    from sklearn.pipeline import make_pipeline

    X, y, spk, formants = collect(root, aligned)
    print("syllables", len(y), "speakers", len(set(spk)), "by vowel", {v: int((y == i).sum()) for i, v in enumerate(VOWELS)})
    out = {}
    # Columns: 0–79 the vowel's log-mel mean and spread, 80 pitch, 81–120 the mean minus the whole utterance's
    # (speaker and channel out), 121–123 log formants (order 18), 124 whether they were found.
    sets = {"mel": list(range(81)), "mel + utterance-normalised": list(range(121)),
            "mel + utterance-normalised + formants": list(range(125))}
    full_X = X
    models = {
        "logistic": lambda: make_pipeline(StandardScaler(), LogisticRegression(max_iter=2000, C=0.5)),
        "mlp 64": lambda: make_pipeline(StandardScaler(), MLPClassifier((64,), alpha=1e-3, max_iter=600, random_state=0)),
    }
    for (feat_name, cols), (model_name, make) in [(f, m) for f in sets.items() for m in models.items()]:
        name = f"{feat_name} / {model_name}"
        X = full_X[:, cols]
        proba = np.zeros((len(y), len(VOWELS)))
        for tr, te in GroupKFold(5).split(X, y, spk):
            m = make().fit(X[tr], y[tr])
            p = np.zeros((len(te), len(VOWELS)))
            p[:, m.classes_] = m.predict_proba(X[te])
            proba[te] = p
        acc = float(np.mean(proba.argmax(1) == y))
        native = proba[np.arange(len(y)), y]
        wrong = defaultdict(list)
        for target, said in R.MISTAKES:
            ti, si = VOWELS.index(target), VOWELS.index(said)
            wrong[f"{target}←{said}"] = list(proba[y == si, ti])
        line, caught = judge_rates(native, wrong)
        out[name] = dict(accuracy=acc, line=line, caught=caught, mean_caught=float(np.mean(list(caught.values()))))
        print(f"{name:52s} vowel right (unseen speakers) {acc * 100:5.1f}%  line {line:.3f}  wrong vowels caught at 5 % "
              f"natives: mean {out[name]['mean_caught'] * 100:5.1f}%  "
              + "  ".join(f"{k} {v * 100:.0f}%" for k, v in caught.items()))
    # The app's formant comparison on the very same syllables, judged the same way (vowel_real.evaluate).
    rows = [dict(spk=s, vowel=VOWELS[v], tone=0, **{"order 18": f}) for s, v, f in zip(spk, y, formants)]
    e = R.evaluate(rows, "order 18")
    out["formants (order 18)"] = e
    print(f"formants (order 18, same syllables): natives corrected at 0.3: {e['natives_corrected_at_0_3'] * 100:.1f}%  "
          f"wrong vowels caught at 5 % natives: mean {(e['mean_caught'] or 0) * 100:.1f}%  "
          + "  ".join(f"{k} {v * 100:.0f}%" for k, v in e["caught"].items()))
    (HERE / "results").mkdir(exist_ok=True)
    (HERE / "results" / "vowel_ai.json").write_text(json.dumps(out, ensure_ascii=False, indent=1))


def _cli():
    if len(sys.argv) > 3 and sys.argv[3] == "--export":
        export(Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[4]), Path(sys.argv[5]))
    else:
        main()


# MARK: - Export the chosen judge for the phone (`VowelJudge.swift`)

def export(root: Path, aligned: Path, weights_out: Path, fixture_out: Path):
    """Train the chosen judge (utterance-normalised log-mel + pitch → 64-unit network) on every syllable, set its line
    from the speaker-held-out natives, and write the weights the phone multiplies, plus a test fixture."""
    from sklearn.model_selection import GroupKFold
    from sklearn.neural_network import MLPClassifier
    from sklearn.preprocessing import StandardScaler

    X, y, spk, _ = collect(root, aligned)
    X = X[:, :121]
    make = lambda: MLPClassifier((64,), alpha=1e-3, max_iter=600, random_state=0)  # noqa: E731
    proba = np.zeros((len(y), len(VOWELS)))
    for tr, te in GroupKFold(5).split(X, y, spk):
        sc = StandardScaler().fit(X[tr])
        m = make().fit(sc.transform(X[tr]), y[tr])
        p = np.zeros((len(te), len(VOWELS)))
        p[:, m.classes_] = m.predict_proba(sc.transform(X[te]))
        proba[te] = p
    native = proba[np.arange(len(y)), y]
    line = float(np.quantile(native, 0.05))
    sc = StandardScaler().fit(X)
    m = make().fit(sc.transform(X), y)
    weights = {
        "about": "VowelJudge (tools/pronunciation-lab/vowel_ai.py export): AISHELL-3 (Apache 2.0) syllables, "
                 f"{len(y)} from {len(set(spk))} speakers. Input: log-mel mean (40) and spread (40) of the vowel, its "
                 "pitch in semitones over 100 Hz / 12, and the vowel's log-mel mean minus the whole recording's (40).",
        "vowels": VOWELS, "melBands": 40, "fft": 512, "window": 400, "hop": 160, "fmin": 60, "fmax": 7600,
        "filterbank": FB.tolist(),
        "mean": sc.mean_.tolist(), "scale": sc.scale_.tolist(),
        "hidden": {"weights": m.coefs_[0].T.tolist(), "bias": m.intercepts_[0].tolist()},
        "output": {"weights": m.coefs_[1].T.tolist(), "bias": m.intercepts_[1].tolist()},
        "line": line,
        "heldOut": {"accuracy": float(np.mean(proba.argmax(1) == y))},
    }
    weights_out.write_text(json.dumps(weights, separators=(",", ":")))
    # Fixture: a synthetic stretch through the front end, and three real inputs through the network.
    rng = np.random.default_rng(7)
    t = np.arange(int(0.6 * SR)) / SR
    sig = 0.3 * np.sin(2 * np.pi * 220 * t) + 0.1 * np.sin(2 * np.pi * 1800 * t) + 0.01 * rng.normal(0, 1, len(t))
    front = features(sig, 0.1, 0.5)
    whole = features(sig, 0, len(sig) / SR)
    picks = [int(np.where(y == k)[0][0]) for k in range(len(VOWELS)) if np.any(y == k)][:3]
    fixture = {
        "signal": np.round(sig, 6).tolist(), "start": 0.1, "end": 0.5,
        "front": front.tolist(), "wholeMean": whole[:40].tolist(),
        "inputs": [X[i].tolist() for i in picks],
        "probabilities": m.predict_proba(sc.transform(X[picks])).tolist(),
    }
    fixture_out.write_text(json.dumps(fixture, separators=(",", ":")))
    print("exported", weights_out, weights_out.stat().st_size // 1024, "KB; line", round(line, 4),
          "held-out accuracy", round(weights["heldOut"]["accuracy"], 3))


if __name__ == "__main__":
    _cli()
