"""The sentence aligner for the phone (2026-12-09): `hubert_align.py`'s reader of the AI ear's frames, as numbers.

`hubert_align.py` learned, on Taiwanese natives' sentences (Common Voice zh-TW), to read each frame of the AI ear
(Chinese HuBERT, layer 10; 50 a second) as silence / a syllable's first frame / inside a syllable, and places a
sentence's known number of syllables on those readings (Viterbi). This writes what the phone needs to do the same:

- `SentenceAligner.json` (the app): the projection of a frame (its mean taken off, then 768 → 128 with the standard
  deviations divided out), the reader's three layers, the classes' shares in its training (divided out, so the
  placement sees likelihoods), the limits of a syllable's length in frames, and the two shifts measured there between a
  frame index and the syllable's start and the last one's end. Weights only — no recording, no text.
- `SentenceAlignerFixture.json` (the app's tests): frames of a synthetic voice (`HubertEarFixture.json`'s rows, no
  person's voice) with the readings this code gives; made-up readings with the placement the phone must give
  (`ompal_align_lab.place_ident`: a silence allowed between two syllables); and made-up heads and frames with the
  placement that also knows what each syllable sounds like, and some of the heads' numbers on stretches of frames.

    python -I export_sentence_aligner.py <halign dir> <app Resources/Pronunciation dir> <app tests dir>
"""
from __future__ import annotations

import base64
import json
import pickle
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import hubert_align as HA  # noqa: E402

SHIFT = (-0.0175, -0.0075)        # `results/hubert_align.json` frame_offset_ms: starts, the last end


def b64(a: np.ndarray) -> str:
    return base64.b64encode(np.ascontiguousarray(a, dtype="<f4").tobytes()).decode()


def forward(w: dict, H: np.ndarray) -> np.ndarray:
    """The phone's arithmetic, in float32 as it does it: frames → log likelihoods (T × 3)."""
    z = (H.astype(np.float32) - w["mean"]) @ w["project"]
    h = np.maximum(z @ w["w1"] + w["b1"], 0)
    h = np.maximum(h @ w["w2"] + w["b2"], 0)
    o = (h @ w["w3"] + w["b3"]).astype(np.float64)
    o -= o.max(1, keepdims=True)
    p = np.exp(o)
    p /= p.sum(1, keepdims=True)
    return np.log(np.clip(p, 1e-6, 1.0)) - w["prior"]


def main(halign: Path, resources: Path, tests: Path):
    pca = pickle.loads((halign / "pca.pkl").read_bytes())
    ear = pickle.loads((halign / "ear_all.pkl").read_bytes())
    net = ear["net"]
    assert net.activation == "relu" and net.out_activation_ == "softmax" and list(net.classes_) == [0, 1, 2]
    w = dict(mean=pca["mean"].astype(np.float32),
             project=(pca["comp"].T / ear["sd"]).astype(np.float32),          # 768 × 128
             w1=net.coefs_[0].astype(np.float32), b1=net.intercepts_[0].astype(np.float32),
             w2=net.coefs_[1].astype(np.float32), b2=net.intercepts_[1].astype(np.float32),
             w3=net.coefs_[2].astype(np.float32), b3=net.intercepts_[2].astype(np.float32),
             prior=np.asarray(ear["prior"], np.float64))
    inputs, dims = w["project"].shape
    out = dict(
        source="tools/pronunciation-lab/hubert_align.py (Common Voice zh-TW natives; weights only)",
        inputs=inputs, dims=dims, hidden=[w["w1"].shape[1], w["w2"].shape[1]], classes=3,
        mean=b64(w["mean"]), project=b64(w["project"]),
        w1=b64(w["w1"]), b1=b64(w["b1"]), w2=b64(w["w2"]), b2=b64(w["b2"]), w3=b64(w["w3"]), b3=b64(w["b3"]),
        prior=[float(v) for v in w["prior"]],
        minFrames=HA.MIN_SYL, maxFrames=HA.MAX_SYL, frameSeconds=HA.HOP, frameOffset=HA.FIRST,
        startShift=-SHIFT[0], endShift=-SHIFT[1])
    path = resources / "SentenceAligner.json"
    path.write_text(json.dumps(out) + "\n")
    print(path, f"{path.stat().st_size / 1024:.0f} KB")

    # The fixture. 1: this file's arithmetic is the trained reader's.
    r = np.random.default_rng(11)
    ear_fixture = json.loads((tests / "HubertEarFixture.json").read_text())
    rows = np.array(ear_fixture["check"], np.float32)
    z = (rows - pca["mean"]) @ pca["comp"].T
    want = HA.logp_of(ear, z)
    got = forward(w, rows)
    assert np.abs(want - got).max() < 1e-3, np.abs(want - got).max()
    # 2: placements of made-up readings, as the phone places them: silence allowed between two syllables
    # (`ompal_align_lab.place_ident` with no sounds given). Shapes: easy, noisy, a stop inside the sentence, too short
    # to place, one syllable.
    import ompal_align_lab as L
    import phone_ai as P

    def readings(T: int, events: list[tuple[int, int]], noise: float, heard: dict | None = None) -> np.ndarray:
        """Readings for syllables at `events` (first frame, length): silence everywhere else. `heard`: the frames
        the reader takes for a syllable's first, and how surely (default: every syllable's, +4) — a reader misses a
        soft start and hears one inside a long vowel."""
        logp = r.normal(0, noise, (T, 3))
        quiet = np.ones(T, bool)
        for t, length in events:
            logp[t:min(T, t + length), 2] += 2
            quiet[t:min(T, t + length)] = False
        for t, sure in (heard or {t: 4 for t, _ in events}).items():
            logp[t, 1] += sure
            logp[t, 2] -= 2
        logp[quiet, 0] += 3
        return np.round(logp, 4)

    def run_of(T: int, n: int, first: int, stop_after: int | None = None, stop: int = 0) -> list[tuple[int, int]]:
        events, t = [], first
        for k in range(n):
            length = int(r.integers(8, 21))
            if t + length > T - 2:
                break
            events.append((t, length))
            t += length + (stop if stop_after == k else 0)
        return events

    def spans_json(spans):
        if spans is None:
            return dict(spans=None, starts=None, ends=None)
        starts, ends = L.seconds_of(spans)
        return dict(spans=[[int(a), int(b)] for a, b in spans], starts=[round(float(v), 5) for v in starts],
                    ends=[round(float(v), 5) for v in ends])

    cases = []
    for T, n, noise, stop_after, stop in ((90, 4, 0.5, None, 0), (240, 9, 2.0, None, 0), (400, 14, 3.0, None, 0),
                                          (200, 6, 1.0, 2, 30), (11, 4, 1.0, None, 0), (16, 5, 1.0, None, 0),
                                          (60, 1, 1.0, None, 0)):
        logp = readings(T, run_of(T, n, int(r.integers(3, 8)), stop_after, stop), noise)
        spans = L.place_ident(logp, {}, [(None, None)] * n, 0.0, 5.0, 5)
        cases.append(dict(count=n, logp=logp.tolist(), **spans_json(spans)))
    stopped = cases[3]["spans"]
    assert stopped is not None and any(stopped[k + 1][0] - stopped[k][1] >= 5 for k in range(len(stopped) - 1)), \
        "the case with a stop is placed with a silence inside"

    # 3: the placement that also knows what each syllable sounds like, on made-up heads and frames (6 numbers a
    # frame; no model, no voice). The first three numbers are a consonant's, the last three a vowel part's; the
    # consonant head reads a syllable's first third, the vowel head the other two.
    dims = 6
    names = dict(initial=["∅", "b", "m", "sh"], final=["a", "i", "u", "-i(zh)", "ang"])
    proto = dict(initial=np.array([[0, 0, 0], [2, 0, 0], [0, 2, 0], [0, 0, 2]], float),
                 final=np.array([[2, 0, 0], [0, 2, 0], [0, 0, 2], [1.4, 1.4, 0], [0, 1.4, 1.4]], float))
    heads = {}
    for part, thirds in (("initial", 2), ("final", 3)):
        C = len(names[part])
        W = r.normal(0, 0.1, (C, thirds * dims))
        bias = r.normal(0, 0.1, C)
        if part == "initial":
            W[:, :3] += 3 * proto[part]
            bias[0] += 4                                           # no consonant: nothing in its three numbers
        else:
            W[:, dims + 3:2 * dims] += 1.5 * proto[part]
            W[:, 2 * dims + 3:] += 1.5 * proto[part]
            bias -= 1.5 * (proto[part] ** 2).sum(1)
        mean = r.normal(0, 0.1, thirds * dims)
        scale = np.abs(r.normal(1, 0.1, thirds * dims))
        scale[3] = 0                                               # a number that never varied: left as it is
        heads[part] = dict(thirds=thirds, classes=names[part], mean=mean.astype(np.float32),
                           scale=scale.astype(np.float32), weights=W.astype(np.float32), bias=bias.astype(np.float32))

    def frames_of(T: int, events: list[tuple[int, int]], said: list[str], noise: float) -> np.ndarray:
        H = r.normal(0, noise, (T, dims))
        for (t, length), syl in zip(events, said):
            ini, fin = P.split(syl)
            third = max(1, length // 3)
            if ini in names["initial"]:
                H[t:t + third, :3] += proto["initial"][names["initial"].index(ini)]
            if fin in names["final"]:
                H[t + third:t + length, 3:] += proto["final"][names["final"].index(fin)]
        return H.astype(np.float32)

    def tables_of(H: np.ndarray) -> dict:
        out = {}
        for part, h in heads.items():
            scale = np.where(h["scale"] == 0, 1, h["scale"]).astype(np.float64)
            Ws = h["weights"].astype(np.float64) / scale
            per = np.stack([H.astype(np.float64) @ Ws[:, j * dims:(j + 1) * dims].T for j in range(h["thirds"])])
            const = h["bias"].astype(np.float64) - Ws @ h["mean"].astype(np.float64)
            out[part] = L.span_table(per, const)
        return out

    def wants_of(syllables: list[str]) -> list[tuple]:
        return [tuple(names[part].index(v) if v in names[part] else None
                      for part, v in zip(("initial", "final"), P.split(syl))) for syl in syllables]

    sound_cases = []
    # (the sentence, frames, where the saying starts, a stop after which syllable, what else)
    shapes = [(["ma", "shi", "bang", "wu"], 110, 6, 1, None),
              (["ma", "shi", "ba"], 80, 8, None, "misheard"),     # the reader misses 「shi」's start, hears one in 「ma」
              (["bi", "ke", "mu", "a"], 100, 5, 2, None),         # 「ke」: sounds the heads do not know
              (["shi", "ma"], 0, 4, None, "to the end")]          # the last syllable ends with the recording
    for sentence, T, first, stop_after, what in shapes:
        said, heard = sentence, None
        if what == "to the end":
            events = [(first, 12), (first + 12, 14)]
            T = first + 26
        elif what == "misheard":
            events = [(8, 20), (28, 14), (42, 16)]
            heard = {8: 4, 18: 2, 28: 0.5, 42: 4}
        else:
            events = run_of(T, len(said), first, stop_after, 22)
        assert len(events) == len(said)
        H = frames_of(T, events, said, 0.35)
        logp = readings(T, events, 0.5, heard)
        tables = tables_of(H)
        wants = wants_of(sentence)
        spans = L.place_ident(logp, tables, wants, 1.0, 5.0, 5)
        plain = L.place_ident(logp, {}, [(None, None)] * len(sentence), 0.0, 5.0, 5)
        cells = []
        for _ in range(24):
            part = ("initial", "final")[int(r.integers(0, 2))]
            c = int(r.integers(0, len(names[part])))
            length = int(r.integers(L.MIN_SYL, min(L.MAX_SYL, T) + 1))
            at = int(r.integers(0, T - length + 1))
            cells.append(dict(part=part, sound=names[part][c], length=length, at=at,
                              value=round(float(tables[part][length - L.MIN_SYL, at, c]), 5)))
        sound_cases.append(dict(syllables=sentence, said=said, events=[[int(a), int(b)] for a, b in events],
                                frames=[[float(v) for v in row] for row in H], logp=logp.tolist(), cells=cells,
                                plain=spans_json(plain)["spans"], **spans_json(spans)))
    misheard = sound_cases[1]
    assert abs(misheard["spans"][1][0] - misheard["events"][1][0]) <= 1, "「shi」 is put where it was said"
    assert misheard["plain"][1][0] == 18, "by the readings alone it is put at the start the reader heard"
    assert sound_cases[0]["spans"][2][0] - sound_cases[0]["spans"][1][1] >= 5, "the stop is a silence"
    assert sound_cases[3]["spans"][-1][1] == len(sound_cases[3]["frames"]), "the last syllable ends the recording"
    sounds = dict(dims=dims,
                  heads={part: dict(thirds=h["thirds"], classes=h["classes"], mean=[float(v) for v in h["mean"]],
                                    scale=[float(v) for v in h["scale"]], weights=[float(v) for v in h["weights"].ravel()],
                                    bias=[float(v) for v in h["bias"]]) for part, h in heads.items()},
                  cases=sound_cases)
    fixture = dict(source="tools/pronunciation-lab/export_sentence_aligner.py (a synthetic voice's frames; made-up readings, "
                          "heads and frames)",
                   rows=[[float(v) for v in row] for row in rows],
                   logp=[[round(float(v), 5) for v in row] for row in got],
                   cases=cases, sounds=sounds)
    fpath = tests / "SentenceAlignerFixture.json"
    fpath.write_text(json.dumps(fixture) + "\n")
    print(fpath, f"{fpath.stat().st_size / 1024:.0f} KB;", "placed:", [c["spans"] is not None for c in cases])
    for c in sound_cases:
        print(" ", c["syllables"], "said", c["said"], "events", c["events"], "→", c["spans"], "| plain", c["plain"])


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]))
