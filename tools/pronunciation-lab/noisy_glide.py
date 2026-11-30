"""Does a 「あー」 recorded in a noisy room give the same speaker range as in quiet, with the pitch track's loudness gate
at 10 dB (before 11-29) and 3 dB (now)? 24 synthetic speakers; differences in semitones.

    python -I tools/pronunciation-lab/noisy_glide.py
"""
import sys
from dataclasses import replace
from pathlib import Path

import numpy as np
from scipy import signal

sys.path.insert(0, str(Path(__file__).resolve().parent))
import engine as E, experiments as X, fusion, synth as S  # noqa: E401,E402

def noisy(x, rng, room, snr):
    """The glide with half a second of the room before and after, the room's noise as synth.py makes it."""
    active = x[np.abs(x) > 0.02 * np.max(np.abs(x))]
    rms = float(np.sqrt(np.mean(active ** 2)))
    lead = np.zeros(int(0.5 * S.SR)); y = np.concatenate([lead, x, lead])
    bg = signal.lfilter([1], [1, -0.97], rng.normal(0, 1, len(y))) + (2.0 * S._babble(rng, len(y)) if room == "cafe" else 0)
    bg = bg / (np.sqrt(np.mean(bg ** 2)) + 1e-12) * rms * 10 ** (-snr / 20)
    return y + bg

rng = np.random.default_rng(3)
rows = {g: [] for g in (10.0, 3.0)}
for i in range(24):
    spk = S.random_speaker(rng, f"S{i}", i % 2 == 0)
    g = S.glide(spk, rng)
    fq = fusion.frames(np.concatenate([np.zeros(8000), g, np.zeros(8000)]) + rng.normal(0, 1e-4, len(g) + 16000), X.swiftf0_detect)
    ref = E.SpeakerRange.from_glide([p for p in E.track(fq) if p is not None])
    for room, snr in (("cafe", 12), ("cafe", 6), ("fan", 25)):
        fr = fusion.frames(noisy(g, rng, room, snr), X.swiftf0_detect)
        for gate in rows:
            cfg = replace(E.TrackConfig(), gate_above_floor=gate)
            r = E.SpeakerRange.from_glide([p for p in E.track(fr, cfg) if p is not None])
            rows[gate].append((room, snr, None, None) if r is None else (room, snr, r.low - ref.low, r.high - ref.high))
for gate, rs in rows.items():
    for room, snr in (("cafe", 12), ("cafe", 6), ("fan", 25)):
        fails = sum(1 for rm, s, a, b in rs if rm == room and s == snr and a is None)
        d = np.array([(a, b) for rm, s, a, b in rs if rm == room and s == snr and a is not None])
        if len(d) == 0:
            print(f"gate {gate:4.0f}  {room} {snr:2d} dB  no range {fails}/24"); continue
        print(f"gate {gate:4.0f}  {room} {snr:2d} dB  low  median {np.median(d[:,0]):+5.2f} st  |>1 st| {np.mean(np.abs(d[:,0]) > 1)*100:4.1f}%   "
              f"high median {np.median(d[:,1]):+5.2f} st  |>1 st| {np.mean(np.abs(d[:,1]) > 1)*100:4.1f}%  no range {fails}/24")
