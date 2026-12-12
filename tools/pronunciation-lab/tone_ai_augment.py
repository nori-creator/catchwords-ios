"""Teach the AI tone judge to listen to the pitch, not to the word.

`tone_ai.py` found that a frozen Chinese HuBERT with a small judge catches 99 % of whole wrong tones on real voices,
and `tone_ai_morph.py` that it partly does so by knowing the word: bend only the pitch of a syllable (the sounds stay
the same) and for 2nd, 3rd and 4th tones it keeps believing the word's tone. That is the opposite of what a learner
needs (their sounds are right and their pitch is off), and it is also how a judge trained on mainland voices would
carry mainland word tones (星期 xīngqī, 垃圾 lājī, the neutral tones Taiwan does not use) into a Taiwanese app.

The fix tried here: resynthesize training syllables with the WORLD vocoder, keeping every sound and changing only the
pitch, and label them by the pitch they now have.

- a = 0: the syllable through the vocoder with its own pitch, labelled with its own tone (so the vocoder's sound alone
  never means "another tone").
- a = 1: its pitch replaced by the same speaker's typical contour of another tone (from their own natural syllables,
  in their own range), labelled with that tone.
- a = 0.25 / 0.5 / 0.75: part of the way there, labelled (1 - a) own tone and a the other — the judge's probability
  of the wanted tone should fall smoothly as the learner drifts away from it.

Only the speakers of folds 1-4 are augmented; fold 0's speakers stay unheard for the tests:

- natural: the label-swap test of `tone_ai.py` on fold 0's real syllables (whole wrong tones);
- near misses: fold 0's syllables bent as in `tone_ai_morph.py` (T1 lower, T2 not rising, T3 not low, T4 not
  falling — other bends than the training ones);
- follows the pitch: fold 0's syllables given another tone's contour whole — does the judge hear the new tone?

    python -I tone_ai_augment.py make     <aishell3> <aligned.jsonl> <hubert dir> <features.npz> <aug.npz> [per tone]
    python -I tone_ai_augment.py testset  <aishell3> <aligned.jsonl> <hubert dir> <features.npz> <test.npz> [per tone]
    python -I tone_ai_augment.py evaluate <features.npz> <aug.npz> <test.npz> [results.json]

A run that is stopped goes on from its last save (`<out>.partial.pkl`, every 50 syllables; 20 for the test set).

Result (2026-12-06, AISHELL-3, 300 syllables per tone → 3,543 training variants; 240 test syllables → 1,883 variants;
results/tone_ai_augment.json). With HuBERT layer 10:

| | real whole wrong tones caught | pitch alone swapped: flagged | hears the new tone | false alarm, no bend |
|---|---|---|---|---|
| natural syllables only | 98.9 % | 60.2 % | 20.5 % | 5.1 % |
| + pitch training | 98.9 % | 78.8 % | 28.5 % | 9.3 % |

The training on bent pitch moves the judge toward the pitch (a swapped pitch with the right sounds is flagged 79 %
instead of 60 %) without losing the real wrong tones, but it still mostly hears the word's tone (29 % hear the new one)
and its false alarms on unbent syllables nearly double. Not yet a pitch listener: the app keeps the pitch engine for
tones, and this judge stays in the lab.
"""
from __future__ import annotations

import json
import os
import pickle
import sys
import time
from collections import defaultdict
from pathlib import Path

import numpy as np
from scipy.io import wavfile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import tone_ai as T  # noqa: E402
import tone_ai_morph as M  # noqa: E402

SR = 16_000
KEEP_LAYERS = [8, 10]
TEST_FOLD = 0
PARTIAL = [0.25, 0.5, 0.75]


# --------------------------------------------------------------------------------------------------------------------
# Shared: folds, the speakers' ranges and typical contours.

def fold_of(features: Path) -> dict[str, int]:
    d = np.load(features)
    ok = ~np.isnan(d["pitch"]).any(axis=1)
    spk = d["spk"][ok]
    f = T.folds(spk)
    return {s: int(k) for s, k in zip(spk, f)}


def templates(features: Path) -> tuple[dict, np.ndarray]:
    """Per speaker and tone, the mean of their natural contours (10 points, in units of their own spread around their
    own median), and the same over everyone as the fallback."""
    d = np.load(features)
    ok = ~np.isnan(d["pitch"]).any(axis=1)
    spk, tone, z = d["spk"][ok], d["tone"][ok], d["pitch"][ok][:, :T.PITCH_POINTS]
    every = np.stack([z[tone == t].mean(axis=0) for t in T.TONES])
    per = {}
    for s in set(spk):
        rows = []
        for i, t in enumerate(T.TONES):
            sel = (spk == s) & (tone == t)
            rows.append(z[sel].mean(axis=0) if sel.sum() >= 5 else every[i])
        per[s] = np.stack(rows)
    return per, every


def speaker_ranges(root: Path, utts) -> dict[str, tuple[float, float]]:
    """(median, spread) in semitones above 65 Hz of every voiced frame of the speaker's syllables, as `tone_ai.extract`."""
    st = defaultdict(list)
    for u in utts:
        _, x = wavfile.read(root / "test" / "wav" / u["spk"] / u["utt"])
        times, hz, _ = T.pitch_track(x.astype(np.float64) / 32768)
        for k in u["keep"]:
            s = u["syllables"][k]
            st[u["spk"]].extend(hz[(times >= s["start"]) & (times < s["end"]) & ~np.isnan(hz)])
    return {s: (float(np.median(v)), max(1.0, float(np.std(v)))) for s, v in st.items()}


def cached_ranges(root: Path, utts, out: Path) -> dict[str, tuple[float, float]]:
    """`speaker_ranges` over every utterance of the speakers, kept beside `out` so a run that goes on skips it."""
    path = out.with_suffix(".ranges.json")
    if path.exists():
        return {k: tuple(v) for k, v in json.loads(path.read_text()).items()}
    refs = speaker_ranges(root, utts)
    path.write_text(json.dumps(refs))
    return refs


def toward(f0: np.ndarray, times: np.ndarray, start: float, end: float, contour_z: np.ndarray,
           ref: tuple[float, float], a: float) -> np.ndarray:
    """WORLD f0 (Hz) with the syllable's voiced frames moved a share `a` of the way to `contour_z` (10 points in the
    speaker's units, stretched over the syllable's voiced part); 15 ms ramps at the edges."""
    out = f0.copy()
    inside = np.where((times >= start) & (times < end) & (f0 > 0))[0]
    if len(inside) < 2 or a == 0:
        return out
    st = 12 * np.log2(f0[inside] / 65.0)
    t = times[inside]
    pos = (t - t[0]) / max(t[-1] - t[0], 1e-6)
    target = ref[0] + ref[1] * np.interp(pos, np.linspace(0, 1, T.PITCH_POINTS), contour_z)
    new = st + a * (target - st)
    w = np.clip(np.minimum(t - start, end - t) / 0.015, 0, 1)
    out[inside] = 65.0 * 2 ** ((st + w * (new - st)) / 12)
    return out


class Resynth:
    """WORLD analysis of a syllable with `M.PAD` seconds around it; `features(f0)` resynthesizes and measures."""

    def __init__(self, x: np.ndarray, s: dict, run, ref):
        import pyworld as pw
        self.pw, self.run, self.ref = pw, run, ref
        a0 = max(0, int((s["start"] - M.PAD) * SR))
        b0 = min(len(x), int((s["end"] + M.PAD) * SR))
        self.chunk = x[a0:b0]
        self.start, self.end = s["start"] - a0 / SR, s["end"] - a0 / SR
        self.f0, self.t = pw.harvest(self.chunk, SR, f0_floor=60, f0_ceil=650, frame_period=5)
        self.sp = pw.cheaptrick(self.chunk, self.f0, self.t, SR)
        self.ap = pw.d4c(self.chunk, self.f0, self.t, SR)

    def features(self, f0: np.ndarray):
        y = self.pw.synthesize(f0, self.sp, self.ap, SR, frame_period=5)[:len(self.chunk)]
        layers = self.run(y.astype(np.float32))
        centers = 0.02 * np.arange(len(layers[0])) + 0.0125
        sel = np.where((centers >= self.start) & (centers < self.end))[0]
        if len(sel) < 2:
            return None
        hub = [T.thirds(layers[T.LAYERS.index(L)][sel]).astype(np.float16) for L in KEEP_LAYERS]
        times, st, db = T.pitch_track(y)
        inside = (times >= self.start) & (times < self.end)
        pf = T.pitch_features(dict(t=times[inside] - self.start, st=st[inside], db=db[inside] - np.nanmax(db)), *self.ref)
        if np.isnan(pf).any():
            return None
        return hub, pf


def pick(utts, per_tone: int, seed: int, min_len: float = 0.10, per_utt: int = 2):
    rng = np.random.default_rng(seed)
    picks = defaultdict(list)
    for i in rng.permutation(len(utts)):
        u = utts[i]
        taken = 0
        for k in rng.permutation(u["keep"]):
            s = u["syllables"][int(k)]
            tone = int(s["pinyin"][-1])
            if tone in (1, 2, 3, 4) and len(picks[tone]) < per_tone and s["end"] - s["start"] >= min_len:
                picks[tone].append((u, s))
                taken += 1
                if taken >= per_utt:
                    break
    return picks


class Progress:
    """Rows kept every `every` syllables in `<out>.partial.pkl`, so a run that is stopped (the 2-hour limit on
    2026-12-06 killed a run with nothing saved) goes on from where it was: `done` syllables are skipped on the
    next run."""

    def __init__(self, out: Path, every: int = 50):
        self.path, self.every = out.with_suffix(".partial.pkl"), every
        self.done, self.rows = 0, []
        if self.path.exists():
            self.done, self.rows = pickle.loads(self.path.read_bytes())
            print(f"going on from {self.done} syllables, {len(self.rows)} variants", flush=True)

    def step(self, n: int):
        if n % self.every == 0:
            tmp = self.path.with_suffix(".tmp")
            tmp.write_bytes(pickle.dumps((n, self.rows)))
            tmp.replace(self.path)

    def finish(self, out: Path):
        save(out, self.rows)
        self.path.unlink(missing_ok=True)


def save(out: Path, rows: list[dict]):
    keys = rows[0].keys()
    np.savez_compressed(out, **{k: np.array([r[k] for r in rows]) for k in keys if not k.startswith("hub")},
                        **{f"hubert{L}": np.stack([r["hub"][j] for r in rows]) for j, L in enumerate(KEEP_LAYERS)})


# --------------------------------------------------------------------------------------------------------------------

def make(root: Path, aligned: Path, model_dir: Path, features: Path, out: Path, per_tone: int):
    folds = fold_of(features)
    per, _ = templates(features)
    utts = [u for u in T.syllables(aligned) if folds.get(u["spk"], TEST_FOLD) != TEST_FOLD]
    print(f"{len(utts)} training utterances, {len({u['spk'] for u in utts})} speakers", flush=True)
    items = [(tone, u, s) for tone, its in sorted(pick(utts, per_tone, seed=3).items()) for u, s in its]
    prog = Progress(out)
    todo = items[prog.done:]
    refs = cached_ranges(root, utts, out) if todo else {}
    run = T.hubert_runner(model_dir) if todo else None
    t0 = time.time()
    for n, (tone, u, s) in enumerate(todo, start=prog.done + 1):
        # each syllable its own random plan, so a run that goes on draws the same plans as one that never stopped
        rng = np.random.default_rng((5, n))
        _, x = wavfile.read(root / "test" / "wav" / u["spk"] / u["utt"])
        r = Resynth(x.astype(np.float64) / 32768, s, run, refs[u["spk"]])
        others = [o for o in (1, 2, 3, 4) if o != tone]
        plan = [(0.0, tone), (1.0, int(rng.choice(others))), (float(rng.choice(PARTIAL)), int(rng.choice(others)))]
        for a, other in plan:
            f = r.features(toward(r.f0, r.t, r.start, r.end, per[u["spk"]][other - 1], r.ref, a))
            if f is None:
                continue
            prog.rows.append(dict(spk=u["spk"], own=tone, other=other, share=a, pitch=f[1], hub=f[0]))
        prog.step(n)
        if n % 100 == 0:
            print(f"{n}/{len(items)} syllables, {len(prog.rows)} variants, {time.time() - t0:.0f} s", flush=True)
    prog.finish(out)
    print(f"saved {len(prog.rows)} variants in {time.time() - t0:.0f} s", flush=True)


def testset(root: Path, aligned: Path, model_dir: Path, features: Path, out: Path, per_tone: int):
    """Fold 0: the near-miss bends of `tone_ai_morph` at each share, and each other tone's contour whole."""
    folds = fold_of(features)
    per, _ = templates(features)
    utts = [u for u in T.syllables(aligned) if folds.get(u["spk"]) == TEST_FOLD]
    items = [(tone, u, s) for tone, its in sorted(pick(utts, per_tone, seed=11, min_len=0.12, per_utt=1).items())
             for u, s in its]
    prog = Progress(out, every=20)
    todo = items[prog.done:]
    refs = cached_ranges(root, utts, out) if todo else {}
    run = T.hubert_runner(model_dir) if todo else None
    t0 = time.time()
    for n, (tone, u, s) in enumerate(todo, start=prog.done + 1):
        _, x = wavfile.read(root / "test" / "wav" / u["spk"] / u["utt"])
        r = Resynth(x.astype(np.float64) / 32768, s, run, refs[u["spk"]])
        for a in M.SHARES:
            f = r.features(M.bend(r.f0, r.t, r.start, r.end, tone, a))
            if f is not None:
                prog.rows.append(dict(spk=u["spk"], own=tone, kind="bend", other=tone, share=a, pitch=f[1], hub=f[0]))
        for other in (1, 2, 3, 4):
            if other == tone:
                continue
            f = r.features(toward(r.f0, r.t, r.start, r.end, per[u["spk"]][other - 1], r.ref, 1.0))
            if f is not None:
                prog.rows.append(dict(spk=u["spk"], own=tone, kind="swap", other=other, share=1.0, pitch=f[1],
                                      hub=f[0]))
        prog.step(n)
        if n % 20 == 0:
            print(f"{n}/{len(items)} syllables, {time.time() - t0:.0f} s", flush=True)
    prog.finish(out)
    print(f"saved {len(prog.rows)} test variants", flush=True)


# --------------------------------------------------------------------------------------------------------------------

def soft_net(X: np.ndarray, Y: np.ndarray, groups: np.ndarray, hidden: int = 128, seed: int = 0):
    """A one-hidden-layer network trained on soft labels (rows of Y sum to 1), early-stopped on held-out speakers.
    Returns a function from features to the 5 tone probabilities."""
    import torch

    torch.manual_seed(seed)
    mu, sd = X.mean(0), X.std(0) + 1e-6
    Xn = torch.tensor((X - mu) / sd, dtype=torch.float32)
    Yt = torch.tensor(Y, dtype=torch.float32)
    names = np.array(sorted(set(groups)))
    rng = np.random.default_rng(seed)
    held = set(rng.choice(names, size=max(1, len(names) // 10), replace=False))
    va = torch.tensor(np.array([g in held for g in groups]))
    tr = ~va
    net = torch.nn.Sequential(torch.nn.Dropout(0.2), torch.nn.Linear(X.shape[1], hidden), torch.nn.ReLU(),
                              torch.nn.Dropout(0.3), torch.nn.Linear(hidden, Y.shape[1]))
    opt = torch.optim.AdamW(net.parameters(), lr=1e-3, weight_decay=1e-2)
    best, best_state, bad = 1e9, None, 0
    idx = torch.where(tr)[0]
    for epoch in range(200):
        net.train()
        for b in idx[torch.randperm(len(idx))].split(256):
            opt.zero_grad()
            loss = -(Yt[b] * torch.log_softmax(net(Xn[b]), 1)).sum(1).mean()
            loss.backward()
            opt.step()
        net.eval()
        with torch.no_grad():
            v = float(-(Yt[va] * torch.log_softmax(net(Xn[va]), 1)).sum(1).mean())
        if v < best - 1e-4:
            best, best_state, bad = v, {k: t.clone() for k, t in net.state_dict().items()}, 0
        else:
            bad += 1
            if bad >= 8:
                break
    net.load_state_dict(best_state)
    net.eval()

    def predict(Z: np.ndarray) -> np.ndarray:
        with torch.no_grad():
            return torch.softmax(net(torch.tensor((Z - mu) / sd, dtype=torch.float32)), 1).numpy()
    return predict


def onehot(tones: np.ndarray) -> np.ndarray:
    Y = np.zeros((len(tones), len(T.TONES)))
    Y[np.arange(len(tones)), tones - 1] = 1
    return Y


def evaluate(features: Path, aug_path: Path, test_path: Path, out: Path | None):
    d, aug, test = np.load(features), np.load(aug_path), np.load(test_path)
    ok = ~np.isnan(d["pitch"]).any(axis=1)
    y, spk = d["tone"][ok], d["spk"][ok]
    fold = T.folds(spk)
    tr, te = fold != TEST_FOLD, fold == TEST_FOLD
    Ya = (1 - aug["share"])[:, None] * onehot(aug["own"]) + aug["share"][:, None] * onehot(aug["other"])
    print(f"natural: {tr.sum()} training, {te.sum()} test syllables; augmented: {len(Ya)}; test variants: "
          f"{len(test['own'])}", flush=True)

    def inputs(src, layer, with_pitch, rows=None):
        H = src[f"hubert{layer}"].astype(np.float32) if layer else None
        P = src["pitch"].astype(np.float32)
        X = P if H is None else (np.hstack([H, P]) if with_pitch else H)
        return X if rows is None else X[rows]

    judges = {
        "pitch only": (None, True),
        "HuBERT 8": (8, False),
        "HuBERT 10": (10, False),
        "HuBERT 10 + pitch": (10, True),
        "HuBERT 8 + pitch": (8, True),
    }
    only = [j for j in os.environ.get("JUDGES", "").split(",") if j]
    results = {}
    for name, (layer, with_pitch) in judges.items():
        if only and name not in only:
            continue
        for augmented in (False, True):
            label = f"{name}{' + pitch training' if augmented else ''}"
            Xn = inputs(d, layer, with_pitch, ok)
            X, Y, g = Xn[tr], onehot(y[tr]), spk[tr]
            if augmented:
                X = np.vstack([X, inputs(aug, layer, with_pitch)])
                Y = np.vstack([Y, Ya])
                g = np.concatenate([g, aug["spk"]])
            t0 = time.time()
            predict = soft_net(X, Y, g)
            results[label] = r = score(predict, Xn[te], y[te], inputs(test, layer, with_pitch), test)
            print(f"{label:38s} {time.time() - t0:4.0f} s  natural acc {r['natural']['accuracy']:.3f} "
                  f"caught {r['natural']['caught_full_tones']:.3f} | follows pitch {r['follows_pitch']:.2f} | "
                  + "  ".join(f"T{t} " + "/".join(f"{r['near_miss'][f'T{t}'][k]['flagged']:.2f}"
                                                for k in ('0%', '50%', '100%')) for t in (1, 2, 3, 4)), flush=True)
    if out:
        out.write_text(json.dumps(results, ensure_ascii=False, indent=1))


def score(predict, Xnat, ynat, Xtest, test) -> dict:
    P = predict(Xnat)
    natural = T.judge_numbers(P, ynat)
    logp = np.log(P + 1e-9)
    lines = {w: float(np.quantile(logp[ynat == w, w - 1], 0.05)) for w in T.TONES}
    Q = predict(Xtest)
    lq = np.log(Q + 1e-9)
    own, other, share, kind = test["own"], test["other"], test["share"], test["kind"]
    near = {}
    for t in (1, 2, 3, 4):
        row = {}
        for a in M.SHARES:
            sel = (kind == "bend") & (own == t) & np.isclose(share, a)
            v = lq[sel, t - 1]
            row[f"{int(a * 100)}%"] = dict(p_wanted=round(float(np.exp(v).mean()), 3),
                                           flagged=round(float((v < lines[t]).mean()), 3), n=int(sel.sum()))
        near[f"T{t}"] = row
    sw = kind == "swap"
    follows = float((Q[sw].argmax(1) + 1 == other[sw]).mean())
    flagged_swap = float(np.mean([lq[i, own[i] - 1] < lines[own[i]] for i in np.where(sw)[0]]))
    return dict(natural=natural, near_miss=near, follows_pitch=round(follows, 3),
                swap_flagged=round(flagged_swap, 3), lines=lines)


if __name__ == "__main__":
    cmd = sys.argv[1]
    if cmd in ("make", "testset"):
        n = int(sys.argv[7]) if len(sys.argv) > 7 else (900 if cmd == "make" else 60)
        (make if cmd == "make" else testset)(*map(Path, sys.argv[2:7]), n)
    else:
        evaluate(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]), Path(sys.argv[5]) if len(sys.argv) > 5 else None)
